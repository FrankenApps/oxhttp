//! Request bodies and multipart parts streamed from files.
use futures_util::stream::{self, Stream};
use reqwest::multipart::Part;
use reqwest::Body;
use std::io;
use tokio::fs::File;
use tokio::io::AsyncReadExt;

use crate::api::progress::TransferProgress;

/// The most bytes read at once. Every read is a round trip to the blocking thread pool.
const CHUNK: usize = 128 * 1024;

/// Opens the file at `path` as a part whose content is read while it is sent.
///
/// The length of the part is known unless `path` is not a regular file, e.g. a pipe.
pub async fn file_part(path: &str) -> io::Result<Part> {
    let (file, length) = open(path).await?;
    let body = Body::wrap_stream(chunks(file, length, None));
    Ok(match length {
        Some(length) => Part::stream_with_length(body, length),
        None => Part::stream(body),
    })
}

/// Opens the file at `path` as a body that is read while it is sent and reported to
/// `progress`. Also returns its length, unless `path` is not a regular file.
pub async fn file_body(
    path: &str,
    progress: Option<TransferProgress>,
) -> io::Result<(Body, Option<u64>)> {
    let (file, length) = open(path).await?;
    if let Some(progress) = &progress {
        progress.start(length);
        if length == Some(0) {
            // The body may not be read at all.
            progress.finish();
        }
    }
    Ok((Body::wrap_stream(chunks(file, length, progress)), length))
}

/// Opens the file at `path` and returns its length if it is a regular file.
async fn open(path: &str) -> io::Result<(File, Option<u64>)> {
    let file = File::open(path).await?;
    let metadata = file.metadata().await?;
    if metadata.is_dir() {
        return Err(io::ErrorKind::IsADirectory.into());
    }
    Ok((file, metadata.is_file().then_some(metadata.len())))
}

/// Reads exactly `length` bytes of `file`, or everything if `None`, and reports them to
/// `progress`.
///
/// Bytes appended to the file meanwhile are ignored, because they would exceed the announced
/// length; the stream fails if the file has become shorter.
fn chunks(
    file: File,
    length: Option<u64>,
    progress: Option<TransferProgress>,
) -> impl Stream<Item = io::Result<Vec<u8>>> {
    stream::try_unfold((file, length, progress), |state| async move {
        let (mut file, remaining, progress) = state;
        if remaining == Some(0) {
            return Ok(None);
        }
        let limit = remaining.map_or(CHUNK, |remaining| remaining.min(CHUNK as u64) as usize);
        let mut chunk = Vec::with_capacity(limit);
        let read = (&mut file).take(limit as u64).read_buf(&mut chunk).await?;
        if read == 0 && remaining.is_some() {
            return Err(io::Error::new(
                io::ErrorKind::UnexpectedEof,
                "The file became shorter while it was sent",
            ));
        }

        let remaining = remaining.map(|remaining| remaining - read as u64);
        if let Some(progress) = &progress {
            progress.add(read);
            // The stream is not polled again once the announced length is reached.
            if read == 0 || remaining == Some(0) {
                progress.finish();
            }
        }
        if read == 0 {
            return Ok(None);
        }
        Ok(Some((chunk, (file, remaining, progress))))
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::api::progress::{create_transfer_progress, read_transfer_progress, TransferState};
    use futures_util::{StreamExt, TryStreamExt};
    use std::path::PathBuf;

    /// A file in the temporary directory that is deleted when dropped.
    struct TempFile(PathBuf);

    impl TempFile {
        /// Creates the file `name`, which must be unique among the tests, with `content`.
        fn new(name: &str, content: &[u8]) -> Self {
            let name = format!("oxhttp_{}_{name}", std::process::id());
            let path = std::env::temp_dir().join(name);
            std::fs::write(&path, content).unwrap();
            Self(path)
        }
    }

    impl Drop for TempFile {
        /// Deletes the file.
        fn drop(&mut self) {
            let _ = std::fs::remove_file(&self.0);
        }
    }

    /// Reads all chunks of `file`, announced with `length` bytes.
    async fn read(file: &TempFile, length: Option<u64>) -> io::Result<Vec<u8>> {
        let file = File::open(&file.0).await?;
        chunks(file, length, None).try_concat().await
    }

    /// Returns `length` bytes without a short period.
    fn content(length: usize) -> Vec<u8> {
        (0..length).map(|i| (i % 251) as u8).collect()
    }

    #[tokio::test]
    async fn reads_the_whole_file() {
        for (name, length) in [("empty", 0), ("chunk", CHUNK), ("large", 3 * CHUNK + 7)] {
            let content = content(length);
            let file = TempFile::new(name, &content);
            assert!(read(&file, Some(length as u64)).await.unwrap() == content);
            assert!(read(&file, None).await.unwrap() == content);
        }
    }

    #[tokio::test]
    async fn reports_the_progress() {
        let content = content(CHUNK + 7);
        let file = TempFile::new("progress", &content);
        let state = |count, total, done| TransferState { count, total, done };
        for length in [Some(content.len() as u64), None] {
            let total = length.map_or(-1, |length| length as i64);
            let progress = create_transfer_progress();
            progress.start(length);
            let file = File::open(&file.0).await.unwrap();
            let mut chunks = Box::pin(chunks(file, length, Some(progress.clone())));
            chunks.next().await.unwrap().unwrap();
            assert_eq!(
                read_transfer_progress(&progress),
                state(CHUNK as i64, total, false)
            );
            while let Some(chunk) = chunks.next().await {
                chunk.unwrap();
            }
            let length = content.len() as i64;
            assert_eq!(
                read_transfer_progress(&progress),
                state(length, length, true)
            );
        }
    }

    #[tokio::test]
    async fn ignores_bytes_appended_after_the_length_was_announced() {
        let content = content(CHUNK + 10);
        let file = TempFile::new("grown", &content);
        let length = CHUNK + 3;
        assert!(read(&file, Some(length as u64)).await.unwrap() == content[..length]);
    }

    #[tokio::test]
    async fn fails_if_the_file_became_shorter() {
        let file = TempFile::new("shrunk", &content(10));
        let error = read(&file, Some(11)).await.unwrap_err();
        assert_eq!(error.kind(), io::ErrorKind::UnexpectedEof);
    }
}
