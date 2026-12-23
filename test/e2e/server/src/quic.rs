//! HTTP/3 over QUIC.

use std::sync::Arc;

use bytes::{Buf, Bytes, BytesMut};
use h3::server::RequestStream;
use http::{Request, Response};
use tokio::sync::Notify;

use crate::routes::{self, ConnInfo, ReplyBody, State};

/// Accepts QUIC connections forever and serves HTTP/3 requests on them.
pub async fn serve(endpoint: quinn::Endpoint, state: Arc<State>) {
    while let Some(incoming) = endpoint.accept().await {
        let state = state.clone();
        tokio::spawn(async move {
            let connection = match incoming.await {
                Ok(connection) => connection,
                Err(e) => {
                    if state.verbose {
                        eprintln!("QUIC handshake failed: {e:?}");
                    }
                    return;
                }
            };
            let conn = ConnInfo {
                peer: connection.remote_address(),
                tls: true,
                close: Arc::new(Notify::new()),
            };
            let close = conn.close.clone();
            let closed_connection = connection.clone();
            tokio::spawn(async move {
                tokio::select! {
                    _ = close.notified() => closed_connection.close(0x102u32.into(), b""),
                    _ = closed_connection.closed() => {}
                }
            });
            let mut h3 = match h3::server::Connection::<_, Bytes>::new(h3_quinn::Connection::new(
                connection,
            ))
            .await
            {
                Ok(h3) => h3,
                Err(e) => {
                    eprintln!("HTTP/3 setup with {} failed: {e:?}", conn.peer);
                    return;
                }
            };
            loop {
                match h3.accept().await {
                    Ok(Some(resolver)) => {
                        let state = state.clone();
                        let conn = conn.clone();
                        tokio::spawn(async move {
                            match resolver.resolve_request().await {
                                Ok((request, stream)) => {
                                    let result = respond(request, stream, &conn, &state).await;
                                    if let (Err(e), true) = (result, state.verbose) {
                                        eprintln!("HTTP/3 stream of {} failed: {e:?}", conn.peer);
                                    }
                                }
                                Err(e) if state.verbose => {
                                    eprintln!("HTTP/3 request of {} failed: {e:?}", conn.peer)
                                }
                                Err(_) => {}
                            }
                        });
                    }
                    Ok(None) => break,
                    Err(e) => {
                        if state.verbose {
                            eprintln!("HTTP/3 connection with {} ended: {e:?}", conn.peer);
                        }
                        break;
                    }
                }
            }
        });
    }
}

/// Reads the request body, answers through [`routes::handle`] and finishes the stream.
///
/// A send fails once the client resets the stream, which drops the
/// `ChunkStream` of a streamed response and records the abort.
async fn respond<S>(
    request: Request<()>,
    mut stream: RequestStream<S, Bytes>,
    conn: &ConnInfo,
    state: &Arc<State>,
) -> Result<(), h3::error::StreamError>
where
    S: h3::quic::BidiStream<Bytes>,
{
    let mut body = BytesMut::new();
    while let Some(mut chunk) = stream.recv_data().await? {
        body.extend_from_slice(&chunk.copy_to_bytes(chunk.remaining()));
    }
    let (parts, ()) = request.into_parts();
    let reply = routes::handle(state, conn, &parts, body.freeze()).await;

    let mut response = Response::new(());
    *response.status_mut() = reply.status;
    for (name, value) in reply.headers {
        response.headers_mut().append(name, value);
    }
    stream.send_response(response).await?;
    match reply.body {
        ReplyBody::Full(bytes) if bytes.is_empty() => {}
        ReplyBody::Full(bytes) => stream.send_data(bytes).await?,
        ReplyBody::Chunks(mut chunks) => {
            while let Some(chunk) = chunks.next().await {
                match chunk {
                    Ok(chunk) => stream.send_data(chunk).await?,
                    Err(_) => {
                        stream.stop_stream(h3::error::Code::H3_INTERNAL_ERROR);
                        return Ok(());
                    }
                }
            }
        }
    }
    stream.finish().await
}
