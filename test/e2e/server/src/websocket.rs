//! WebSocket echo endpoint (`/ws`) on top of HTTP/1.1 upgrades.
//!
//! After the handshake the server sends one text message with the handshake
//! request as JSON, then echoes every text and binary message. The text
//! message `close:<code>:<reason>` makes the server close the connection, and `hang` makes
//! it neither read nor send anything for a minute.

use bytes::Bytes;
use futures_util::{SinkExt, StreamExt};
use http::header::{
    CONNECTION, SEC_WEBSOCKET_ACCEPT, SEC_WEBSOCKET_KEY, SEC_WEBSOCKET_PROTOCOL, UPGRADE,
};
use http::{Request, Response, StatusCode, Version};
use http_body_util::{combinators::BoxBody, BodyExt, Empty};
use hyper::body::Incoming;
use hyper_util::rt::TokioIo;
use serde_json::json;
use std::convert::Infallible;
use std::time::Duration;
use tokio::io::{AsyncRead, AsyncWrite};
use tokio_tungstenite::tungstenite::handshake::derive_accept_key;
use tokio_tungstenite::tungstenite::protocol::frame::CloseFrame;
use tokio_tungstenite::tungstenite::protocol::Role;
use tokio_tungstenite::tungstenite::Message;
use tokio_tungstenite::WebSocketStream;

use crate::routes::{header_list, ConnInfo};

/// Validates the upgrade request, answers it with `101 Switching Protocols`
/// and serves the WebSocket once hyper hands over the connection.
///
/// The first subprotocol the client offers is accepted.
pub fn accept(
    mut request: Request<Incoming>,
    conn: ConnInfo,
) -> Response<BoxBody<Bytes, Infallible>> {
    let headers = request.headers();
    let is_websocket = headers
        .get(UPGRADE)
        .is_some_and(|v| v.as_bytes().eq_ignore_ascii_case(b"websocket"));
    let key = headers.get(SEC_WEBSOCKET_KEY).cloned();
    let (Some(key), true, Version::HTTP_11) = (key, is_websocket, request.version()) else {
        return Response::builder()
            .status(StatusCode::BAD_REQUEST)
            .body(Empty::new().boxed())
            .unwrap();
    };
    let protocol = headers
        .get_all(SEC_WEBSOCKET_PROTOCOL)
        .iter()
        .filter_map(|v| v.to_str().ok())
        .flat_map(|v| v.split(','))
        .map(str::trim)
        .find(|p| !p.is_empty())
        .map(str::to_owned);
    let hello = json!({
        "path": request.uri().path(),
        "rawQuery": request.uri().query(),
        "headers": header_list(headers),
        "protocol": protocol,
        "tls": conn.tls,
    })
    .to_string();

    let upgrade = hyper::upgrade::on(&mut request);
    tokio::spawn(async move {
        match upgrade.await {
            Ok(upgraded) => serve(TokioIo::new(upgraded), hello).await,
            Err(e) => eprintln!("WebSocket upgrade from {} failed: {e:?}", conn.peer),
        }
    });

    let mut response = Response::builder()
        .status(StatusCode::SWITCHING_PROTOCOLS)
        .header(CONNECTION, "upgrade")
        .header(UPGRADE, "websocket")
        .header(SEC_WEBSOCKET_ACCEPT, derive_accept_key(key.as_bytes()));
    if let Some(protocol) = protocol {
        response = response.header(SEC_WEBSOCKET_PROTOCOL, protocol);
    }
    response.body(Empty::new().boxed()).unwrap()
}

/// Sends `hello`, then echoes messages until the connection closes.
async fn serve<S: AsyncRead + AsyncWrite + Unpin>(io: S, hello: String) {
    let mut socket = WebSocketStream::from_raw_socket(io, Role::Server, None).await;
    if socket.send(Message::text(hello)).await.is_err() {
        return;
    }
    // Keep polling after a close: tungstenite answers the peer's close frame
    // and ends the stream once the closing handshake is complete.
    while let Some(Ok(message)) = socket.next().await {
        let result = match message {
            Message::Text(text) if text.as_str() == "hang" => {
                tokio::time::sleep(Duration::from_secs(60)).await;
                break;
            }
            Message::Text(text) => match text.as_str().strip_prefix("close:") {
                Some(command) => {
                    let (code, reason) = command.split_once(':').unwrap_or((command, ""));
                    socket
                        .close(Some(CloseFrame {
                            code: code.parse::<u16>().unwrap_or(1000).into(),
                            reason: reason.to_owned().into(),
                        }))
                        .await
                }
                None => socket.send(Message::Text(text)).await,
            },
            Message::Binary(bytes) => socket.send(Message::Binary(bytes)).await,
            _ => Ok(()),
        };
        if result.is_err() {
            break;
        }
    }
}
