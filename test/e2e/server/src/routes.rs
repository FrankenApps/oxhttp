//! Transport-independent request handling shared by the HTTP/1.1, HTTP/2 and HTTP/3 servers.

use std::collections::HashMap;
use std::net::SocketAddr;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use bytes::Bytes;
use http::header::{CONTENT_ENCODING, CONTENT_TYPE, LOCATION, SET_COOKIE};
use http::request::Parts;
use http::{HeaderName, HeaderValue, StatusCode};
use serde_json::{json, Value};
use tokio::sync::Notify;

/// The text `compressed`, compressed with gzip.
const GZIP_TEXT: &[u8] = &[
    0x1f, 0x8b, 0x08, 0x00, 0x00, 0x00, 0x00, 0x00, 0x02, 0xff, 0x4b, 0xce, 0xcf, 0x2d, 0x28, 0x4a,
    0x2d, 0x2e, 0x4e, 0x4d, 0x01, 0x00, 0x1e, 0x4b, 0x56, 0x97, 0x0a, 0x00, 0x00, 0x00,
];

/// The ports the server listens on.
#[derive(Clone, Copy, Debug)]
pub struct Ports {
    /// Plain HTTP/1.1 and h2c (HTTP/2 with prior knowledge), also `ws://`.
    pub http: u16,
    /// HTTP/1.1 and HTTP/2 over TLS (ALPN), also `wss://`.
    pub https: u16,
    /// HTTP/3 over QUIC (UDP).
    pub h3: u16,
}

/// State shared by all connections.
pub struct State {
    /// The PEM of the generated CA that signed the server certificate.
    pub ca_pem: String,
    /// The PEM of a generated CA that signed nothing.
    pub unrelated_ca_pem: String,
    /// The SHA-256 hash of the server's public key in hexadecimal.
    pub public_key_sha256: String,
    /// The ports of all listeners, reported by `/info`.
    pub ports: Ports,
    /// Logs every request and connection error to stderr.
    pub verbose: bool,
    /// The progress of the `/stream` responses by their `id`.
    streams: Mutex<HashMap<String, StreamRecord>>,
}

impl State {
    /// Creates the state of a server with no streams recorded yet.
    pub fn new(
        ca_pem: String,
        unrelated_ca_pem: String,
        public_key_sha256: String,
        ports: Ports,
        verbose: bool,
    ) -> Self {
        Self {
            ca_pem,
            unrelated_ca_pem,
            public_key_sha256,
            ports,
            verbose,
            streams: Mutex::new(HashMap::new()),
        }
    }

    /// Updates the record of the stream `id` in place.
    fn update_stream(&self, id: &str, update: impl FnOnce(&mut StreamRecord)) {
        let mut streams = self.streams.lock().unwrap();
        update(streams.entry(id.to_owned()).or_default());
    }

    /// Returns a copy of the record of the stream `id`, if it was requested.
    fn stream(&self, id: &str) -> Option<StreamRecord> {
        self.streams.lock().unwrap().get(id).cloned()
    }
}

/// The connection a request arrived on.
#[derive(Clone, Debug)]
pub struct ConnInfo {
    /// The number of the connection, unique within this server.
    // The address of the client is not: its HTTP/3 connections share a UDP socket.
    pub id: u64,
    /// The client's address.
    pub peer: SocketAddr,
    /// Whether the connection is encrypted.
    pub tls: bool,
    /// Notified to close the connection abruptly.
    pub close: Arc<Notify>,
}

impl ConnInfo {
    /// Describes a new connection from `peer`.
    pub fn new(peer: SocketAddr, tls: bool) -> Self {
        static NEXT_ID: AtomicU64 = AtomicU64::new(1);
        Self {
            id: NEXT_ID.fetch_add(1, Ordering::Relaxed),
            peer,
            tls,
            close: Arc::new(Notify::new()),
        }
    }
}

/// What the server observed of a `/stream` response.
#[derive(Clone, Debug, Default)]
struct StreamRecord {
    /// Chunks handed to the transport so far.
    chunks_sent: usize,
    /// All chunks were produced.
    completed: bool,
    /// The response was dropped before all chunks were produced, e.g. because
    /// the client reset the stream or closed the connection.
    aborted: bool,
}

/// A response independent of the transport.
pub struct Reply {
    /// The status code.
    pub status: StatusCode,
    /// The headers in order, duplicates allowed.
    pub headers: Vec<(HeaderName, HeaderValue)>,
    /// The body.
    pub body: ReplyBody,
}

/// The body of a [`Reply`].
pub enum ReplyBody {
    /// A body sent at once.
    Full(Bytes),
    /// A body produced chunk by chunk with a delay in between.
    Chunks(ChunkStream),
}

/// Produces the chunks of a `/stream` response and records its progress.
///
/// Dropping it before the last chunk marks the stream as aborted, which is how
/// the server observes that a client cancelled a request.
pub struct ChunkStream {
    /// Where the progress is recorded.
    state: Arc<State>,
    /// The `id` query parameter the progress is recorded under.
    id: String,
    /// The number of chunks to send.
    total: usize,
    /// The number of chunks produced so far.
    sent: usize,
    /// The delay before each chunk but the first.
    interval: Duration,
    /// The minimum size of a chunk in bytes; shorter ones are padded with spaces.
    chunk_bytes: usize,
    /// Whether `next` returned `None`, i.e. the body is complete.
    completed: bool,
    /// How to break off the response after the last chunk instead of completing it.
    abort: Option<Abort>,
}

/// How a response is broken off.
#[derive(Clone)]
enum Abort {
    /// Only the response fails; other requests on the connection continue.
    Response,
    /// The connection is closed by notifying it.
    Connection(Arc<Notify>),
}

/// The error of a response body that is broken off.
#[derive(Debug)]
pub struct Aborted;

impl std::fmt::Display for Aborted {
    /// Writes a fixed description.
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("response aborted")
    }
}

impl std::error::Error for Aborted {}

impl ChunkStream {
    /// Waits for the interval and returns the next chunk, or `None` after the last. Fails
    /// after the last if the response shall be broken off.
    pub async fn next(&mut self) -> Option<Result<Bytes, Aborted>> {
        if self.sent == self.total {
            if let Some(abort) = self.abort.take() {
                // Gives the transport time to send the chunks.
                tokio::time::sleep(Duration::from_millis(100)).await;
                if let Abort::Connection(close) = abort {
                    close.notify_one();
                    std::future::pending::<()>().await;
                }
                return Some(Err(Aborted));
            }
            self.completed = true;
            self.state.update_stream(&self.id, |r| r.completed = true);
            return None;
        }
        if self.sent > 0 && !self.interval.is_zero() {
            tokio::time::sleep(self.interval).await;
        }
        let text = format!("chunk {}\n", self.sent);
        let chunk = Bytes::from(format!("{text:<width$}", width = self.chunk_bytes));
        self.sent += 1;
        let sent = self.sent;
        self.state.update_stream(&self.id, |r| r.chunks_sent = sent);
        Some(Ok(chunk))
    }
}

impl Drop for ChunkStream {
    /// Records the stream as aborted unless it completed.
    fn drop(&mut self) {
        if !self.completed {
            self.state.update_stream(&self.id, |r| r.aborted = true);
        }
    }
}

impl Reply {
    /// Creates a reply with a body and a content type.
    fn new(status: StatusCode, content_type: &'static str, body: impl Into<Bytes>) -> Self {
        Self {
            status,
            headers: vec![(CONTENT_TYPE, HeaderValue::from_static(content_type))],
            body: ReplyBody::Full(body.into()),
        }
    }

    /// Creates a `200 OK` JSON reply.
    fn json(value: Value) -> Self {
        Self::new(StatusCode::OK, "application/json", value.to_string())
    }

    /// Creates a plain text reply.
    fn text(status: StatusCode, text: impl Into<String>) -> Self {
        Self::new(status, "text/plain; charset=utf-8", text.into())
    }
}

/// Handles a request whose body has been read completely.
///
/// Routes:
/// - `/info`: the ports and the CA certificates as JSON, as printed on start.
/// - `/echo`: the request as JSON, see [`echo`].
/// - `/delay?ms=N`: waits, then echoes.
/// - `/response-headers?name=value...`: responds with each pair as a header.
/// - `/cookies?set=...&redirect=...`: one `Set-Cookie` per `set`, optionally
///   redirects with `302`, and echoes.
/// - `/gzip`: responds with the text `compressed`, always compressed with gzip.
/// - `/status?code=N`: responds with the status code.
/// - `/stream?id=X&chunks=N&interval_ms=M&chunk_bytes=B`: streams N chunks of at least
///   B bytes.
/// - `/abort?chunks=N&scope=S`: breaks off the response after N chunks (default 1), either
///   only the `response` or its whole `connection` (default). Without chunks, the connection
///   is closed before the response begins.
/// - `/stream-stats?id=X`: what the server observed of the stream `id`.
///
/// `/ws` (WebSocket) is handled by the HTTP/1.1 server before reaching here.
pub async fn handle(state: &Arc<State>, conn: &ConnInfo, parts: &Parts, body: Bytes) -> Reply {
    let query: Vec<(String, String)> =
        form_urlencoded::parse(parts.uri.query().unwrap_or("").as_bytes())
            .into_owned()
            .collect();
    let param = |name: &str| {
        query
            .iter()
            .find(|(key, _)| key == name)
            .map(|(_, value)| value.as_str())
    };
    let number =
        |name: &str, default: u64| param(name).and_then(|v| v.parse().ok()).unwrap_or(default);

    if state.verbose {
        eprintln!(
            "{:?} {} {} from {}",
            parts.version, parts.method, parts.uri, conn.peer
        );
    }

    match parts.uri.path() {
        "/info" => Reply::json(json!({
            "httpPort": state.ports.http,
            "httpsPort": state.ports.https,
            "h3Port": state.ports.h3,
            "ca": state.ca_pem,
            "unrelatedCa": state.unrelated_ca_pem,
            "publicKeySha256": state.public_key_sha256,
        })),
        "/echo" => Reply::json(echo(conn, parts, &query, &body)),
        "/delay" => {
            tokio::time::sleep(Duration::from_millis(number("ms", 1000))).await;
            Reply::json(echo(conn, parts, &query, &body))
        }
        "/response-headers" => {
            let mut reply = Reply::text(StatusCode::OK, "ok");
            for (name, value) in &query {
                match (
                    HeaderName::try_from(name.as_str()),
                    HeaderValue::from_bytes(value.as_bytes()),
                ) {
                    (Ok(name), Ok(value)) => reply.headers.push((name, value)),
                    _ => {
                        return Reply::text(
                            StatusCode::BAD_REQUEST,
                            format!("invalid header {name}"),
                        )
                    }
                }
            }
            reply
        }
        "/cookies" => {
            let mut reply = Reply::json(echo(conn, parts, &query, &body));
            for (name, value) in &query {
                let Ok(value) = HeaderValue::from_bytes(value.as_bytes()) else {
                    return Reply::text(StatusCode::BAD_REQUEST, "invalid header value");
                };
                match name.as_str() {
                    "set" => reply.headers.push((SET_COOKIE, value)),
                    "redirect" => {
                        reply.status = StatusCode::FOUND;
                        reply.headers.push((LOCATION, value));
                    }
                    _ => {}
                }
            }
            reply
        }
        "/gzip" => {
            let mut reply = Reply::new(StatusCode::OK, "text/plain; charset=utf-8", GZIP_TEXT);
            reply
                .headers
                .push((CONTENT_ENCODING, HeaderValue::from_static("gzip")));
            reply
        }
        "/status" => match StatusCode::from_u16(number("code", 200) as u16) {
            Ok(status) => Reply::text(status, status.to_string()),
            Err(_) => Reply::text(StatusCode::BAD_REQUEST, "invalid status code"),
        },
        "/stream" => {
            let Some(id) = param("id") else {
                return Reply::text(StatusCode::BAD_REQUEST, "missing id");
            };
            state.update_stream(id, |r| *r = StreamRecord::default());
            Reply {
                status: StatusCode::OK,
                headers: vec![(CONTENT_TYPE, HeaderValue::from_static("text/plain"))],
                body: ReplyBody::Chunks(ChunkStream {
                    state: state.clone(),
                    id: id.to_owned(),
                    total: number("chunks", 10) as usize,
                    sent: 0,
                    interval: Duration::from_millis(number("interval_ms", 100)),
                    chunk_bytes: number("chunk_bytes", 0) as usize,
                    completed: false,
                    abort: None,
                }),
            }
        }
        "/abort" => {
            let chunks = number("chunks", 1) as usize;
            if chunks == 0 {
                conn.close.notify_one();
                std::future::pending::<()>().await;
            }
            Reply {
                status: StatusCode::OK,
                headers: vec![(CONTENT_TYPE, HeaderValue::from_static("text/plain"))],
                body: ReplyBody::Chunks(ChunkStream {
                    state: state.clone(),
                    id: "abort".to_owned(),
                    total: chunks,
                    sent: 0,
                    interval: Duration::ZERO,
                    chunk_bytes: 0,
                    completed: false,
                    abort: Some(match param("scope") {
                        Some("response") => Abort::Response,
                        _ => Abort::Connection(conn.close.clone()),
                    }),
                }),
            }
        }
        "/stream-stats" => match param("id").and_then(|id| state.stream(id)) {
            Some(record) => Reply::json(json!({
                "chunksSent": record.chunks_sent,
                "completed": record.completed,
                "aborted": record.aborted,
            })),
            None => Reply::text(StatusCode::NOT_FOUND, "unknown stream"),
        },
        _ => Reply::text(StatusCode::NOT_FOUND, "not found"),
    }
}

/// Describes a request as JSON: method, path, raw and decoded query, headers
/// in order (lowercase names, duplicates kept), body, HTTP version, whether
/// it used TLS, and the number of the connection.
pub fn echo(conn: &ConnInfo, parts: &Parts, query: &[(String, String)], body: &[u8]) -> Value {
    json!({
        "method": parts.method.as_str(),
        "path": parts.uri.path(),
        "rawQuery": parts.uri.query(),
        "query": query.iter().map(|(k, v)| [k, v]).collect::<Vec<_>>(),
        "headers": header_list(&parts.headers),
        "body": String::from_utf8_lossy(body),
        "bodyLength": body.len(),
        "version": format!("{:?}", parts.version),
        "tls": conn.tls,
        "connection": conn.id,
    })
}

/// Lists the headers as `[name, value]` pairs; values that are not UTF-8 are converted lossily.
pub fn header_list(headers: &http::HeaderMap) -> Vec<[String; 2]> {
    headers
        .iter()
        .map(|(name, value)| {
            [
                name.as_str().to_owned(),
                String::from_utf8_lossy(value.as_bytes()).into_owned(),
            ]
        })
        .collect()
}
