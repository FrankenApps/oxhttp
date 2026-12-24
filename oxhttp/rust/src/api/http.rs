//! HTTP requests: the request entry points and the request and response types.
use chrono::Duration;
use flutter_rust_bridge::for_generated::{anyhow, DcoCodec};
use flutter_rust_bridge::{frb, DartFnFuture};
use futures_util::StreamExt;
use hyper::ext::ReasonPhrase;
use hyper_util::client::legacy::connect::HttpInfo;
use reqwest::header::{HeaderMap, HeaderName, HeaderValue, CONTENT_LENGTH, CONTENT_TYPE, HOST};
use reqwest::tls::TlsInfo;
use reqwest::{Method, Response, StatusCode, Url, Version};
use std::collections::HashMap;
use std::error::Error;
use std::future::Future;
use std::io;
use std::str::FromStr;
use tokio_util::sync::CancellationToken;

use crate::api::client::{
    std_duration, with_redirect_settings, ClientSettings, Redirect, RedirectSettings, RequestClient,
};
use crate::api::error::OxHttpError;
use crate::api::isolate::{self, IsolateHandle};
use crate::api::native_buffer::{self, NativeBuffer};
use crate::api::progress::TransferProgress;
use crate::api::response_stream::ResponseStreamMonitor;
use crate::api::{error, stream};
use crate::frb_generated::{RustAutoOpaque, StreamSink, FLUTTER_RUST_BRIDGE_HANDLER};
use crate::utils::blocking::drop_in_background;
use crate::utils::connection_error::{cause, is_connection_lost, is_http3_connect_error};
use crate::utils::file_body::{file_body, file_part};
use crate::utils::logger;
use crate::utils::response_body::{join_ready_chunks, with_checked_length, with_read_timeout};

/// What to send: everything about a request except the client that sends it and how
/// the response is received.
pub struct OxHttpRequest {
    /// The request method.
    pub method: HttpMethod,
    /// The absolute URL, without the `query` parameters.
    pub url: String,
    /// Query parameters appended to `url`, in order.
    pub query: Option<Vec<(String, String)>>,
    /// The request headers.
    pub headers: Option<HttpHeaders>,
    /// The request body.
    pub body: Option<HttpBody>,
    /// The chunks of the body if `body` is `HttpBody::BytesStream`.
    pub body_stream: Option<stream::Dart2RustStreamReceiver>,
    /// Receives the number of sent bytes if `body` is `HttpBody::File`.
    pub send_progress: Option<RustAutoOpaque<TransferProgress>>,
    /// Replaces the redirect settings of the client.
    pub redirect_settings: Option<RedirectSettings>,
    /// Replaces the total timeout of the client.
    pub timeout: Option<Duration>,
    /// Replaces the read timeout of the client: the longest time to wait for the response
    /// to begin, unless a long body is sent, and for each part of the response body.
    pub read_timeout: Option<Duration>,
    /// The isolate that sends the request; its exit cancels the request.
    pub isolate: Option<RustAutoOpaque<IsolateHandle>>,
}

/// An HTTP method such as `GET`, including custom methods.
pub struct HttpMethod {
    /// The method name, e.g. `GET`.
    pub method: String,
}

impl HttpMethod {
    /// Converts the method name into a reqwest method; fails if it is not an HTTP token.
    fn to_method(&self) -> Result<Method, OxHttpError> {
        Method::from_bytes(self.method.as_bytes()).map_err(|_| {
            OxHttpError::OxHttpUnknownError(format!("Invalid HTTP method: {:?}", self.method))
        })
    }
}

/// The request headers.
pub enum HttpHeaders {
    /// One value per header name.
    Map(HashMap<String, String>),
    /// Name-value pairs, allowing repeated header names.
    List(Vec<(String, String)>),
}

impl HttpHeaders {
    /// Converts the headers; fails if a name or value is invalid.
    pub(crate) fn to_header_map(&self) -> Result<HeaderMap, OxHttpError> {
        let mut headers = HeaderMap::new();
        let mut append = |name: &String, value: &String| {
            let name = HeaderName::from_str(name)
                .map_err(|e| OxHttpError::OxHttpUnknownError(e.to_string()))?;
            let value = HeaderValue::from_bytes(value.as_bytes())
                .map_err(|e| OxHttpError::OxHttpUnknownError(e.to_string()))?;
            headers.append(name, value);
            Ok::<_, OxHttpError>(())
        };
        match self {
            HttpHeaders::Map(map) => map.iter().try_for_each(|(k, v)| append(k, v))?,
            HttpHeaders::List(list) => list.iter().try_for_each(|(k, v)| append(k, v))?,
        }
        Ok(headers)
    }
}

/// The request body.
pub enum HttpBody {
    /// A UTF-8 text body.
    Text(String),
    /// A binary body.
    Bytes(Vec<u8>),
    /// A large text or binary body.
    Buffer(RustAutoOpaque<NativeBuffer>),
    /// A body streamed from Dart through `OxHttpRequest::body_stream`.
    BytesStream,
    /// The path of a file whose content is streamed.
    File(String),
    /// An `application/x-www-form-urlencoded` body with its fields in order.
    Form(Vec<(String, String)>),
    /// A `multipart/form-data` body.
    Multipart(MultipartPayload),
}

/// The parts of a multipart body.
pub struct MultipartPayload {
    /// The parts in order, each with its field name.
    pub parts: Vec<(String, MultipartItem)>,
    // https://github.com/seanmonstar/reqwest/issues/2374
    // pub boundary: Option<String>,
}

/// One part of a multipart body.
pub struct MultipartItem {
    /// The content of the part.
    pub value: MultipartValue,
    /// The file name sent in the `Content-Disposition` header.
    pub file_name: Option<String>,
    /// The `Content-Type` of the part.
    pub content_type: Option<String>,
}

/// The content of a multipart part.
pub enum MultipartValue {
    /// A text value.
    Text(String),
    /// A binary value.
    Bytes(Vec<u8>),
    /// A large text or binary value.
    Buffer(RustAutoOpaque<NativeBuffer>),
    /// The path of a file whose content is streamed.
    File(String),
}

/// The HTTP version(s) a client may use.
#[derive(Clone, Copy, Debug)]
pub enum HttpVersionPref {
    /// Only HTTP/1.0.
    Http10,
    /// Only HTTP/1.1.
    Http11,
    /// Only HTTP/2, without negotiation.
    Http2,
    /// Only HTTP/3, without negotiation.
    Http3,
    /// Negotiates HTTP/1.1 or HTTP/2.
    All,
}

/// How the response body is returned when it is not streamed.
#[derive(Clone, Copy)]
pub enum HttpExpectBody {
    /// Decoded as text.
    Text,
    /// As raw bytes.
    Bytes,
}

/// The HTTP version of a response.
pub enum HttpVersion {
    /// HTTP/0.9.
    Http09,
    /// HTTP/1.0.
    Http10,
    /// HTTP/1.1.
    Http11,
    /// HTTP/2.
    Http2,
    /// HTTP/3.
    Http3,
    /// A version unknown to this crate.
    Other,
}

impl HttpVersion {
    /// Converts a reqwest version.
    fn from_version(version: Version) -> HttpVersion {
        match version {
            Version::HTTP_09 => HttpVersion::Http09,
            Version::HTTP_10 => HttpVersion::Http10,
            Version::HTTP_11 => HttpVersion::Http11,
            Version::HTTP_2 => HttpVersion::Http2,
            Version::HTTP_3 => HttpVersion::Http3,
            _ => HttpVersion::Other,
        }
    }
}

/// A received HTTP response.
pub struct HttpResponse {
    /// The URL that sent the response, after following redirects.
    pub url: String,
    /// The redirects that were followed, in order.
    pub redirects: Vec<Redirect>,
    /// The IP address of the server, or of the proxy if there is one; `None` over HTTP/3.
    pub remote_ip: Option<String>,
    /// The port that belongs to `remote_ip`.
    pub remote_port: Option<u16>,
    /// The port of the connection on this device; `None` over HTTP/3.
    pub local_port: Option<u16>,
    /// The headers in order. Values that are not UTF-8 are decoded as Latin-1.
    pub headers: Vec<(String, String)>,
    /// The HTTP version of the response.
    pub version: HttpVersion,
    /// The status code.
    pub status_code: u16,
    /// The reason phrase; `None` over HTTP/2 and HTTP/3, which have none.
    pub reason_phrase: Option<String>,
    /// The DER encoded certificate of the server; `None` without TLS and over HTTP/3.
    pub certificate: Option<Vec<u8>>,
    /// The body, or `Stream` if it is delivered through a stream.
    pub body: HttpResponseBody,
    /// The complete body if it is large; `body` is `Stream` then.
    pub large_body: Option<RustAutoOpaque<LargeBody>>,
}

/// A complete response body kept in Rust until `take_large_body`; text is UTF-8.
#[frb(opaque)]
pub struct LargeBody(Vec<u8>);

/// Sends `body` to `sink` as one chunk and closes it.
// Return values are copied byte by byte, chunks sent with `DcoCodec` are not copied.
#[frb(sync)]
pub fn take_large_body(body: LargeBody, sink: StreamSink<Vec<u8>, DcoCodec>) {
    // Fails only if the isolate has exited.
    let _ = sink.add(body.0);
}

/// The body of a response.
#[derive(Clone, Debug)]
pub enum HttpResponseBody {
    /// A text body.
    Text(String),
    /// A binary body.
    Bytes(Vec<u8>),
    /// The body is delivered through a stream.
    Stream,
}

/// Creates a client from `settings`.
// It must be async so that frb provides an async context.
pub async fn register_client(settings: ClientSettings) -> Result<RequestClient, OxHttpError> {
    register_client_internal(settings)
}

/// Creates a client from `settings`, blocking the calling thread.
#[frb(sync)]
pub fn register_client_sync(settings: ClientSettings) -> Result<RequestClient, OxHttpError> {
    // Sync calls run on the Dart thread, but HTTP/3 binds its QUIC endpoint to the current
    // Tokio runtime, therefore the runtime that also runs the requests must be used.
    let _runtime = FLUTTER_RUST_BRIDGE_HANDLER.async_runtime().0.enter();
    register_client_internal(settings)
}

/// Returns the logger of `client`, or of `settings` if there is no client.
pub(crate) fn logger_id_of(
    client: Option<&RustAutoOpaque<RequestClient>>,
    settings: Option<&ClientSettings>,
) -> Option<u32> {
    match client {
        Some(client) => client.try_read().unwrap().logger_id,
        None => settings.and_then(|settings| settings.logger_id),
    }
}

/// Creates a client from `settings`.
fn register_client_internal(settings: ClientSettings) -> Result<RequestClient, OxHttpError> {
    let client = RequestClient::new(settings)?;
    Ok(client)
}

/// Cancels all running requests of `client`; later requests are cancelled immediately.
pub fn cancel_running_requests(client: &RequestClient) {
    client.cancel_token.cancel();
}

/// Sends a request and returns the response with its complete body.
///
/// Uses `client` if given, otherwise a new client from `settings`, or the shared default
/// client without both. Cancelling `cancel_token` (from `create_cancel_token`), even before
/// the call, cancels it.
pub async fn make_http_request(
    client: Option<RustAutoOpaque<RequestClient>>,
    settings: Option<ClientSettings>,
    mut request: OxHttpRequest,
    expect_body: HttpExpectBody,
    cancel_token: Option<RustAutoOpaque<CancellationToken>>,
) -> Result<HttpResponse, OxHttpError> {
    let logger_id = logger_id_of(client.as_ref(), settings.as_ref());
    let isolate = request.isolate.take();

    run_cancellable(
        logger_id,
        isolate,
        client.clone(),
        cancel_token,
        make_http_request_inner(client, settings, request, expect_body),
    )
    .await
}

/// Runs `request` with the logger `logger_id` until it completes, `isolate` exits, or the
/// token of `client` or `cancel_token` is cancelled.
pub(crate) async fn run_cancellable<T, E: From<OxHttpError>>(
    logger_id: Option<u32>,
    isolate: Option<RustAutoOpaque<IsolateHandle>>,
    client: Option<RustAutoOpaque<RequestClient>>,
    cancel_token: Option<RustAutoOpaque<CancellationToken>>,
    request: impl Future<Output = Result<T, E>>,
) -> Result<T, E> {
    let isolate_exited = isolate::exit_token(isolate);
    let cancel_tokens = build_cancel_tokens(client, cancel_token).await;

    logger::scope(logger_id, async move {
        tokio::select! {
            // Check the tokens first: a token cancelled before the call must win.
            biased;
            _ = isolate_exited.cancelled() => Err(OxHttpError::OxHttpCancelError.into()),
            _ = cancel_tokens.request_cancel_token.cancelled() => Err(OxHttpError::OxHttpCancelError.into()),
            _ = cancel_tokens.client_cancel_token.cancelled() => Err(OxHttpError::OxHttpCancelError.into()),
            response = request => response,
        }
    })
    .await
}

/// The tokens that cancel one request.
struct RequestCancelTokens {
    /// Cancels only this request.
    request_cancel_token: CancellationToken,
    /// Cancels all requests of the client.
    client_cancel_token: CancellationToken,
}

/// Takes the request token from Dart and the client token, or new tokens where
/// there is none.
async fn build_cancel_tokens(
    client: Option<RustAutoOpaque<RequestClient>>,
    cancel_token: Option<RustAutoOpaque<CancellationToken>>,
) -> RequestCancelTokens {
    let client_cancel_token = client
        .map(|client| client.try_read().unwrap().cancel_token.clone())
        .unwrap_or_default();
    let request_cancel_token = match cancel_token {
        Some(token) => token.read().await.clone(),
        None => CancellationToken::new(),
    };

    RequestCancelTokens {
        request_cancel_token,
        client_cancel_token,
    }
}

/// The size in bytes above which a complete body is returned as `LargeBody`.
// Below, copying the body is at least as fast as the second call.
const LARGE_BODY: usize = 64 * 1024;

/// Sends a request and reads the complete body as `expect_body`.
async fn make_http_request_inner(
    client: Option<RustAutoOpaque<RequestClient>>,
    settings: Option<ClientSettings>,
    request: OxHttpRequest,
    expect_body: HttpExpectBody,
) -> Result<HttpResponse, OxHttpError> {
    let response = make_http_request_helper(client, settings, request, Some(expect_body)).await?;
    let head = response_head(&response);

    let (body, large_body) = match expect_body {
        HttpExpectBody::Text => {
            let text = response.text().await.map_err(body_error)?;
            if text.len() > LARGE_BODY {
                (HttpResponseBody::Stream, Some(text.into_bytes()))
            } else {
                (HttpResponseBody::Text(text), None)
            }
        }
        HttpExpectBody::Bytes => {
            let bytes = Vec::from(response.bytes().await.map_err(body_error)?);
            if bytes.len() > LARGE_BODY {
                (HttpResponseBody::Stream, Some(bytes))
            } else {
                (HttpResponseBody::Bytes(bytes), None)
            }
        }
    };

    Ok(HttpResponse {
        body,
        large_body: large_body.map(|bytes| RustAutoOpaque::new(LargeBody(bytes))),
        ..head
    })
}

/// The redirects that led to a response, stored in its extensions.
#[derive(Clone)]
struct FollowedRedirects(Vec<Redirect>);

/// Returns `response` without its body, which is `Stream`.
pub(crate) fn response_head(response: &Response) -> HttpResponse {
    let connection = response.extensions().get::<HttpInfo>();
    HttpResponse {
        url: response.url().to_string(),
        redirects: response
            .extensions()
            .get::<FollowedRedirects>()
            .map(|redirects| redirects.0.clone())
            .unwrap_or_default(),
        remote_ip: connection.map(|info| info.remote_addr().ip().to_string()),
        remote_port: connection.map(|info| info.remote_addr().port()),
        local_port: connection.map(|info| info.local_addr().port()),
        headers: header_to_vec(response.headers()),
        version: HttpVersion::from_version(response.version()),
        status_code: response.status().as_u16(),
        reason_phrase: reason_phrase(response),
        certificate: response
            .extensions()
            .get::<TlsInfo>()
            .and_then(|info| info.peer_certificate())
            .map(<[u8]>::to_vec),
        body: HttpResponseBody::Stream,
        large_body: None,
    }
}

/// Returns the reason phrase that the server sent with the status code of `response`.
fn reason_phrase(response: &Response) -> Option<String> {
    if response.version() > Version::HTTP_11 {
        return None;
    }
    // hyper only stores phrases that differ from the standard one, and empty ones instead of
    // those that are not ASCII.
    match response.extensions().get::<ReasonPhrase>() {
        Some(phrase) => Some(String::from_utf8_lossy(phrase.as_bytes()).into_owned()),
        None => response.status().canonical_reason().map(str::to_string),
    }
}

/// Sends a request and streams the response body into `stream_sink`.
///
/// The response head goes to `on_response`, a failure before it to `on_error`. The
/// body of an error status is read as `expect_error_body`, or not at all if `None`.
/// Cancelling `cancel_token` (from `create_cancel_token`), even before the call,
/// cancels it; cancellation is reported to both `stream_sink` and `on_error`. Releasing
/// the handle of `stream_monitor` ends the request without a report.
// frb cannot pass the sink and the Dart callbacks inside a struct.
// The default codec of the sink copies the chunks byte by byte, `DcoCodec` at once.
#[allow(clippy::too_many_arguments)]
pub async fn make_http_request_receive_stream(
    client: Option<RustAutoOpaque<RequestClient>>,
    settings: Option<ClientSettings>,
    mut request: OxHttpRequest,
    expect_error_body: Option<HttpExpectBody>,
    stream_sink: StreamSink<Vec<u8>, DcoCodec>,
    on_response: impl Fn(HttpResponse) -> DartFnFuture<()>,
    on_error: impl Fn(OxHttpError) -> DartFnFuture<()>,
    cancel_token: Option<RustAutoOpaque<CancellationToken>>,
    stream_monitor: ResponseStreamMonitor,
) {
    let logger_id = logger_id_of(client.as_ref(), settings.as_ref());
    let isolate_exited = isolate::exit_token(request.isolate.take());
    let stream_released = stream_monitor.release_token();
    let cancel_tokens = build_cancel_tokens(client.clone(), cancel_token).await;

    logger::scope(logger_id, async move {
        tokio::select! {
            // Check the tokens first: a token cancelled before the call must win.
            biased;
            // Nobody is left to notify, and the callbacks would never complete.
            _ = isolate_exited.cancelled() => {},
            // Waiting for the next chunk to fail instead would keep an idle connection open.
            _ = stream_released.cancelled() => {},
            _ = cancel_tokens.request_cancel_token.cancelled() => {
                let _ = stream_sink.add_error(anyhow::anyhow!(error::STREAM_CANCEL_ERROR));
                on_error(OxHttpError::OxHttpCancelError).await;
            },
            _ = cancel_tokens.client_cancel_token.cancelled() => {
                let _ = stream_sink.add_error(anyhow::anyhow!(error::STREAM_CANCEL_ERROR));
                on_error(OxHttpError::OxHttpCancelError).await;
            },
            _ = make_http_request_receive_stream_inner(
                client,
                settings,
                request,
                expect_error_body,
                stream_sink.clone(),
                stream_monitor,
                on_response,
                &on_error,
            ) => {},
        }
    })
    .await
}

/// The size in bytes up to which response chunks are joined before they are sent to Dart.
const JOINED_CHUNKS: usize = 64 * 1024;

/// Sends a request, reports its head and forwards the body chunks to `stream_sink`, no
/// faster than `stream_monitor` reports them as received.
#[allow(clippy::too_many_arguments)]
async fn make_http_request_receive_stream_inner(
    client: Option<RustAutoOpaque<RequestClient>>,
    settings: Option<ClientSettings>,
    request: OxHttpRequest,
    expect_error_body: Option<HttpExpectBody>,
    stream_sink: StreamSink<Vec<u8>, DcoCodec>,
    mut stream_monitor: ResponseStreamMonitor,
    on_response: impl Fn(HttpResponse) -> DartFnFuture<()>,
    on_error: &impl Fn(OxHttpError) -> DartFnFuture<()>,
) {
    let response = make_http_request_helper(client, settings, request, expect_error_body).await;

    let response: Response = match response {
        Ok(res) => res,
        Err(e) => {
            on_error(e.clone()).await;
            return;
        }
    };

    on_response(response_head(&response)).await;

    // Not `pin!`, whose expansion the code generator of frb cannot parse.
    let mut stream = Box::pin(join_ready_chunks(response.bytes_stream(), JOINED_CHUNKS));

    loop {
        // The sink never blocks: without waiting, a slow listener would fill the memory.
        stream_monitor.ready().await;
        let Some(chunk) = stream.next().await else {
            return;
        };
        let chunk = match chunk.map_err(body_error) {
            Ok(chunk) => chunk,
            Err(e) => {
                let message = match e {
                    OxHttpError::OxHttpTimeoutError => error::STREAM_TIMEOUT_ERROR.to_string(),
                    OxHttpError::OxHttpConnectionLostError(message) => {
                        format!("{}{message}", error::STREAM_CONNECTION_ERROR)
                    }
                    e => e.to_string(),
                };
                let _ = stream_sink.add_error(anyhow::anyhow!(message));
                return;
            }
        };

        stream_monitor.add_sent(chunk.len());
        let result = stream_sink.add(chunk).inspect_err(|e| {
            let _ = stream_sink.add_error(anyhow::anyhow!(e.to_string()));
        });

        if result.is_err() {
            return;
        }
    }
}

/// Builds and sends a request and returns the response with its body unread.
///
/// Returns `OxHttpStatusCodeError` for a 4xx or 5xx status if the client throws on
/// status codes; its body is read as `expect_body`, or not at all if `None`.
pub(crate) async fn make_http_request_helper(
    client: Option<RustAutoOpaque<RequestClient>>,
    settings: Option<ClientSettings>,
    request: OxHttpRequest,
    expect_body: Option<HttpExpectBody>,
) -> Result<Response, OxHttpError> {
    let client: RequestClient = match client {
        Some(client) => client.try_read().unwrap().clone(),
        None => match settings {
            Some(settings) => RequestClient::new(settings)
                .map_err(|e| OxHttpError::OxHttpUnknownError(e.to_string()))?,
            None => RequestClient::shared_default().await?,
        },
    };

    let OxHttpRequest {
        method,
        url,
        query,
        headers,
        body,
        body_stream,
        send_progress,
        redirect_settings,
        timeout,
        read_timeout,
        isolate: _,
    } = request;
    let read_timeout = match read_timeout {
        Some(read_timeout) => Some(std_duration(read_timeout)?),
        None => client.read_timeout,
    };

    let request = {
        let mut request = client.client.request(
            method.to_method()?,
            Url::parse(&url).map_err(|e| OxHttpError::OxHttpUnknownError(e.to_string()))?,
        );

        request = match client.http_version_pref {
            HttpVersionPref::Http10 => request.version(Version::HTTP_10),
            HttpVersionPref::Http11 => request.version(Version::HTTP_11),
            HttpVersionPref::Http2 => request.version(Version::HTTP_2),
            HttpVersionPref::Http3 => request.version(Version::HTTP_3),
            HttpVersionPref::All => request,
        };

        if let Some(timeout) = timeout {
            request = request.timeout(std_duration(timeout)?);
        }

        if let Some(query) = query {
            request = request.query(&query);
        }

        if let Some(headers) = headers {
            request = request.headers(headers.to_header_map()?);
        }

        let is_multipart = matches!(body, Some(HttpBody::Multipart(_)));
        let mut file_length = None;
        request = match body {
            Some(HttpBody::Text(text)) => request.body(text),
            Some(HttpBody::Bytes(bytes)) => request.body(bytes),
            Some(HttpBody::Buffer(buffer)) => request.body(native_buffer::take(buffer)),
            Some(HttpBody::BytesStream) => {
                let stream = body_stream
                    .expect("body_stream should exist for HttpBody::BytesStream")
                    .into_stream();

                let body = reqwest::Body::wrap_stream(stream);
                request.body(body)
            }
            Some(HttpBody::File(path)) => {
                let progress = send_progress.map(|p| p.try_read().unwrap().clone());
                let (body, length) = file_body(&path, progress)
                    .await
                    .map_err(|e| open_error(&path, e))?;
                file_length = length;
                request.body(body)
            }
            Some(HttpBody::Form(form)) => request.form(&form),
            Some(HttpBody::Multipart(body)) => {
                let mut form = reqwest::multipart::Form::new();
                for (k, v) in body.parts {
                    let mut part = match v.value {
                        MultipartValue::Text(text) => reqwest::multipart::Part::text(text),
                        MultipartValue::Bytes(bytes) => reqwest::multipart::Part::bytes(bytes),
                        MultipartValue::Buffer(buffer) => {
                            reqwest::multipart::Part::bytes(native_buffer::take(buffer))
                        }
                        MultipartValue::File(path) => {
                            file_part(&path).await.map_err(|e| open_error(&path, e))?
                        }
                    };

                    if let Some(file_name) = v.file_name {
                        part = part.file_name(file_name);
                    }

                    if let Some(content_type) = v.content_type {
                        part = part
                            .mime_str(&content_type)
                            .map_err(|e| OxHttpError::OxHttpUnknownError(e.to_string()))?;
                    }

                    form = form.part(k, part);
                }

                request.multipart(form)
            }
            None => request,
        };

        let mut request = request
            .build()
            .map_err(|e| OxHttpError::OxHttpUnknownError(e.to_string()))?;
        if is_multipart {
            // reqwest appends its own headers of the form to those of the user.
            keep_last_value(request.headers_mut(), CONTENT_TYPE);
            keep_last_value(request.headers_mut(), CONTENT_LENGTH);
        }
        if let Some(length) = file_length {
            request.headers_mut().insert(CONTENT_LENGTH, length.into());
        }
        // Last, so that they do not replace the content type of the body.
        add_default_headers(request.headers_mut(), &client.default_headers);
        remove_default_host(&mut request);
        request
    };

    let method = request.method().clone();
    let is_head = method == Method::HEAD;
    // The timeout must not end a long upload.
    let head_timeout = read_timeout.filter(|_| is_sent_at_once(&request));
    let is_http3 = matches!(client.http_version_pref, HttpVersionPref::Http3);
    let response = drop_in_background(
        with_redirect_settings(redirect_settings, method, client.client.execute(request)),
        is_http3 && client.uses_platform_verifier,
    );
    let (response, redirects) = match head_timeout {
        Some(timeout) => tokio::time::timeout(timeout, response)
            .await
            .map_err(|_| OxHttpError::OxHttpTimeoutError)?,
        None => response.await,
    };
    let mut response = response.map_err(|e| {
        log::debug!("Request failed: {e:?}");
        match request_error(&e, is_http3) {
            OxHttpError::OxHttpRedirectError(_) => {
                OxHttpError::OxHttpRedirectError(redirects.clone())
            }
            error => error,
        }
    })?;
    if !redirects.is_empty() {
        response
            .extensions_mut()
            .insert(FollowedRedirects(redirects));
    }

    // hyper and h2 check the length themselves, h3 does not.
    let has_body = !is_head && response.status() != StatusCode::NOT_MODIFIED;
    let response = if response.version() == Version::HTTP_3 && has_body {
        with_checked_length(response)
    } else {
        response
    };
    let response = match read_timeout {
        Some(timeout) => with_read_timeout(response, timeout),
        None => response,
    };

    if client.throw_on_status_code {
        let status = response.status();
        if status.is_client_error() || status.is_server_error() {
            return Err(status_code_error(response, expect_body).await);
        }
    }

    Ok(response)
}

/// Adds the values of all names in `defaults` that `headers` does not contain.
pub(crate) fn add_default_headers(headers: &mut HeaderMap, defaults: &HeaderMap) {
    for name in defaults.keys() {
        if !headers.contains_key(name) {
            for value in defaults.get_all(name) {
                headers.append(name, value.clone());
            }
        }
    }
}

/// Converts an error that occurred before the response, over HTTP/3 if `is_http3`. A
/// redirect error is returned without the redirects.
pub(crate) fn request_error(e: &reqwest::Error, is_http3: bool) -> OxHttpError {
    if is_redirect_error(e) {
        OxHttpError::OxHttpRedirectError(Vec::new())
    } else if e.is_timeout() {
        OxHttpError::OxHttpTimeoutError
    } else {
        let cause = cause(e);
        // TODO: This is a hacky way to check if the error is a certificate error.
        // Over TCP it is a `rustls::Error::InvalidCertificate`; quinn only
        // keeps the message of it, "invalid peer certificate: ...".
        if cause.contains("InvalidCertificate") || cause.contains("invalid peer certificate") {
            OxHttpError::OxHttpInvalidCertificateError(cause)
        } else if e.is_connect() {
            OxHttpError::OxHttpConnectionError(cause)
        } else if is_connection_lost(e) {
            OxHttpError::OxHttpConnectionLostError(cause)
        } else if is_http3 && is_http3_connect_error(e) {
            OxHttpError::OxHttpConnectionError(cause)
        } else {
            OxHttpError::OxHttpUnknownError(cause)
        }
    }
}

/// Returns the error for the status of `response` with its body read as `expect_body`, or
/// the error that occurred while reading it.
pub(crate) async fn status_code_error(
    response: Response,
    expect_body: Option<HttpExpectBody>,
) -> OxHttpError {
    let status_code = response.status().as_u16();
    let headers = header_to_vec(response.headers());
    let body = match expect_body {
        Some(HttpExpectBody::Text) => response.text().await.map(HttpResponseBody::Text),
        Some(HttpExpectBody::Bytes) => response
            .bytes()
            .await
            .map(|bytes| HttpResponseBody::Bytes(bytes.to_vec())),
        None => Ok(HttpResponseBody::Stream),
    };
    match body {
        Ok(body) => OxHttpError::OxHttpStatusCodeError(status_code, headers, body),
        Err(e) => body_error(e),
    }
}

/// Converts a failure to open the file `path` of a request body.
fn open_error(path: &str, error: io::Error) -> OxHttpError {
    OxHttpError::OxHttpFileError(format!("Failed to open file {path:?}: {error:?}"))
}

/// Removes the `Host` header of `request` if it is the one that hyper adds anyway.
// reqwest would also send it to the target of a redirect, which can be another host.
fn remove_default_host(request: &mut reqwest::Request) {
    let url = request.url();
    let host = url.host_str().unwrap_or_default();
    let default = match url.port() {
        Some(port) => format!("{host}:{port}"),
        None => host.to_string(),
    };
    if request
        .headers()
        .get(HOST)
        .is_some_and(|host| host.as_bytes() == default.as_bytes())
    {
        request.headers_mut().remove(HOST);
    }
}

/// Removes all values of the header `name` except the last one.
fn keep_last_value(headers: &mut HeaderMap, name: HeaderName) {
    if let Some(value) = headers.get_all(&name).iter().next_back().cloned() {
        headers.insert(name, value);
    }
}

/// The largest request body in bytes that is assumed to fit into the buffers of the socket.
const SMALL_BODY: usize = 64 * 1024;

/// Whether sending `request` takes no noticeable time, because it has no or only a small body.
fn is_sent_at_once(request: &reqwest::Request) -> bool {
    request.body().is_none_or(|body| {
        body.as_bytes()
            .is_some_and(|bytes| bytes.len() <= SMALL_BODY)
    })
}

/// Whether `error` occurred while following a redirect.
// reqwest wraps every HTTP/3 error in another one of the kind `Request`.
fn is_redirect_error(error: &reqwest::Error) -> bool {
    error.is_redirect()
        || error
            .source()
            .and_then(|source| source.downcast_ref::<reqwest::Error>())
            .is_some_and(reqwest::Error::is_redirect)
}

/// Logs and converts an error that occurred while reading the response body.
pub(crate) fn body_error(error: reqwest::Error) -> OxHttpError {
    log::debug!("Reading the response body failed: {error:?}");
    if error.is_timeout() {
        OxHttpError::OxHttpTimeoutError
    } else if is_connection_lost(&error) {
        OxHttpError::OxHttpConnectionLostError(cause(&error))
    } else {
        OxHttpError::OxHttpUnknownError(cause(&error))
    }
}

/// Returns the headers as name-value pairs.
fn header_to_vec(headers: &HeaderMap) -> Vec<(String, String)> {
    headers
        .iter()
        .map(|(name, value)| (name.to_string(), header_value_to_string(value)))
        .collect()
}

/// Decodes `value` as UTF-8, or as Latin-1 if it is not valid UTF-8.
// HTTP leaves the encoding open: servers send UTF-8, the historical one is Latin-1.
fn header_value_to_string(value: &HeaderValue) -> String {
    match std::str::from_utf8(value.as_bytes()) {
        Ok(text) => text.to_string(),
        Err(_) => value.as_bytes().iter().copied().map(char::from).collect(),
    }
}

/// Creates a token that cancels the requests it is passed to; Dart creates it
/// before the request so that no callback has to return it first.
#[frb(sync)]
pub fn create_cancel_token() -> CancellationToken {
    CancellationToken::new()
}

/// Cancels the requests that `token` was passed to.
pub fn cancel_request(token: &CancellationToken) {
    token.cancel();
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Creates a client that only uses HTTP/3.
    fn register_http3_client() -> Result<RequestClient, OxHttpError> {
        register_client_sync(ClientSettings {
            http_version_pref: HttpVersionPref::Http3,
            ..ClientSettings::default()
        })
    }

    #[test]
    fn decodes_header_values_that_are_not_ascii() {
        let mut headers = HeaderMap::new();
        for value in ["ascii".as_bytes(), "ü 🌍".as_bytes(), b"\xfc.txt"] {
            headers.append("x-test", HeaderValue::from_bytes(value).unwrap());
        }
        let values: Vec<_> = header_to_vec(&headers).into_iter().map(|h| h.1).collect();
        assert_eq!(values, ["ascii", "ü 🌍", "ü.txt"]);
    }

    #[test]
    fn returns_reason_phrases() {
        let phrase = |version, status, phrase| {
            let mut response = http::Response::builder().version(version).status(status);
            if let Some(phrase) = phrase {
                response = response.extension(ReasonPhrase::from_static(phrase));
            }
            reason_phrase(&response.body("").unwrap().into())
        };
        let http11 = Version::HTTP_11;
        assert_eq!(phrase(http11, 404, None).unwrap(), "Not Found");
        assert_eq!(phrase(http11, 200, Some(b"Fine")).unwrap(), "Fine");
        assert_eq!(phrase(http11, 599, None), None);
        assert_eq!(phrase(Version::HTTP_2, 200, None), None);
        assert_eq!(phrase(Version::HTTP_3, 200, None), None);
    }

    #[test]
    fn removes_only_the_default_host() {
        let host = |url: &str, host: &str| {
            let mut request = reqwest::Request::new(Method::GET, Url::parse(url).unwrap());
            request.headers_mut().insert(HOST, host.parse().unwrap());
            remove_default_host(&mut request);
            request.headers().contains_key(HOST)
        };
        assert!(!host("http://example.com/path", "example.com"));
        assert!(!host("https://example.com:443", "example.com"));
        assert!(!host("http://[::1]:8080", "[::1]:8080"));
        assert!(host("http://example.com", "example.com:80"));
        assert!(host("http://127.0.0.1", "example.com"));
    }

    #[cfg(feature = "http3")]
    #[test]
    fn registers_http3_client_synchronously() {
        assert!(register_http3_client().is_ok());
    }

    #[cfg(not(feature = "http3"))]
    #[test]
    fn rejects_http3_client_without_the_feature() {
        let error = register_http3_client().err().unwrap().to_string();
        assert!(error.contains("HTTP/3 is not available"), "{error}");
        assert!(register_client_sync(ClientSettings::default()).is_ok());
    }
}
