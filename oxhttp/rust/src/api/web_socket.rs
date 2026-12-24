//! HTTP/1.1 WebSockets using the same TLS, proxy and DNS setup as HTTP requests.
use std::{collections::VecDeque, fmt, sync::Mutex, time::Duration};

use flutter_rust_bridge::frb;
use futures_util::{SinkExt, StreamExt};
use reqwest::header::{self, HeaderName};
use tokio::sync::{mpsc, oneshot, watch};
use tokio::time::Instant;
use tokio_tungstenite::{tungstenite, WebSocketStream};
use tokio_util::sync::CancellationToken;
use tungstenite::{
    handshake::{client::generate_key, derive_accept_key},
    protocol::{CloseFrame, Role, WebSocketConfig},
    Message,
};

use crate::{
    api::client::{std_duration, ClientSettings, RequestClient},
    api::error::OxHttpError,
    api::http::{
        add_default_headers, request_error, response_head, run_cancellable, status_code_error,
        HttpResponse, OxHttpRequest,
    },
    api::native_buffer::{self, NativeBuffer},
    frb_generated::{RustAutoOpaque, StreamSink},
    utils::{last_read::LastRead, logger},
};

/// The number of bytes of unread messages at which the session stops reading.
// Generous: a session that does not read cannot answer pings or notice that the peer closed.
const MAX_UNREAD: usize = 64 * 1024 * 1024;

/// The bytes counted for each unread message in addition to its content, so that the number
/// of tiny messages is limited too.
const MESSAGE_OVERHEAD: usize = 64;

/// The category of a WebSocket error.
#[derive(Clone, Copy, Debug)]
pub enum OxWebSocketErrorKind {
    /// Invalid arguments or settings.
    Configuration,
    /// The server rejected or botched the opening handshake.
    Handshake,
    /// The connection failed or ended without a close frame.
    Connection,
    /// The peer violated the WebSocket protocol.
    Protocol,
    /// An operation did not finish in time.
    Timeout,
    /// The connection is closed or closing.
    Closed,
}

/// An error of a WebSocket connection.
#[derive(Clone, Debug)]
pub struct OxWebSocketError {
    /// The category of the error.
    pub kind: OxWebSocketErrorKind,
    /// A description including the underlying cause.
    pub message: String,
    /// The handshake response status, if the server responded.
    pub status_code: Option<u16>,
}

impl fmt::Display for OxWebSocketError {
    /// Writes the message.
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{}", self.message)
    }
}
impl std::error::Error for OxWebSocketError {}

/// A failed opening handshake.
#[derive(Clone, Debug)]
pub struct OxWebSocketConnectError {
    /// The failure as a WebSocket error.
    pub error: OxWebSocketError,
    /// The failure as the error of an HTTP request, for interceptors.
    pub request_error: OxHttpError,
}

impl fmt::Display for OxWebSocketConnectError {
    /// Writes the message of the WebSocket error.
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{}", self.error)
    }
}
impl std::error::Error for OxWebSocketConnectError {}

impl From<OxWebSocketError> for OxWebSocketConnectError {
    /// Converts an error that has no counterpart among the errors of HTTP requests.
    fn from(error: OxWebSocketError) -> Self {
        Self {
            request_error: OxHttpError::OxHttpUnknownError(error.message.clone()),
            error,
        }
    }
}

impl From<OxHttpError> for OxWebSocketConnectError {
    /// Converts an error that prevented the handshake or cancelled it.
    fn from(request_error: OxHttpError) -> Self {
        let error = match &request_error {
            OxHttpError::OxHttpCancelError => error(
                OxWebSocketErrorKind::Closed,
                "The WebSocket handshake was cancelled",
            ),
            OxHttpError::OxHttpTimeoutError => error(
                OxWebSocketErrorKind::Timeout,
                "The WebSocket handshake timed out",
            ),
            e => error(OxWebSocketErrorKind::Configuration, e.to_string()),
        };
        Self {
            error,
            request_error,
        }
    }
}

impl From<reqwest::Error> for OxWebSocketConnectError {
    /// Converts an error that occurred during the handshake.
    fn from(e: reqwest::Error) -> Self {
        Self {
            request_error: request_error(&e, false),
            error: map_reqwest_error(e),
        }
    }
}

/// Creates an error without status code.
fn error(kind: OxWebSocketErrorKind, message: impl Into<String>) -> OxWebSocketError {
    OxWebSocketError {
        kind,
        message: message.into(),
        status_code: None,
    }
}
/// Returns the error for operations on a closed connection.
fn closed() -> OxWebSocketError {
    error(OxWebSocketErrorKind::Closed, "WebSocket is closed")
}
/// Converts a reqwest error into a timeout or connection error.
// Debug includes the underlying TLS / IO / protocol cause, unlike Display.
fn map_reqwest_error(e: reqwest::Error) -> OxWebSocketError {
    let kind = if e.is_timeout() {
        OxWebSocketErrorKind::Timeout
    } else {
        OxWebSocketErrorKind::Connection
    };
    error(kind, format!("{e:?}"))
}
/// Converts a tungstenite error into a connection or protocol error.
fn map_error(e: tungstenite::Error) -> OxWebSocketError {
    let kind = match &e {
        tungstenite::Error::Io(_)
        | tungstenite::Error::Protocol(
            tungstenite::error::ProtocolError::ResetWithoutClosingHandshake,
        ) => OxWebSocketErrorKind::Connection,
        _ => OxWebSocketErrorKind::Protocol,
    };
    error(kind, format!("{e:?}"))
}

/// A WebSocket on top of the upgraded HTTP connection.
type WebSocket = WebSocketStream<LastRead<reqwest::Upgraded>>;

/// A complete WebSocket data message.
#[derive(Clone, Debug)]
pub enum OxWebSocketMessage {
    /// A text message.
    Text(String),
    /// A binary message.
    Binary(Vec<u8>),
}

/// An event emitted to the Dart listener; `Closed` and `Error` are the last event.
pub enum OxWebSocketEvent {
    /// A message from the peer.
    Message(OxWebSocketMessage),
    /// The peer closed the connection with this code and reason.
    Closed {
        /// The close code; 1005 if the close frame had none.
        code: u16,
        /// The close reason, possibly empty.
        reason: String,
    },
    /// The connection failed.
    Error(OxWebSocketError),
}

/// A message to send, with the channel receiving the result.
struct Command {
    /// The message to send.
    message: Message,
    /// Receives the result of sending `message`.
    reply: oneshot::Sender<Result<(), OxWebSocketError>>,
}
/// The messages emitted to Dart that its listener has not received yet.
struct Unread {
    /// The counted size of each unread message, oldest first.
    sizes: VecDeque<usize>,
    /// The sum of `sizes`.
    total: usize,
    /// The `total` at which the session stops reading.
    limit: usize,
    /// The number of messages the listener has received.
    consumed: watch::Receiver<u64>,
    /// The number of messages already removed from `sizes`.
    removed: u64,
}

impl Unread {
    /// Creates an empty queue that is notified through `consumed`.
    fn new(consumed: watch::Receiver<u64>) -> Self {
        Self {
            sizes: VecDeque::new(),
            total: 0,
            limit: MAX_UNREAD,
            consumed,
            removed: 0,
        }
    }

    /// Records an emitted message with `bytes` bytes of content.
    fn add(&mut self, bytes: usize) {
        let size = bytes + MESSAGE_OVERHEAD;
        self.sizes.push_back(size);
        self.total += size;
    }

    /// Removes the messages consumed since the last call and returns whether the limit is
    /// still reached.
    fn is_full(&mut self) -> bool {
        let consumed = *self.consumed.borrow_and_update();
        while self.removed < consumed {
            self.removed += 1;
            self.total -= self.sizes.pop_front().unwrap_or(0);
        }
        self.total >= self.limit
    }
}

/// Schedules pings and notices when the peer stops answering them.
struct Heartbeat {
    /// The time between two pings; `None` sends no pings.
    interval: Option<Duration>,
    /// When the next ping is due.
    next: Instant,
    /// When the last ping was sent, if the peer has to answer it before the next one.
    pinged: Option<Instant>,
}

impl Heartbeat {
    /// Creates a heartbeat whose first ping is due after `interval`.
    fn new(interval: Option<Duration>) -> Self {
        let mut heartbeat = Self {
            interval,
            next: Instant::now(),
            pinged: None,
        };
        heartbeat.restart();
        heartbeat
    }

    /// Waits a whole interval before the next ping and forgets the last one.
    fn restart(&mut self) {
        self.next = Instant::now() + self.interval.unwrap_or_default();
        self.pinged = None;
    }

    /// Records that a ping is being sent.
    fn ping(&mut self) {
        self.restart();
        self.pinged = Some(Instant::now());
    }

    /// Whether a peer that was last heard at `last_read` did not answer the last ping.
    // Any bytes count: the pong may have to wait behind a large message.
    fn is_unanswered(&self, last_read: Instant) -> bool {
        self.pinged.is_some_and(|pinged| last_read < pinged)
    }
}

/// The state owned by the session task.
struct Session {
    /// The connection.
    socket: WebSocket,
    /// The commands from the handle.
    commands: mpsc::Receiver<Command>,
    /// The messages Dart still has to consume.
    unread: Unread,
    /// The pings to the peer.
    heartbeat: Heartbeat,
}

/// An open WebSocket connection, referenced from Dart.
#[frb(opaque)]
pub struct OxWebSocketHandle {
    /// The session until `web_socket_listen` moves it into its task.
    session: Mutex<Option<Session>>,
    /// Sends commands to the session task.
    commands: mpsc::Sender<Command>,
    /// The number of messages the listener has received.
    consumed: watch::Sender<u64>,
    /// Aborts the session task.
    cancel: CancellationToken,
    /// The subprotocol selected by the server.
    protocol: Option<String>,
    /// The maximum time to wait for the peer's close frame.
    close_timeout: Duration,
    /// The maximum time to send one message.
    send_timeout: Duration,
    /// The logger that receives the records of this connection.
    logger_id: Option<u32>,
}

impl Drop for OxWebSocketHandle {
    /// Aborts the session, releasing the connection.
    fn drop(&mut self) {
        self.cancel.cancel();
    }
}

/// The options of a WebSocket connection.
pub struct OxWebSocketOptions {
    /// The subprotocols the server can select from.
    pub protocols: Vec<String>,
    /// The maximum size of a received message and of each of its frames in bytes.
    pub max_message_size: u32,
    /// The maximum time to wait for the peer's close frame.
    pub close_timeout_ms: u32,
    /// The maximum time to send one message.
    pub send_timeout_ms: u32,
    /// The time between two pings; `None` sends no pings.
    pub ping_interval_ms: Option<u32>,
}

/// Opens a WebSocket to the `ws://` or `wss://` URL of `request` with the opening handshake
/// and returns it with the server's response.
///
/// Uses the TLS, proxy and DNS settings of `settings`, but always HTTP/1.1 and no
/// redirects. If there is a `client`, its cookies are used, and cancelling its requests also
/// ends the WebSocket; `settings` should be those of the client. `cancel_token` only cancels
/// the handshake. The method, body and redirect settings of `request` are ignored.
///
/// Messages are only received after `web_socket_listen`.
///
/// A ping is sent every `ping_interval_ms`. If nothing at all is received until the next one
/// is due, the connection fails with a timeout error.
pub async fn web_socket_connect(
    client: Option<RustAutoOpaque<RequestClient>>,
    settings: ClientSettings,
    mut request: OxHttpRequest,
    options: OxWebSocketOptions,
    cancel_token: Option<RustAutoOpaque<CancellationToken>>,
) -> Result<(OxWebSocketHandle, HttpResponse), OxWebSocketConnectError> {
    let logger_id = settings.logger_id;
    let isolate = request.isolate.take();
    let parent = client
        .as_ref()
        .map(|client| client.try_read().unwrap().clone());
    run_cancellable(logger_id, isolate, client, cancel_token, async move {
        let url = request.url.clone();
        log::debug!("Connecting a WebSocket to {url}");
        let result = connect(parent, settings, request, options).await;
        match &result {
            Ok(_) => log::debug!("WebSocket connected to {url}"),
            Err(e) => log::debug!("WebSocket connection to {url} failed: {:?}", e.error),
        }
        result
    })
    .await
}

/// Opens the connection for `web_socket_connect`, sharing the state of `parent` if given.
async fn connect(
    parent: Option<RequestClient>,
    settings: ClientSettings,
    request: OxHttpRequest,
    options: OxWebSocketOptions,
) -> Result<(OxWebSocketHandle, HttpResponse), OxWebSocketConnectError> {
    let logger_id = settings.logger_id;
    let mut url = parse_url(&request)?;
    let ws_scheme = url.scheme().to_owned();
    options.validate()?;
    let mut headers = match request.headers {
        Some(headers) => headers.to_header_map()?,
        None => header::HeaderMap::new(),
    };
    let client = RequestClient::for_web_socket(settings, parent.as_ref())?;
    add_default_headers(&mut headers, &client.default_headers);
    if headers.keys().any(is_handshake_header) {
        return Err(error(
            OxWebSocketErrorKind::Configuration,
            "WebSocket handshake headers are managed by oxhttp",
        )
        .into());
    }
    let read_timeout = match request.read_timeout {
        Some(timeout) => Some(std_duration(timeout)?),
        None => client.read_timeout,
    };

    // The upgrade is a plain HTTP request; both schemes are special, so this cannot fail.
    let http_scheme = if ws_scheme == "ws" { "http" } else { "https" };
    url.set_scheme(http_scheme).unwrap();
    // RFC 6455, section 4.1: the opening handshake.
    let key = generate_key();
    let mut http_request = client
        .client
        .get(url)
        .version(reqwest::Version::HTTP_11)
        .headers(headers)
        .header(header::CONNECTION, "upgrade")
        .header(header::UPGRADE, "websocket")
        .header(header::SEC_WEBSOCKET_VERSION, "13")
        .header(header::SEC_WEBSOCKET_KEY, &key);
    if !options.protocols.is_empty() {
        // Validated as tokens above, so this is a valid header value.
        http_request =
            http_request.header(header::SEC_WEBSOCKET_PROTOCOL, options.protocols.join(", "));
    }
    if let Some(timeout) = request.timeout {
        http_request = http_request.timeout(std_duration(timeout)?);
    }
    let response = match read_timeout {
        Some(timeout) => tokio::time::timeout(timeout, http_request.send())
            .await
            .map_err(|_| OxHttpError::OxHttpTimeoutError)?,
        None => http_request.send().await,
    }?;

    let status = response.status();
    let protocol = match validate_handshake(&response, &key, &options.protocols) {
        Ok(protocol) => protocol,
        Err(mut e) => {
            e.status_code = Some(status.as_u16());
            let mut e = OxWebSocketConnectError::from(e);
            if status != reqwest::StatusCode::SWITCHING_PROTOCOLS {
                e.request_error = status_code_error(response, None).await;
            }
            return Err(e);
        }
    };
    let mut head = response_head(&response);
    if let Some((_, rest)) = head.url.split_once(':') {
        head.url = format!("{ws_scheme}:{rest}");
    }
    let upgraded = response.upgrade().await.map_err(|e| {
        let mut e = OxWebSocketConnectError::from(e);
        e.error.status_code = Some(status.as_u16());
        e
    })?;
    let config = WebSocketConfig::default()
        .max_message_size(Some(options.max_message_size as usize))
        .max_frame_size(Some(options.max_message_size as usize));
    let socket =
        WebSocketStream::from_raw_socket(LastRead::new(upgraded), Role::Client, Some(config)).await;
    let (commands, receiver) = mpsc::channel(32);
    let (consumed, consumed_receiver) = watch::channel(0);
    let handle = OxWebSocketHandle {
        session: Mutex::new(Some(Session {
            socket,
            commands: receiver,
            unread: Unread::new(consumed_receiver),
            heartbeat: Heartbeat::new(
                options
                    .ping_interval_ms
                    .map(|interval| Duration::from_millis(interval.into())),
            ),
        })),
        commands,
        consumed,
        cancel: client.cancel_token.child_token(),
        protocol,
        close_timeout: Duration::from_millis(options.close_timeout_ms.into()),
        send_timeout: Duration::from_millis(options.send_timeout_ms.into()),
        logger_id,
    };
    Ok((handle, head))
}

/// Returns the `ws://` or `wss://` URL of `request` with its query parameters.
fn parse_url(request: &OxHttpRequest) -> Result<reqwest::Url, OxWebSocketError> {
    let mut url = reqwest::Url::parse(&request.url)
        .map_err(|e| error(OxWebSocketErrorKind::Configuration, e.to_string()))?;
    if !matches!(url.scheme(), "ws" | "wss")
        || url.host_str().is_none()
        || url.fragment().is_some()
        || !url.username().is_empty()
        || url.password().is_some()
    {
        return Err(error(
            OxWebSocketErrorKind::Configuration,
            "Expected a ws:// or wss:// URL without credentials or fragment",
        ));
    }
    if let Some(query) = request.query.as_ref().filter(|query| !query.is_empty()) {
        url.query_pairs_mut().extend_pairs(query);
    }
    Ok(url)
}

/// Whether the opening handshake sets the header `name` itself.
fn is_handshake_header(name: &HeaderName) -> bool {
    matches!(name.as_str(), "host" | "connection" | "upgrade")
        || name.as_str().starts_with("sec-websocket-")
}

impl OxWebSocketOptions {
    /// Fails if a limit is zero or a subprotocol is invalid.
    fn validate(&self) -> Result<(), OxWebSocketError> {
        if self.max_message_size == 0
            || self.close_timeout_ms == 0
            || self.send_timeout_ms == 0
            || self.ping_interval_ms == Some(0)
        {
            return Err(error(
                OxWebSocketErrorKind::Configuration,
                "Limits, timeouts and the ping interval must be positive",
            ));
        }
        for (i, protocol) in self.protocols.iter().enumerate() {
            if protocol.is_empty()
                || !protocol.bytes().all(is_token)
                || self.protocols[..i].contains(protocol)
            {
                return Err(error(
                    OxWebSocketErrorKind::Configuration,
                    "Subprotocols must be unique HTTP tokens",
                ));
            }
        }
        Ok(())
    }
}

/// Checks the server's handshake response and returns the selected subprotocol.
fn validate_handshake(
    response: &reqwest::Response,
    key: &str,
    protocols: &[String],
) -> Result<Option<String>, OxWebSocketError> {
    let fail = |message: String| Err(error(OxWebSocketErrorKind::Handshake, message));
    if response.version() != reqwest::Version::HTTP_11 {
        return fail(format!(
            "Expected an HTTP/1.1 response, but got {:?}",
            response.version()
        ));
    }
    if response.status() != reqwest::StatusCode::SWITCHING_PROTOCOLS {
        return fail(format!("Unexpected status code: {}", response.status()));
    }
    let headers = response.headers();
    let get = |name: &HeaderName| headers.get(name).and_then(|v| v.to_str().ok());
    // `Connection` is a token list, e.g. `keep-alive, Upgrade`.
    let connection_upgrade = headers
        .get_all(header::CONNECTION)
        .iter()
        .filter_map(|v| v.to_str().ok())
        .flat_map(|v| v.split(','))
        .any(|token| token.trim().eq_ignore_ascii_case("upgrade"));
    if !connection_upgrade {
        return fail(format!(
            "Expected `Connection: upgrade`, but got {:?}",
            get(&header::CONNECTION)
        ));
    }
    if !get(&header::UPGRADE).is_some_and(|v| v.eq_ignore_ascii_case("websocket")) {
        return fail(format!(
            "Expected `Upgrade: websocket`, but got {:?}",
            get(&header::UPGRADE)
        ));
    }
    if get(&header::SEC_WEBSOCKET_ACCEPT) != Some(derive_accept_key(key.as_bytes()).as_str()) {
        return fail(format!(
            "Invalid Sec-WebSocket-Accept: {:?}",
            get(&header::SEC_WEBSOCKET_ACCEPT)
        ));
    }
    // The server must select one of the requested subprotocols, or none if none was requested.
    let protocol = get(&header::SEC_WEBSOCKET_PROTOCOL).map(str::to_owned);
    match &protocol {
        None if !protocols.is_empty() => fail("Expected the server to select a subprotocol".into()),
        Some(p) if !protocols.contains(p) => fail(format!("Unexpected subprotocol: {p}")),
        _ => Ok(protocol),
    }
}

/// Whether `b` may appear in an HTTP token (RFC 9110, section 5.6.2).
fn is_token(b: u8) -> bool {
    b.is_ascii_alphanumeric() || b"!#$%&'*+-.^_`|~".contains(&b)
}

/// Returns the subprotocol selected by the server.
#[frb(sync)]
pub fn web_socket_protocol(handle: &OxWebSocketHandle) -> Option<String> {
    handle.protocol.clone()
}

/// Starts the session task, which emits all events to `sink`; allowed only once.
///
/// Consumed messages must be reported with `web_socket_consumed`: the session stops reading
/// while 64 MiB of messages are unread.
// Install the sink before polling the socket: early server messages cannot be lost.
pub async fn web_socket_listen(
    handle: &OxWebSocketHandle,
    sink: StreamSink<OxWebSocketEvent>,
) -> Result<(), OxWebSocketError> {
    let session = handle.session.lock().unwrap().take().ok_or_else(|| {
        error(
            OxWebSocketErrorKind::Configuration,
            "WebSocket already has a listener",
        )
    })?;
    let cancel = handle.cancel.clone();
    let close_timeout = handle.close_timeout;
    let send_timeout = handle.send_timeout;
    tokio::spawn(logger::scope(handle.logger_id, async move {
        run_session(session, cancel, close_timeout, send_timeout, |event| {
            sink.add(event).is_ok()
        })
        .await;
    }));
    Ok(())
}

/// Reports that the listener received `messages` more messages, so that others can follow.
///
/// May be called for several messages at once, but for less than 64 MiB.
#[frb(sync)]
pub fn web_socket_consumed(handle: &OxWebSocketHandle, messages: u32) {
    handle
        .consumed
        .send_modify(|consumed| *consumed += u64::from(messages));
}

/// Sends commands and emits received messages until the connection ends or `cancel` fires.
///
/// Stops early once `emit` returns `false`; a failure is emitted as the last event.
async fn run_session(
    mut session: Session,
    cancel: CancellationToken,
    close_timeout: Duration,
    send_timeout: Duration,
    mut emit: impl FnMut(OxWebSocketEvent) -> bool,
) {
    let mut close_deadline = None;
    session.heartbeat.restart();
    let operation = async {
        loop {
            let deadline =
                close_deadline.unwrap_or_else(|| Instant::now() + Duration::from_secs(86400));
            // While closing, the peer's close frame may follow messages that nobody reads anymore.
            let full = close_deadline.is_none() && session.unread.is_full();
            let ping = close_deadline.is_none() && !full && session.heartbeat.interval.is_some();
            tokio::select! {
                // Read before checking for an answer to the last ping: it may have arrived while
                // a message was sent or the app was suspended.
                biased;
                _ = tokio::time::sleep_until(deadline), if close_deadline.is_some() => {
                    return Err(error(OxWebSocketErrorKind::Timeout, "WebSocket close handshake timed out"));
                }
                command = session.commands.recv() => {
                    let Some(command) = command else { return Ok(()) };
                    if close_deadline.is_some() {
                        let _ = command.reply.send(Err(closed()));
                        continue;
                    }
                    if matches!(command.message, Message::Close(_)) {
                        close_deadline = Some(Instant::now() + close_timeout);
                    }
                    let timeout = if close_deadline.is_some() { close_timeout.min(send_timeout) } else { send_timeout };
                    let result = tokio::time::timeout(timeout, session.socket.send(command.message)).await
                        .map_err(|_| error(OxWebSocketErrorKind::Timeout, "WebSocket send timed out"))
                        .and_then(|result| result.map_err(map_error));
                    let _ = command.reply.send(result.clone());
                    result?;
                }
                changed = session.unread.consumed.changed(), if full => {
                    // Fails only if the handle was dropped, which aborts the session anyway.
                    if changed.is_err() { return Ok(()) }
                    // The peer's answer could not be read in the meantime.
                    session.heartbeat.restart();
                }
                message = session.socket.next(), if !full => {
                    match message {
                        Some(Ok(Message::Text(text))) => {
                            session.unread.add(text.len());
                            if !emit(OxWebSocketEvent::Message(OxWebSocketMessage::Text(text.as_str().to_owned()))) { return Ok(()) }
                        }
                        Some(Ok(Message::Binary(bytes))) => {
                            session.unread.add(bytes.len());
                            if !emit(OxWebSocketEvent::Message(OxWebSocketMessage::Binary(bytes.to_vec()))) { return Ok(()) }
                        }
                        Some(Ok(Message::Ping(_))) => {
                            // Tungstenite queues the pong; flush it even if the app never sends data.
                            tokio::time::timeout(send_timeout, session.socket.flush()).await
                                .map_err(|_| error(OxWebSocketErrorKind::Timeout, "WebSocket pong timed out"))?.map_err(map_error)?;
                        }
                        Some(Ok(Message::Pong(_))) => {}
                        Some(Ok(Message::Close(frame))) => {
                            log::debug!("WebSocket closed by the peer: {frame:?}");
                            // Flush the automatic close reply before dropping the transport.
                            tokio::time::timeout(close_timeout, session.socket.flush()).await
                                .map_err(|_| error(OxWebSocketErrorKind::Timeout, "WebSocket close reply timed out"))?.map_err(map_error)?;
                            // RFC 6455, section 7.1.5: 1005 stands for a close frame without a status code.
                            let (code, reason) = frame
                                .map_or((1005, String::new()), |f| (f.code.into(), f.reason.as_str().to_owned()));
                            emit(OxWebSocketEvent::Closed { code, reason });
                            return Ok(());
                        }
                        // Raw frames are only produced when writing, never when reading.
                        Some(Ok(Message::Frame(_))) => {}
                        Some(Err(e)) => return Err(map_error(e)),
                        None => return Err(error(OxWebSocketErrorKind::Connection, "WebSocket ended without a close frame")),
                    }
                }
                _ = tokio::time::sleep_until(session.heartbeat.next), if ping => {
                    if session.heartbeat.is_unanswered(session.socket.get_ref().last_read()) {
                        return Err(error(OxWebSocketErrorKind::Timeout, "The server did not answer a WebSocket ping"));
                    }
                    session.heartbeat.ping();
                    tokio::time::timeout(send_timeout, session.socket.send(Message::Ping(Default::default()))).await
                        .map_err(|_| error(OxWebSocketErrorKind::Timeout, "WebSocket ping timed out"))?.map_err(map_error)?;
                }
            }
        }
    };
    // Cancellation interrupts every IO operation, including automatic control replies.
    let result: Result<(), OxWebSocketError> = tokio::select! {
        _ = cancel.cancelled() => {
            log::debug!("WebSocket aborted");
            Ok(())
        },
        result = operation => result,
    };
    drop(session);
    match &result {
        Ok(()) => log::debug!("WebSocket session ended"),
        Err(e) => log::debug!("WebSocket session failed: {e:?}"),
    }
    if let Err(e) = result {
        emit(OxWebSocketEvent::Error(e));
    }
    // Drop receiver/socket before the sink, resolving queued senders and ending Dart's stream.
}

/// Passes `message` to the session task and waits until it is sent.
async fn command(handle: &OxWebSocketHandle, message: Message) -> Result<(), OxWebSocketError> {
    let (reply, receive) = oneshot::channel();
    logger::scope(handle.logger_id, async {
        if let Message::Close(frame) = &message {
            log::debug!("Closing the WebSocket: {frame:?}");
        }
        tokio::select! {
            _ = handle.cancel.cancelled() => Err(closed()),
            result = async {
                handle.commands.send(Command { message, reply }).await.map_err(|_| closed())?;
                receive.await.map_err(|_| closed())?
            } => result,
        }
    })
    .await
}

/// Sends `message` and waits until it is written.
pub async fn web_socket_send(
    handle: &OxWebSocketHandle,
    message: OxWebSocketMessage,
) -> Result<(), OxWebSocketError> {
    command(
        handle,
        match message {
            OxWebSocketMessage::Text(text) => Message::Text(text.into()),
            OxWebSocketMessage::Binary(bytes) => Message::Binary(bytes.into()),
        },
    )
    .await
}

/// Sends `buffer`, which must be UTF-8 if `is_text`, as one message and waits until it is
/// written.
pub async fn web_socket_send_buffer(
    handle: &OxWebSocketHandle,
    buffer: RustAutoOpaque<NativeBuffer>,
    is_text: bool,
) -> Result<(), OxWebSocketError> {
    let bytes = native_buffer::take(buffer);
    let message = if is_text {
        let text = String::from_utf8(bytes)
            .map_err(|e| error(OxWebSocketErrorKind::Configuration, e.to_string()))?;
        Message::Text(text.into())
    } else {
        Message::Binary(bytes.into())
    };
    command(handle, message).await
}

/// Sends a close frame; the session ends when the peer replies or `close_timeout` passes.
///
/// Without a `code`, the frame is empty and `reason` must be empty too.
pub async fn web_socket_close(
    handle: &OxWebSocketHandle,
    code: Option<u16>,
    reason: String,
) -> Result<(), OxWebSocketError> {
    let valid = code.map_or(reason.is_empty(), valid_close_code);
    if !valid || reason.len() > 123 {
        return Err(error(
            OxWebSocketErrorKind::Configuration,
            "Invalid close code, reason without a code or reason exceeds 123 UTF-8 bytes",
        ));
    }
    let frame = code.map(|code| CloseFrame {
        code: code.into(),
        reason: reason.into(),
    });
    command(handle, Message::Close(frame)).await
}

/// Whether an application may send `code` (RFC 6455, section 7.4).
fn valid_close_code(code: u16) -> bool {
    matches!(code, 1000..=1003 | 1007..=1013 | 3000..=4999)
}

/// Drops the connection without a close handshake.
#[frb(sync)]
pub fn web_socket_abort(handle: &OxWebSocketHandle) {
    handle.cancel.cancel();
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;
    use std::net::{TcpListener, TcpStream};
    use tungstenite::{
        protocol::frame::{
            coding::{Data, OpCode},
            Frame,
        },
        Message as FrameMessage,
    };

    /// Fails a test that hangs; long enough for a busy CI runner.
    const HANG_TIMEOUT: Duration = Duration::from_secs(10);

    /// Connects to a blocking test server that runs `handler` on the accepted socket.
    async fn server(
        handler: impl FnOnce(tungstenite::WebSocket<TcpStream>) + Send + 'static,
    ) -> (OxWebSocketHandle, tokio::task::JoinHandle<()>) {
        server_with_pings(None, handler).await
    }

    /// Like [`server`], but the client sends pings every `ping_interval_ms`.
    async fn server_with_pings(
        ping_interval_ms: Option<u32>,
        handler: impl FnOnce(tungstenite::WebSocket<TcpStream>) + Send + 'static,
    ) -> (OxWebSocketHandle, tokio::task::JoinHandle<()>) {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let url = format!("ws://{}", listener.local_addr().unwrap());
        let task = tokio::task::spawn_blocking(move || {
            let (stream, _) = listener.accept().unwrap();
            stream.set_read_timeout(Some(HANG_TIMEOUT)).unwrap();
            handler(tungstenite::accept(stream).unwrap());
        });
        let settings = ClientSettings {
            proxy_settings: Some(crate::api::client::ProxySettings::NoProxy),
            ..ClientSettings::default()
        };
        let (handle, response) = web_socket_connect(
            None,
            settings,
            request(url),
            options(ping_interval_ms),
            None,
        )
        .await
        .unwrap();
        assert_eq!(response.status_code, 101);
        assert!(response.url.starts_with("ws://"));
        (handle, task)
    }

    /// Returns the handshake request for `url`.
    fn request(url: String) -> OxHttpRequest {
        OxHttpRequest {
            method: crate::api::http::HttpMethod {
                method: "GET".into(),
            },
            url,
            query: None,
            headers: None,
            body: None,
            body_stream: None,
            send_progress: None,
            redirect_settings: None,
            timeout: None,
            read_timeout: None,
            isolate: None,
        }
    }

    /// Returns options with short timeouts.
    fn options(ping_interval_ms: Option<u32>) -> OxWebSocketOptions {
        OxWebSocketOptions {
            protocols: vec![],
            max_message_size: 1024,
            close_timeout_ms: 100,
            send_timeout_ms: 1000,
            ping_interval_ms,
        }
    }

    /// Runs the session of `handle`, collecting its events in a channel.
    fn listen(
        handle: &OxWebSocketHandle,
    ) -> (
        mpsc::UnboundedReceiver<OxWebSocketEvent>,
        tokio::task::JoinHandle<()>,
    ) {
        let session = handle.session.lock().unwrap().take().unwrap();
        let cancel = handle.cancel.clone();
        let close_timeout = handle.close_timeout;
        let send_timeout = handle.send_timeout;
        let (sender, receiver) = mpsc::unbounded_channel();
        let task = tokio::spawn(async move {
            run_session(session, cancel, close_timeout, send_timeout, |event| {
                sender.send(event).is_ok()
            })
            .await;
        });
        (receiver, task)
    }

    /// Limits the unread messages of `handle`, before [`listen`], to `messages` messages of
    /// `bytes` bytes.
    fn limit_unread(handle: &OxWebSocketHandle, messages: usize, bytes: usize) {
        let mut session = handle.session.lock().unwrap();
        session.as_mut().unwrap().unread.limit = messages * (bytes + MESSAGE_OVERHEAD);
    }

    /// Receives `count` messages and asserts that no other event follows for now.
    async fn receive_exactly(events: &mut mpsc::UnboundedReceiver<OxWebSocketEvent>, count: usize) {
        for _ in 0..count {
            let event = tokio::time::timeout(HANG_TIMEOUT, events.recv()).await;
            assert!(matches!(event, Ok(Some(OxWebSocketEvent::Message(_)))));
        }
        let next = tokio::time::timeout(Duration::from_millis(200), events.recv()).await;
        assert!(next.is_err(), "received more than {count} messages");
    }

    #[tokio::test]
    async fn stops_reading_until_messages_are_consumed() {
        let (handle, server) = server(|mut socket| {
            for i in 0..6 {
                // Empty messages count too.
                let size = if i % 2 == 0 { 0 } else { 10 };
                socket.send(FrameMessage::Binary(vec![i; size].into())).unwrap();
            }
            socket.close(None).unwrap();
            assert!(matches!(socket.read().unwrap(), FrameMessage::Text(text) if text == "still sending"));
            assert!(matches!(socket.read().unwrap(), FrameMessage::Close(_)));
        })
        .await;
        limit_unread(&handle, 2, 5);
        let (mut events, task) = listen(&handle);

        receive_exactly(&mut events, 2).await;
        web_socket_send(&handle, OxWebSocketMessage::Text("still sending".into()))
            .await
            .unwrap();
        web_socket_consumed(&handle, 1);
        receive_exactly(&mut events, 1).await;
        web_socket_consumed(&handle, 2);
        receive_exactly(&mut events, 2).await;
        web_socket_consumed(&handle, 2);
        assert!(matches!(
            events.recv().await,
            Some(OxWebSocketEvent::Message(OxWebSocketMessage::Binary(bytes))) if bytes == [5; 10]
        ));
        web_socket_consumed(&handle, 1);
        assert!(matches!(
            events.recv().await,
            Some(OxWebSocketEvent::Closed { code: 1005, .. })
        ));
        task.await.unwrap();
        server.await.unwrap();
    }

    #[tokio::test]
    async fn closes_while_messages_are_unread() {
        let (handle, server) = server(|mut socket| {
            for _ in 0..5 {
                socket.send(FrameMessage::text("unread")).unwrap();
            }
            assert!(matches!(socket.read().unwrap(), FrameMessage::Close(_)));
            // Sends the queued close reply.
            let _ = socket.flush();
        })
        .await;
        limit_unread(&handle, 2, 6);
        let (mut events, task) = listen(&handle);

        receive_exactly(&mut events, 2).await;
        web_socket_close(&handle, Some(1000), "done".into())
            .await
            .unwrap();
        for _ in 0..3 {
            assert!(matches!(
                events.recv().await,
                Some(OxWebSocketEvent::Message(_))
            ));
        }
        assert!(matches!(
            events.recv().await,
            Some(OxWebSocketEvent::Closed { code: 1000, .. })
        ));
        task.await.unwrap();
        server.await.unwrap();
    }

    #[tokio::test]
    async fn aborts_while_messages_are_unread() {
        let (handle, server) = server(|mut socket| {
            for _ in 0..5 {
                socket.send(FrameMessage::text("unread")).unwrap();
            }
            assert!(socket.read().is_err());
        })
        .await;
        limit_unread(&handle, 2, 6);
        let (mut events, task) = listen(&handle);

        receive_exactly(&mut events, 2).await;
        web_socket_abort(&handle);
        assert!(events.recv().await.is_none());
        task.await.unwrap();
        server.await.unwrap();
    }

    /// Asserts that the session ends because a ping was not answered.
    async fn assert_unanswered_ping(events: &mut mpsc::UnboundedReceiver<OxWebSocketEvent>) {
        let event = tokio::time::timeout(HANG_TIMEOUT, events.recv()).await;
        assert!(matches!(
            event,
            Ok(Some(OxWebSocketEvent::Error(OxWebSocketError {
                kind: OxWebSocketErrorKind::Timeout,
                message,
                ..
            }))) if message.contains("did not answer")
        ));
        assert!(events.recv().await.is_none());
    }

    #[tokio::test]
    async fn sends_pings_until_the_connection_is_closed() {
        let (handle, server) = server_with_pings(Some(50), |mut socket| {
            for _ in 0..5 {
                // Reading the next message sends the queued pong.
                assert!(matches!(socket.read().unwrap(), FrameMessage::Ping(_)));
            }
            socket.close(None).unwrap();
            while !matches!(socket.read().unwrap(), FrameMessage::Close(_)) {}
        })
        .await;
        let (mut events, task) = listen(&handle);
        assert!(matches!(
            events.recv().await,
            Some(OxWebSocketEvent::Closed { code: 1005, .. })
        ));
        task.await.unwrap();
        server.await.unwrap();
    }

    #[tokio::test]
    async fn fails_if_a_ping_is_not_answered() {
        let (release, released) = std::sync::mpsc::channel();
        let (handle, server) = server_with_pings(Some(100), move |_socket| {
            released.recv_timeout(HANG_TIMEOUT).unwrap();
        })
        .await;
        let (mut events, task) = listen(&handle);
        assert_unanswered_ping(&mut events).await;
        task.await.unwrap();
        release.send(()).unwrap();
        server.await.unwrap();
    }

    #[tokio::test]
    async fn takes_parts_of_a_message_as_an_answer() {
        let (handle, server) = server_with_pings(Some(200), |mut socket| {
            // An unmasked binary frame of 20 bytes, sent for longer than two intervals.
            let stream = socket.get_mut();
            stream.write_all(&[0x82, 20]).unwrap();
            for i in 0..20 {
                std::thread::sleep(Duration::from_millis(50));
                stream.write_all(&[i]).unwrap();
            }
            while !matches!(socket.read().unwrap(), FrameMessage::Text(_)) {}
        })
        .await;
        let (mut events, task) = listen(&handle);
        assert!(matches!(
            events.recv().await,
            Some(OxWebSocketEvent::Message(OxWebSocketMessage::Binary(bytes))) if bytes.len() == 20
        ));
        web_socket_send(&handle, OxWebSocketMessage::Text("done".into()))
            .await
            .unwrap();
        server.await.unwrap();
        web_socket_abort(&handle);
        task.await.unwrap();
    }

    #[tokio::test]
    async fn expects_no_answer_to_pings_while_messages_are_unread() {
        let (release, released) = std::sync::mpsc::channel();
        let (handle, server) = server_with_pings(Some(100), move |mut socket| {
            for _ in 0..3 {
                socket.send(FrameMessage::text("unread")).unwrap();
            }
            released.recv_timeout(HANG_TIMEOUT).unwrap();
        })
        .await;
        limit_unread(&handle, 2, 6);
        let (mut events, task) = listen(&handle);

        receive_exactly(&mut events, 2).await;
        tokio::time::sleep(Duration::from_millis(500)).await;
        assert!(events.try_recv().is_err());
        web_socket_consumed(&handle, 2);
        assert!(matches!(
            events.recv().await,
            Some(OxWebSocketEvent::Message(_))
        ));
        // Now that messages are read again, the server is found to be unresponsive.
        assert_unanswered_ping(&mut events).await;
        task.await.unwrap();
        release.send(()).unwrap();
        server.await.unwrap();
    }

    #[tokio::test]
    async fn answers_ping_and_peer_close_without_application_writes() {
        let (handle, server) = server(|mut socket| {
            socket.send(FrameMessage::Ping(vec![0, 255, 128].into())).unwrap();
            assert_eq!(socket.read().unwrap(), FrameMessage::Pong(vec![0, 255, 128].into()));
            socket.close(Some(tungstenite::protocol::CloseFrame { code: 4002.into(), reason: "bye".into() })).unwrap();
            assert!(matches!(socket.read().unwrap(), FrameMessage::Close(Some(frame)) if u16::from(frame.code) == 4002 && frame.reason == "bye"));
        }).await;
        let (mut events, task) = listen(&handle);
        assert!(
            matches!(events.recv().await, Some(OxWebSocketEvent::Closed { code: 4002, reason }) if reason == "bye")
        );
        assert!(events.recv().await.is_none());
        task.await.unwrap();
        server.await.unwrap();
    }

    #[tokio::test]
    async fn reassembles_fragmented_text_with_interleaved_ping() {
        let (handle, server) = server(|mut socket| {
            socket
                .send(FrameMessage::Frame(Frame::message(
                    b"hel".to_vec(),
                    OpCode::Data(Data::Text),
                    false,
                )))
                .unwrap();
            socket.send(FrameMessage::Ping(vec![1].into())).unwrap();
            socket
                .send(FrameMessage::Frame(Frame::message(
                    b"lo".to_vec(),
                    OpCode::Data(Data::Continue),
                    true,
                )))
                .unwrap();
            assert!(matches!(socket.read().unwrap(), FrameMessage::Pong(_)));
            socket.close(None).unwrap();
            assert!(matches!(socket.read().unwrap(), FrameMessage::Close(_)));
        })
        .await;
        let (mut events, task) = listen(&handle);
        assert!(
            matches!(events.recv().await, Some(OxWebSocketEvent::Message(OxWebSocketMessage::Text(text))) if text == "hello")
        );
        assert!(matches!(
            events.recv().await,
            Some(OxWebSocketEvent::Closed { code: 1005, .. })
        ));
        task.await.unwrap();
        server.await.unwrap();
    }

    #[tokio::test]
    async fn times_out_if_peer_does_not_reply_to_close() {
        let (release, released) = std::sync::mpsc::channel();
        let (handle, server) = server(move |mut socket| {
            assert!(matches!(socket.read().unwrap(), FrameMessage::Close(Some(frame)) if u16::from(frame.code) == 4001 && frame.reason == "done"));
            // Reading queues the automatic reply, but deliberately do not flush it.
            released.recv_timeout(HANG_TIMEOUT).unwrap();
        }).await;
        let (mut events, task) = listen(&handle);
        web_socket_close(&handle, Some(4001), "done".into())
            .await
            .unwrap();
        assert!(matches!(
            events.recv().await,
            Some(OxWebSocketEvent::Error(OxWebSocketError {
                kind: OxWebSocketErrorKind::Timeout,
                ..
            }))
        ));
        assert!(events.recv().await.is_none());
        assert!(matches!(
            web_socket_send(&handle, OxWebSocketMessage::Text("late".into())).await,
            Err(OxWebSocketError {
                kind: OxWebSocketErrorKind::Closed,
                ..
            })
        ));
        task.await.unwrap();
        release.send(()).unwrap();
        server.await.unwrap();
    }

    #[tokio::test]
    async fn rejects_invalid_utf8() {
        let (handle, server) = server(|mut socket| {
            socket
                .send(FrameMessage::Frame(Frame::message(
                    vec![255],
                    OpCode::Data(Data::Text),
                    true,
                )))
                .unwrap();
        })
        .await;
        let (mut events, task) = listen(&handle);
        assert!(matches!(
            events.recv().await,
            Some(OxWebSocketEvent::Error(OxWebSocketError {
                kind: OxWebSocketErrorKind::Protocol,
                ..
            }))
        ));
        task.await.unwrap();
        server.await.unwrap();
    }

    #[tokio::test]
    async fn reports_abrupt_disconnect() {
        let (handle, server) = server(drop).await;
        let (mut events, task) = listen(&handle);
        assert!(matches!(
            events.recv().await,
            Some(OxWebSocketEvent::Error(_))
        ));
        assert!(events.recv().await.is_none());
        task.await.unwrap();
        server.await.unwrap();
    }

    #[tokio::test]
    async fn dropping_handle_stops_session_and_releases_socket() {
        let (handle, server) = server(|mut socket| {
            assert!(socket.read().is_err());
        })
        .await;
        let (mut events, task) = listen(&handle);
        drop(handle);
        tokio::time::timeout(HANG_TIMEOUT, task)
            .await
            .unwrap()
            .unwrap();
        assert!(events.recv().await.is_none());
        server.await.unwrap();
    }

    /// Builds a handshake response with the given status and headers.
    fn handshake_response(status: u16, headers: &[(&str, &str)]) -> reqwest::Response {
        let mut response = tungstenite::http::Response::builder().status(status);
        for (name, value) in headers {
            response = response.header(*name, *value);
        }
        response.body(Vec::<u8>::new()).unwrap().into()
    }

    #[test]
    fn validates_handshake_response() {
        let key = generate_key();
        let accept = derive_accept_key(key.as_bytes());
        let valid = [
            ("connection", "keep-alive, Upgrade"),
            ("upgrade", "WebSocket"),
            ("sec-websocket-accept", accept.as_str()),
        ];
        let validate = |status, headers: &[(&str, &str)], protocols: &[&str]| {
            let protocols: Vec<String> = protocols.iter().map(|p| p.to_string()).collect();
            validate_handshake(&handshake_response(status, headers), &key, &protocols)
        };
        let with = |extra: (&'static str, &'static str)| {
            let mut headers = valid.to_vec();
            headers.push(extra);
            headers
        };

        assert_eq!(validate(101, &valid, &[]).unwrap(), None);
        assert_eq!(
            validate(101, &with(("sec-websocket-protocol", "b")), &["a", "b"]).unwrap(),
            Some("b".to_owned())
        );

        type Case<'a> = (u16, Vec<(&'a str, &'a str)>, &'a [&'a str]);
        let failures: [Case; 7] = [
            (200, valid.to_vec(), &[]),
            (101, valid[1..].to_vec(), &[]),
            (101, vec![valid[0], valid[2]], &[]),
            (
                101,
                vec![valid[0], valid[1], ("sec-websocket-accept", "wrong")],
                &[],
            ),
            (101, valid.to_vec(), &["a"]),
            (101, with(("sec-websocket-protocol", "c")), &["a", "b"]),
            (101, with(("sec-websocket-protocol", "a")), &[]),
        ];
        for (status, headers, protocols) in failures {
            assert!(matches!(
                validate(status, &headers, protocols),
                Err(OxWebSocketError {
                    kind: OxWebSocketErrorKind::Handshake,
                    ..
                })
            ));
        }
    }

    #[test]
    fn close_code_validation_excludes_reserved_codes() {
        for code in [1000, 1001, 1002, 1003, 1007, 1013, 3000, 4999] {
            assert!(valid_close_code(code));
        }
        for code in [
            0, 999, 1004, 1005, 1006, 1014, 1015, 2000, 2999, 5000, 65535,
        ] {
            assert!(!valid_close_code(code));
        }
    }
}
