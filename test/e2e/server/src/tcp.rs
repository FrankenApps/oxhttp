//! HTTP/1.1 and HTTP/2 over TCP, plain (h2c by prior knowledge) or TLS (ALPN).

use std::convert::Infallible;
use std::sync::Arc;

use bytes::Bytes;
use futures_util::stream;
use http::{Request, Response};
use http_body_util::{combinators::BoxBody, BodyExt, Full, StreamBody};
use hyper::body::{Frame, Incoming};
use hyper::service::service_fn;
use hyper_util::rt::{TokioExecutor, TokioIo};
use hyper_util::server::conn::auto;
use tokio::io::{AsyncRead, AsyncWrite};
use tokio::net::TcpListener;
use tokio_rustls::TlsAcceptor;

use crate::routes::{self, ConnInfo, ReplyBody, State};
use crate::websocket;

/// Accepts connections forever, over TLS if `tls` is given.
pub async fn serve(listener: TcpListener, tls: Option<TlsAcceptor>, state: Arc<State>) {
    loop {
        let (stream, peer) = match listener.accept().await {
            Ok(accepted) => accepted,
            Err(e) => {
                eprintln!("Accepting a TCP connection failed: {e:?}");
                continue;
            }
        };
        let tls = tls.clone();
        let state = state.clone();
        tokio::spawn(async move {
            let conn = ConnInfo {
                peer,
                tls: tls.is_some(),
            };
            match tls {
                None => serve_connection(stream, conn, state).await,
                // A failed handshake is expected: some tests reject the certificate.
                Some(acceptor) => match acceptor.accept(stream).await {
                    Ok(stream) => serve_connection(stream, conn, state).await,
                    Err(e) if state.verbose => eprintln!("TLS handshake with {peer} failed: {e:?}"),
                    Err(_) => {}
                },
            }
        });
    }
}

/// Serves HTTP/1.1 (with upgrades) or HTTP/2, whichever the client speaks.
async fn serve_connection<S>(io: S, conn: ConnInfo, state: Arc<State>)
where
    S: AsyncRead + AsyncWrite + Unpin + Send + 'static,
{
    let verbose = state.verbose;
    let service = service_fn(move |request| {
        let state = state.clone();
        async move { Ok::<_, Infallible>(respond(request, conn, state).await) }
    });
    let result = auto::Builder::new(TokioExecutor::new())
        .serve_connection_with_upgrades(TokioIo::new(io), service)
        .await;
    // Cancelled requests close connections abruptly, which is expected.
    if let (Err(e), true) = (result, verbose) {
        eprintln!("Connection with {} ended with an error: {e:?}", conn.peer);
    }
}

/// Reads the request body and answers through [`routes::handle`], or upgrades `/ws`.
async fn respond(
    request: Request<Incoming>,
    conn: ConnInfo,
    state: Arc<State>,
) -> Response<BoxBody<Bytes, Infallible>> {
    if request.uri().path() == "/ws" {
        return websocket::accept(request, conn);
    }
    let (parts, body) = request.into_parts();
    let body = match body.collect().await {
        Ok(body) => body.to_bytes(),
        Err(e) => {
            return Response::builder()
                .status(400)
                .body(Full::new(Bytes::from(format!("{e:?}"))).boxed())
                .unwrap()
        }
    };
    let reply = routes::handle(&state, &conn, &parts, body).await;

    let body = match reply.body {
        ReplyBody::Full(bytes) => Full::new(bytes).boxed(),
        // Dropping the body (on a reset or closed connection) drops the
        // `ChunkStream`, which records the abort.
        ReplyBody::Chunks(chunks) => BodyExt::boxed(StreamBody::new(stream::unfold(
            chunks,
            |mut chunks| async move {
                let chunk = chunks.next().await?;
                Some((Ok::<_, Infallible>(Frame::data(chunk)), chunks))
            },
        ))),
    };
    let mut response = Response::new(body);
    *response.status_mut() = reply.status;
    for (name, value) in reply.headers {
        response.headers_mut().append(name, value);
    }
    response
}
