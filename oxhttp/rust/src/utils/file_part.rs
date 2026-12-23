//! Multipart parts streamed from files.
use futures_util::stream::{self, Stream};
use reqwest::multipart::Part;
use reqwest::Body;
use std::io;
use tokio::fs::File;
use tokio::io::AsyncReadExt;

/// The most bytes read at once. Every read is a round trip to the blocking thread pool.
const CHUNK: usize = 128 * 1024;

/// Opens the file at `path` as a part whose content is read while it is sent.
///
/// The length of the part is known unless `path` is not a regular file, e.g. a pipe.
pub async fn file_part(path: &str) -> io::Result<Part> {
    let file = File::open(path).await?;
    let metadata = file.metadata().await?;
    if metadata.is_file() {
        let length = metadata.len();
        let body = Body::wrap_stream(chunks(file, Some(length)));
        Ok(Part::stream_with_length(body, length))
    } else {
        Ok(Part::stream(Body::wrap_stream(chunks(file, None))))
    }
}

/// Reads exactly `length` bytes of `file`, or everything if `None`.
///
/// Bytes appended to the file meanwhile are ignored, because they would exceed the announced
/// length; the stream fails if the file has become shorter.
fn chunks(file: File, length: Option<u64>) -> impl Stream<Item = io::Result<Vec<u8>>> {
    stream::try_unfold((file, length), |(mut file, remaining)| async move {
        if remaining == Some(0) {
            return Ok(None);
        }
        let limit = remaining.map_or(CHUNK, |remaining| remaining.min(CHUNK as u64) as usize);
        let mut chunk = Vec::with_capacity(limit);
        let read = (&mut file).take(limit as u64).read_buf(&mut chunk).await?;
        match remaining {
            Some(_) if read == 0 => Err(io::Error::new(
                io::ErrorKind::UnexpectedEof,
                "The file became shorter while it was sent",
            )),
            None if read == 0 => Ok(None),
            _ => Ok(Some((
                chunk,
                (file, remaining.map(|remaining| remaining - read as u64)),
            ))),
        }
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use futures_util::TryStreamExt;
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
        chunks(file, length).try_concat().await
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
