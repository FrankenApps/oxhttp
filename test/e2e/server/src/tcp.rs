//! HTTP/1.1 and HTTP/2 over TCP, plain (h2c by prior knowledge) or TLS (ALPN).

use std::convert::Infallible;
use std::sync::Arc;

use bytes::Bytes;
use futures_util::stream;
use http::{Method, Request, Response};
use http_body_util::{combinators::BoxBody, BodyExt, Full, StreamBody};
use hyper::body::{Frame, Incoming};
use hyper::service::service_fn;
use hyper_util::rt::{TokioExecutor, TokioIo};
use hyper_util::server::conn::auto;
use tokio::io::{copy_bidirectional, AsyncRead, AsyncWrite};
use tokio::net::{TcpListener, TcpStream};
use tokio_rustls::TlsAcceptor;

use crate::routes::{self, Aborted, ConnInfo, ReplyBody, State};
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
            let conn = ConnInfo::new(peer, tls.is_some());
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
    let ConnInfo { peer, close, .. } = conn.clone();
    let service = service_fn(move |request| {
        let state = state.clone();
        let conn = conn.clone();
        async move { Ok::<_, Infallible>(respond(request, conn, state).await) }
    });
    let builder = auto::Builder::new(TokioExecutor::new());
    let result = tokio::select! {
        result = builder.serve_connection_with_upgrades(TokioIo::new(io), service) => result,
        _ = close.notified() => return,
    };
    // Cancelled requests close connections abruptly, which is expected.
    if let (Err(e), true) = (result, verbose) {
        eprintln!("Connection with {peer} ended with an error: {e:?}");
    }
}

/// Reads the request body and answers through [`routes::handle`], or upgrades `/ws`.
async fn respond(
    request: Request<Incoming>,
    conn: ConnInfo,
    state: Arc<State>,
) -> Response<BoxBody<Bytes, Aborted>> {
    if request.method() == Method::CONNECT {
        return open_tunnel(request, &state);
    }
    if request.uri().path() == "/ws" {
        return websocket::accept(request, conn).map(infallible);
    }
    let (parts, body) = request.into_parts();
    let body = match body.collect().await {
        Ok(body) => body.to_bytes(),
        Err(e) => {
            return Response::builder()
                .status(400)
                .body(infallible(Full::new(Bytes::from(format!("{e:?}")))))
                .unwrap()
        }
    };
    let reply = routes::handle(&state, &conn, &parts, body).await;

    let body = match reply.body {
        ReplyBody::Full(bytes) => infallible(Full::new(bytes)),
        // Dropping the body (on a reset or closed connection) drops the
        // `ChunkStream`, which records the abort.
        ReplyBody::Chunks(chunks) => BodyExt::boxed(StreamBody::new(stream::unfold(
            chunks,
            |mut chunks| async move {
                let chunk = chunks.next().await?;
                Some((chunk.map(Frame::data), chunks))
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

/// Answers a `CONNECT` request with a tunnel to the TLS port of this server, or to its plain
/// port if the request asks for that one, whatever the host.
fn open_tunnel(
    request: Request<Incoming>,
    state: &Arc<State>,
) -> Response<BoxBody<Bytes, Aborted>> {
    let port = match request.uri().port_u16() {
        Some(port) if port == state.ports.http => port,
        _ => state.ports.https,
    };
    let state = state.clone();
    tokio::spawn(async move {
        let result = async {
            let client = hyper::upgrade::on(request).await?;
            let mut server = TcpStream::connect(("127.0.0.1", port)).await?;
            copy_bidirectional(&mut TokioIo::new(client), &mut server).await?;
            Ok::<_, Box<dyn std::error::Error + Send + Sync>>(())
        };
        if let (Err(e), true) = (result.await, state.verbose) {
            eprintln!("A tunnel ended with an error: {e:?}");
        }
    });
    Response::new(infallible(Full::default()))
}

/// Boxes a `body` that cannot fail.
fn infallible<B>(body: B) -> BoxBody<Bytes, Aborted>
where
    B: hyper::body::Body<Data = Bytes, Error = Infallible> + Send + Sync + 'static,
{
    body.map_err(|e| match e {}).boxed()
}
