//! Test server for the oxhttp end-to-end tests.
//!
//! Serves the same routes (see `routes::handle`) over plain HTTP/1.1 and h2c,
//! HTTP/1.1 and HTTP/2 over TLS, and HTTP/3, plus WebSockets on `/ws`. The TLS
//! certificate is signed by a CA generated on every start. Once listening, it
//! prints one JSON line to stdout: `{"httpPort", "httpsPort", "h3Port", "ca", "unrelatedCa",
//! "publicKeySha256"}`.

mod quic;
mod routes;
mod tcp;
mod tls;
mod websocket;

use std::io::Write;
use std::net::{IpAddr, Ipv4Addr, SocketAddr};
use std::process::ExitCode;
use std::sync::Arc;

use serde_json::json;
use tokio::io::AsyncReadExt;
use tokio::net::TcpListener;

use crate::routes::{Ports, State};

const USAGE: &str = "\
Usage: oxhttp_e2e_server [options]

Options:
  --bind <ip>              Address to listen on (default: 127.0.0.1).
  --http-port <port>       Plain HTTP/1.1 and h2c port (default: 0, any free port).
  --https-port <port>      HTTP/1.1 and HTTP/2 over TLS port (default: 0).
  --h3-port <port>         HTTP/3 (UDP) port (default: the HTTPS port if free).
  --san <name or ip>       Extra subject alternative name of the certificate;
                           repeatable. Always included: localhost, 127.0.0.1,
                           ::1, example.test and *.example.test.
  --exit-on-stdin-close    Exit when stdin is closed, i.e. when the parent exits.
  --verbose                Log requests and connection errors to stderr.
";

/// The command line options, see [`USAGE`].
struct Options {
    /// The address all listeners bind to.
    bind: IpAddr,
    /// The plain HTTP port; 0 picks a free one.
    http_port: u16,
    /// The TLS port; 0 picks a free one.
    https_port: u16,
    /// The HTTP/3 port; `None` tries the HTTPS port, then a free one.
    h3_port: Option<u16>,
    /// The subject alternative names of the server certificate.
    sans: Vec<String>,
    /// Exit once stdin reaches EOF, so a crashed parent leaves no server behind.
    exit_on_stdin_close: bool,
    /// Log requests and connection errors to stderr.
    verbose: bool,
}

impl Options {
    /// Parses the arguments after the program name; `Err` holds the message to print.
    fn parse(mut args: impl Iterator<Item = String>) -> Result<Self, String> {
        let mut options = Options {
            bind: IpAddr::V4(Ipv4Addr::LOCALHOST),
            http_port: 0,
            https_port: 0,
            h3_port: None,
            sans: [
                "localhost",
                "127.0.0.1",
                "::1",
                "example.test",
                "*.example.test",
            ]
            .map(String::from)
            .to_vec(),
            exit_on_stdin_close: false,
            verbose: false,
        };
        while let Some(arg) = args.next() {
            let mut value = || args.next().ok_or(format!("{arg} needs a value"));
            let port = |v: String| v.parse::<u16>().map_err(|e| format!("{arg}: {e}"));
            match arg.as_str() {
                "--bind" => options.bind = value()?.parse().map_err(|e| format!("{arg}: {e}"))?,
                "--http-port" => options.http_port = port(value()?)?,
                "--https-port" => options.https_port = port(value()?)?,
                "--h3-port" => options.h3_port = Some(port(value()?)?),
                "--san" => options.sans.push(value()?),
                "--exit-on-stdin-close" => options.exit_on_stdin_close = true,
                "--verbose" => options.verbose = true,
                "--help" | "-h" => return Err(USAGE.to_owned()),
                _ => return Err(format!("Unknown argument: {arg}\n\n{USAGE}")),
            }
        }
        if !options.bind.is_unspecified() {
            options.sans.push(options.bind.to_string());
        }
        Ok(options)
    }
}

/// Parses the options and runs the server; exits with failure on errors.
#[tokio::main]
async fn main() -> ExitCode {
    let options = match Options::parse(std::env::args().skip(1)) {
        Ok(options) => options,
        Err(message) => {
            eprintln!("{message}");
            return ExitCode::FAILURE;
        }
    };
    match run(options).await {
        Ok(()) => ExitCode::SUCCESS,
        Err(e) => {
            eprintln!("Server failed: {e}");
            ExitCode::FAILURE
        }
    }
}

/// Binds all listeners, reports the ports and serves until stopped.
async fn run(options: Options) -> Result<(), Box<dyn std::error::Error>> {
    let certificates = tls::generate(&options.sans)?;
    let tls_config = tls::server_config(&certificates, &[b"h2", b"http/1.1"])?;
    let quic_config = tls::server_config(&certificates, &[b"h3"])?;

    let http = TcpListener::bind((options.bind, options.http_port)).await?;
    let https = TcpListener::bind((options.bind, options.https_port)).await?;
    let quic_server_config = quinn::ServerConfig::with_crypto(Arc::new(
        quinn::crypto::rustls::QuicServerConfig::try_from(quic_config)?,
    ));
    let https_port = https.local_addr()?.port();
    let endpoint = match quinn::Endpoint::server(
        quic_server_config.clone(),
        SocketAddr::new(options.bind, options.h3_port.unwrap_or(https_port)),
    ) {
        Ok(endpoint) => endpoint,
        // Sharing the HTTPS port is only a nicety, any free port works.
        Err(_) if options.h3_port.is_none() => {
            quinn::Endpoint::server(quic_server_config, SocketAddr::new(options.bind, 0))?
        }
        Err(e) => return Err(e.into()),
    };

    let ports = Ports {
        http: http.local_addr()?.port(),
        https: https_port,
        h3: endpoint.local_addr()?.port(),
    };
    let state = Arc::new(State::new(
        certificates.ca_pem.clone(),
        certificates.unrelated_ca_pem.clone(),
        certificates.public_key_sha256.clone(),
        ports,
        options.verbose,
    ));

    tokio::spawn(tcp::serve(http, None, state.clone()));
    tokio::spawn(tcp::serve(
        https,
        Some(tokio_rustls::TlsAcceptor::from(Arc::new(tls_config))),
        state.clone(),
    ));
    tokio::spawn(quic::serve(endpoint, state.clone()));

    let mut stdout = std::io::stdout();
    writeln!(
        stdout,
        "{}",
        json!({
            "httpPort": ports.http,
            "httpsPort": ports.https,
            "h3Port": ports.h3,
            "ca": certificates.ca_pem,
            "unrelatedCa": certificates.unrelated_ca_pem,
            "publicKeySha256": certificates.public_key_sha256,
        })
    )?;
    stdout.flush()?;
    eprintln!(
        "Listening on {}: http {}, https {}, h3 {}",
        options.bind, ports.http, ports.https, ports.h3
    );

    if options.exit_on_stdin_close {
        let mut stdin = tokio::io::stdin();
        let mut buffer = [0u8; 64];
        while stdin.read(&mut buffer).await? > 0 {}
    } else {
        tokio::signal::ctrl_c().await?;
    }
    Ok(())
}
