//! Downloads written directly to a file.
use futures_util::StreamExt;
use reqwest::header::CONTENT_LENGTH;
use reqwest::Version;
use std::io;
use std::path::Path;
use tokio_util::sync::CancellationToken;

use crate::api::client::{ClientSettings, RequestClient};
use crate::api::error::OxHttpError;
use crate::api::http::{
    body_error, logger_id_of, make_http_request_helper, response_head, run_cancellable,
    status_code_error, HttpExpectBody, HttpResponse, OxHttpRequest,
};
use crate::api::progress::TransferProgress;
use crate::frb_generated::RustAutoOpaque;
use crate::utils::new_file::NewFile;

/// Sends a request, saves the response body as the file `path` and returns the head.
///
/// The file only appears once it is complete; an existing one is replaced if `overwrite` is
/// set and an error otherwise. Every status but 2xx is an `OxHttpStatusCodeError` with a text
/// body, so that an error page is never saved. Reports the received bytes to `progress`.
///
/// Uses `client` if given, otherwise a new client from `settings`. Cancelling
/// `cancel_token` (from `create_cancel_token`), even before the call, cancels it.
pub async fn download_file(
    client: Option<RustAutoOpaque<RequestClient>>,
    settings: Option<ClientSettings>,
    mut request: OxHttpRequest,
    path: String,
    overwrite: bool,
    progress: Option<RustAutoOpaque<TransferProgress>>,
    cancel_token: Option<RustAutoOpaque<CancellationToken>>,
) -> Result<HttpResponse, OxHttpError> {
    let logger_id = logger_id_of(client.as_ref(), settings.as_ref());
    let isolate = request.isolate.take();
    let progress = progress.map(|progress| progress.try_read().unwrap().clone());

    run_cancellable(
        logger_id,
        isolate,
        client.clone(),
        cancel_token,
        download_file_inner(client, settings, request, path, overwrite, progress),
    )
    .await
}

/// Sends a request and saves the response body as the file `path`.
async fn download_file_inner(
    client: Option<RustAutoOpaque<RequestClient>>,
    settings: Option<ClientSettings>,
    request: OxHttpRequest,
    path: String,
    overwrite: bool,
    progress: Option<TransferProgress>,
) -> Result<HttpResponse, OxHttpError> {
    let save_error = |e| save_error(&path, e);

    // Before sending: a request may have side effects, and its response would be lost.
    let mut file = NewFile::create(Path::new(&path), overwrite)
        .await
        .map_err(save_error)?;

    let expect_error_body = HttpExpectBody::Text;
    let response =
        make_http_request_helper(client, settings, request, Some(expect_error_body)).await?;
    if !response.status().is_success() {
        return Err(status_code_error(response, Some(expect_error_body)).await);
    }

    let head = response_head(&response);
    // Not `Response::content_length`, which the read timeout loses.
    let length = response
        .headers()
        .get(CONTENT_LENGTH)
        .and_then(|length| length.to_str().ok()?.parse::<u64>().ok());
    let is_http3 = response.version() == Version::HTTP_3;
    if let Some(progress) = &progress {
        progress.start(length);
    }

    let mut received = 0;
    let mut stream = response.bytes_stream();
    while let Some(chunk) = stream.next().await {
        let chunk = chunk.map_err(body_error)?;
        file.write(&chunk).await.map_err(save_error)?;
        received += chunk.len() as u64;
        if let Some(progress) = &progress {
            progress.add(chunk.len());
        }
    }
    // hyper and h2 check this themselves, h3 does not.
    if let Some(length) = length.filter(|length| is_http3 && *length != received) {
        return Err(OxHttpError::OxHttpConnectionError(format!(
            "The response ended after {received} of {length} bytes"
        )));
    }

    file.finish().await.map_err(save_error)?;
    if let Some(progress) = &progress {
        progress.finish();
    }
    Ok(head)
}

/// Converts a failure to save the file `path`.
fn save_error(path: &str, error: io::Error) -> OxHttpError {
    log::debug!("Failed to save file {path:?}: {error:?}");
    if error.kind() == io::ErrorKind::AlreadyExists {
        OxHttpError::OxHttpFileExistsError(path.to_string())
    } else {
        OxHttpError::OxHttpFileError(format!("Failed to save file {path:?}: {error:?}"))
    }
}
