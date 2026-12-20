//! HTTP/1.1 WebSockets using the same TLS, proxy and DNS setup as HTTP requests.
use std::{fmt, sync::Mutex, time::Duration};

use flutter_rust_bridge::frb;
use futures_util::{SinkExt, StreamExt};
use reqwest::header::{HeaderName, HeaderValue};
use reqwest_websocket::{Message, Upgrade, WebSocket};
use tokio::sync::{mpsc, oneshot};
use tokio_util::sync::CancellationToken;

use crate::{
    api::client::{ClientSettings, RequestClient},
    api::http::HttpVersionPref,
    frb_generated::StreamSink,
};

#[derive(Clone, Copy, Debug)]
pub enum WebsocketErrorKind {
    Configuration,
    Handshake,
    Connection,
    Protocol,
    Timeout,
    Closed,
}

#[derive(Clone, Debug)]
pub struct WebsocketError {
    pub kind: WebsocketErrorKind,
    pub message: String,
    pub status_code: Option<u16>,
}

impl fmt::Display for WebsocketError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{}", self.message)
    }
}
impl std::error::Error for WebsocketError {}

fn error(kind: WebsocketErrorKind, message: impl Into<String>) -> WebsocketError {
    WebsocketError {
        kind,
        message: message.into(),
        status_code: None,
    }
}
fn closed() -> WebsocketError {
    error(WebsocketErrorKind::Closed, "WebSocket is closed")
}
fn map_error(e: reqwest_websocket::Error) -> WebsocketError {
    let kind = match &e {
        reqwest_websocket::Error::Reqwest(e) if e.is_timeout() => WebsocketErrorKind::Timeout,
        reqwest_websocket::Error::Reqwest(_) => WebsocketErrorKind::Connection,
        reqwest_websocket::Error::Handshake(_) => WebsocketErrorKind::Handshake,
        reqwest_websocket::Error::Tungstenite(
            tungstenite::Error::Io(_)
            | tungstenite::Error::Protocol(
                tungstenite::error::ProtocolError::ResetWithoutClosingHandshake,
            ),
        ) => WebsocketErrorKind::Connection,
        _ => WebsocketErrorKind::Protocol,
    };
    // Debug includes the underlying TLS / IO / protocol cause, unlike Display.
    error(kind, format!("{e:?}"))
}

#[derive(Clone, Debug)]
pub enum WebsocketMessage {
    Text(String),
    Binary(Vec<u8>),
}

pub enum WebsocketEvent {
    Message(WebsocketMessage),
    Closed { code: u16, reason: String },
    Error(WebsocketError),
}

struct Command {
    message: Message,
    reply: oneshot::Sender<Result<(), WebsocketError>>,
}
struct Session {
    socket: WebSocket,
    commands: mpsc::Receiver<Command>,
}

#[frb(opaque)]
pub struct WebsocketHandle {
    session: Mutex<Option<Session>>,
    commands: mpsc::Sender<Command>,
    cancel: CancellationToken,
    protocol: Option<String>,
    close_timeout: Duration,
    send_timeout: Duration,
}

impl Drop for WebsocketHandle {
    fn drop(&mut self) {
        self.cancel.cancel();
    }
}

pub async fn websocket_connect(
    mut settings: ClientSettings,
    url: String,
    headers: Vec<(String, String)>,
    protocols: Vec<String>,
    max_message_size: u32,
    close_timeout_ms: u32,
    send_timeout_ms: u32,
) -> Result<WebsocketHandle, WebsocketError> {
    let parsed = reqwest::Url::parse(&url)
        .map_err(|e| error(WebsocketErrorKind::Configuration, e.to_string()))?;
    if !matches!(parsed.scheme(), "ws" | "wss")
        || parsed.host_str().is_none()
        || parsed.fragment().is_some()
        || !parsed.username().is_empty()
        || parsed.password().is_some()
    {
        return Err(error(
            WebsocketErrorKind::Configuration,
            "Expected a ws:// or wss:// URL without credentials or fragment",
        ));
    }
    if max_message_size == 0 || close_timeout_ms == 0 || send_timeout_ms == 0 {
        return Err(error(
            WebsocketErrorKind::Configuration,
            "Limits and timeouts must be positive",
        ));
    }
    for (i, protocol) in protocols.iter().enumerate() {
        if protocol.is_empty()
            || !protocol.bytes().all(is_token)
            || protocols[..i].contains(protocol)
        {
            return Err(error(
                WebsocketErrorKind::Configuration,
                "Subprotocols must be unique HTTP tokens",
            ));
        }
    }
    // ALPN must agree with the HTTP/1.1 upgrade, even when HTTP/2 or HTTP/3 was requested.
    settings.http_version_pref = HttpVersionPref::Http11;
    // Redirecting an upgrade can forward credentials or downgrade wss to ws.
    settings.redirect_settings = Some(crate::api::client::RedirectSettings::NoRedirect);
    let client = RequestClient::new(settings)
        .map_err(|e| error(WebsocketErrorKind::Configuration, e.to_string()))?;
    let mut request = client.client.get(parsed);
    for (name, value) in headers {
        let name = HeaderName::from_bytes(name.as_bytes())
            .map_err(|e| error(WebsocketErrorKind::Configuration, e.to_string()))?;
        if matches!(name.as_str(), "host" | "connection" | "upgrade")
            || name.as_str().starts_with("sec-websocket-")
        {
            return Err(error(
                WebsocketErrorKind::Configuration,
                "WebSocket handshake headers are managed by oxhttp",
            ));
        }
        let value = HeaderValue::from_str(&value)
            .map_err(|e| error(WebsocketErrorKind::Configuration, e.to_string()))?;
        request = request.header(name, value);
    }
    let config = tungstenite::protocol::WebSocketConfig::default()
        .max_message_size(Some(max_message_size as usize))
        .max_frame_size(Some(max_message_size as usize));
    let response = request
        .upgrade()
        .protocols(protocols)
        .web_socket_config(config)
        .send()
        .await
        .map_err(map_error)?;
    let status = response.status().as_u16();
    let socket = response.into_websocket().await.map_err(|e| {
        let mut e = map_error(e);
        e.status_code = Some(status);
        e
    })?;
    let protocol = socket.protocol().map(str::to_owned);
    let (commands, receiver) = mpsc::channel(32);
    Ok(WebsocketHandle {
        session: Mutex::new(Some(Session {
            socket,
            commands: receiver,
        })),
        commands,
        cancel: CancellationToken::new(),
        protocol,
        close_timeout: Duration::from_millis(close_timeout_ms.into()),
        send_timeout: Duration::from_millis(send_timeout_ms.into()),
    })
}

fn is_token(b: u8) -> bool {
    b.is_ascii_alphanumeric() || b"!#$%&'*+-.^_`|~".contains(&b)
}

#[frb(sync)]
pub fn websocket_protocol(handle: &WebsocketHandle) -> Option<String> {
    handle.protocol.clone()
}

// Install the sink before polling the socket: early server messages cannot be lost.
pub async fn websocket_listen(
    handle: &WebsocketHandle,
    sink: StreamSink<WebsocketEvent>,
) -> Result<(), WebsocketError> {
    let session = handle.session.lock().unwrap().take().ok_or_else(|| {
        error(
            WebsocketErrorKind::Configuration,
            "WebSocket already has a listener",
        )
    })?;
    let cancel = handle.cancel.clone();
    let close_timeout = handle.close_timeout;
    let send_timeout = handle.send_timeout;
    tokio::spawn(async move {
        run_session(session, cancel, close_timeout, send_timeout, |event| {
            sink.add(event).is_ok()
        })
        .await;
    });
    Ok(())
}

async fn run_session(
    mut session: Session,
    cancel: CancellationToken,
    close_timeout: Duration,
    send_timeout: Duration,
    mut emit: impl FnMut(WebsocketEvent) -> bool,
) {
    let mut close_deadline = None;
    let operation = async {
        loop {
            let deadline = close_deadline
                .unwrap_or_else(|| tokio::time::Instant::now() + Duration::from_secs(86400));
            tokio::select! {
                _ = tokio::time::sleep_until(deadline), if close_deadline.is_some() => {
                    return Err(error(WebsocketErrorKind::Timeout, "WebSocket close handshake timed out"));
                }
                command = session.commands.recv() => {
                    let Some(command) = command else { return Ok(()) };
                    if close_deadline.is_some() {
                        let _ = command.reply.send(Err(closed()));
                        continue;
                    }
                    if matches!(command.message, Message::Close { .. }) {
                        close_deadline = Some(tokio::time::Instant::now() + close_timeout);
                    }
                    let timeout = if close_deadline.is_some() { close_timeout.min(send_timeout) } else { send_timeout };
                    let result = tokio::time::timeout(timeout, session.socket.send(command.message)).await
                        .map_err(|_| error(WebsocketErrorKind::Timeout, "WebSocket send timed out"))
                        .and_then(|result| result.map_err(map_error));
                    let _ = command.reply.send(result.clone());
                    result?;
                }
                message = session.socket.next() => {
                    match message {
                        Some(Ok(Message::Text(text))) => {
                            if !emit(WebsocketEvent::Message(WebsocketMessage::Text(text))) { return Ok(()) }
                        }
                        Some(Ok(Message::Binary(bytes))) => {
                            if !emit(WebsocketEvent::Message(WebsocketMessage::Binary(bytes.to_vec()))) { return Ok(()) }
                        }
                        Some(Ok(Message::Ping(_))) => {
                            // Tungstenite queues the pong; flush it even if the app never sends data.
                            tokio::time::timeout(send_timeout, session.socket.flush()).await
                                .map_err(|_| error(WebsocketErrorKind::Timeout, "WebSocket pong timed out"))?.map_err(map_error)?;
                        }
                        Some(Ok(Message::Pong(_))) => {}
                        Some(Ok(Message::Close { code, reason })) => {
                            // Flush the automatic close reply before dropping the transport.
                            tokio::time::timeout(close_timeout, session.socket.flush()).await
                                .map_err(|_| error(WebsocketErrorKind::Timeout, "WebSocket close reply timed out"))?.map_err(map_error)?;
                            emit(WebsocketEvent::Closed { code: code.into(), reason });
                            return Ok(());
                        }
                        Some(Err(e)) => return Err(map_error(e)),
                        None => return Err(error(WebsocketErrorKind::Connection, "WebSocket ended without a close frame")),
                    }
                }
            }
        }
    };
    // Cancellation interrupts every IO operation, including automatic control replies.
    let result: Result<(), WebsocketError> = tokio::select! {
        _ = cancel.cancelled() => Ok(()),
        result = operation => result,
    };
    drop(session);
    if let Err(e) = result {
        emit(WebsocketEvent::Error(e));
    }
    // Drop receiver/socket before the sink, resolving queued senders and ending Dart's stream.
}

async fn command(handle: &WebsocketHandle, message: Message) -> Result<(), WebsocketError> {
    let (reply, receive) = oneshot::channel();
    tokio::select! {
        _ = handle.cancel.cancelled() => Err(closed()),
        result = async {
            handle.commands.send(Command { message, reply }).await.map_err(|_| closed())?;
            receive.await.map_err(|_| closed())?
        } => result,
    }
}

pub async fn websocket_send(
    handle: &WebsocketHandle,
    message: WebsocketMessage,
) -> Result<(), WebsocketError> {
    command(
        handle,
        match message {
            WebsocketMessage::Text(text) => Message::Text(text),
            WebsocketMessage::Binary(bytes) => Message::Binary(bytes.into()),
        },
    )
    .await
}

pub async fn websocket_close(
    handle: &WebsocketHandle,
    code: u16,
    reason: String,
) -> Result<(), WebsocketError> {
    if !valid_close_code(code) || reason.len() > 123 {
        return Err(error(
            WebsocketErrorKind::Configuration,
            "Invalid close code or reason exceeds 123 UTF-8 bytes",
        ));
    }
    command(
        handle,
        Message::Close {
            code: code.into(),
            reason,
        },
    )
    .await
}

fn valid_close_code(code: u16) -> bool {
    matches!(code, 1000..=1003 | 1007..=1013 | 3000..=4999)
}

#[frb(sync)]
pub fn websocket_abort(handle: &WebsocketHandle) {
    handle.cancel.cancel();
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::net::{TcpListener, TcpStream};
    use tungstenite::{
        protocol::frame::{
            coding::{Data, OpCode},
            Frame,
        },
        Message as FrameMessage,
    };

    async fn server(
        handler: impl FnOnce(tungstenite::WebSocket<TcpStream>) + Send + 'static,
    ) -> (WebsocketHandle, tokio::task::JoinHandle<()>) {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let url = format!("ws://{}", listener.local_addr().unwrap());
        let task = tokio::task::spawn_blocking(move || {
            let (stream, _) = listener.accept().unwrap();
            stream
                .set_read_timeout(Some(Duration::from_secs(3)))
                .unwrap();
            handler(tungstenite::accept(stream).unwrap());
        });
        let settings = ClientSettings {
            proxy_settings: Some(crate::api::client::ProxySettings::NoProxy),
            ..ClientSettings::default()
        };
        let handle = websocket_connect(settings, url, vec![], vec![], 1024, 100, 1000)
            .await
            .unwrap();
        (handle, task)
    }

    fn listen(
        handle: &WebsocketHandle,
    ) -> (
        mpsc::UnboundedReceiver<WebsocketEvent>,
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
            matches!(events.recv().await, Some(WebsocketEvent::Closed { code: 4002, reason }) if reason == "bye")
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
            matches!(events.recv().await, Some(WebsocketEvent::Message(WebsocketMessage::Text(text))) if text == "hello")
        );
        assert!(matches!(
            events.recv().await,
            Some(WebsocketEvent::Closed { code: 1000, .. })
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
            released.recv_timeout(Duration::from_secs(3)).unwrap();
        }).await;
        let (mut events, task) = listen(&handle);
        websocket_close(&handle, 4001, "done".into()).await.unwrap();
        assert!(matches!(
            events.recv().await,
            Some(WebsocketEvent::Error(WebsocketError {
                kind: WebsocketErrorKind::Timeout,
                ..
            }))
        ));
        assert!(events.recv().await.is_none());
        assert!(matches!(
            websocket_send(&handle, WebsocketMessage::Text("late".into())).await,
            Err(WebsocketError {
                kind: WebsocketErrorKind::Closed,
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
            Some(WebsocketEvent::Error(WebsocketError {
                kind: WebsocketErrorKind::Protocol,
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
            Some(WebsocketEvent::Error(_))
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
        tokio::time::timeout(Duration::from_secs(1), task)
            .await
            .unwrap()
            .unwrap();
        assert!(events.recv().await.is_none());
        server.await.unwrap();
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
