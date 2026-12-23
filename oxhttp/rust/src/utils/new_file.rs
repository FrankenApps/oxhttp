//! Files that only appear under their name once they are complete.
use std::fs;
use std::io;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use tokio::fs::File;
use tokio::io::{AsyncWriteExt, BufWriter};

/// The size of the write buffer. Every write is a round trip to the blocking thread pool.
const BUFFER: usize = 256 * 1024;

/// A file being written under a temporary name, which is deleted unless `finish` succeeds.
pub(crate) struct NewFile {
    /// The open temporary file.
    file: BufWriter<File>,
    /// The path of the temporary file.
    temporary: TemporaryPath,
    /// The final path.
    path: PathBuf,
    /// Whether to replace an existing file.
    overwrite: bool,
}

/// The path of a file that is deleted when dropped.
struct TemporaryPath(PathBuf);

impl Drop for TemporaryPath {
    /// Deletes the file, which has another name if it is complete.
    fn drop(&mut self) {
        let _ = fs::remove_file(&self.0);
    }
}

impl NewFile {
    /// Creates a temporary file next to `path`, in the same file system.
    ///
    /// Fails if `path` is a directory, or with `AlreadyExists` if it exists and `overwrite`
    /// is not set.
    pub(crate) async fn create(path: &Path, overwrite: bool) -> io::Result<Self> {
        if !overwrite && tokio::fs::symlink_metadata(path).await.is_ok() {
            return Err(io::ErrorKind::AlreadyExists.into());
        }
        if tokio::fs::metadata(path).await.is_ok_and(|m| m.is_dir()) {
            return Err(io::ErrorKind::IsADirectory.into());
        }
        let Some(directory) = path.parent().filter(|_| path.file_name().is_some()) else {
            return Err(io::ErrorKind::InvalidInput.into());
        };

        let (temporary, file) = create_temporary(directory).await?;
        Ok(Self {
            file: BufWriter::with_capacity(BUFFER, file),
            temporary,
            path: path.to_path_buf(),
            overwrite,
        })
    }

    /// Appends `bytes`.
    pub(crate) async fn write(&mut self, bytes: &[u8]) -> io::Result<()> {
        self.file.write_all(bytes).await
    }

    /// Writes all remaining bytes and gives the file its final name.
    pub(crate) async fn finish(self) -> io::Result<()> {
        let Self {
            mut file,
            temporary,
            path,
            overwrite,
        } = self;
        file.flush().await?;
        let file = file.into_inner().into_std().await;
        // At once: cancelling the request in between could leave an empty file behind.
        tokio::task::spawn_blocking(move || {
            drop(file);
            publish(&temporary.0, &path, overwrite)
        })
        .await?
    }
}

/// Creates an empty file with an unused name in `directory`.
async fn create_temporary(directory: &Path) -> io::Result<(TemporaryPath, File)> {
    static COUNTER: AtomicU64 = AtomicU64::new(0);
    loop {
        let number = COUNTER.fetch_add(1, Ordering::Relaxed);
        let path = directory.join(format!(".oxhttp-{}-{number}.part", std::process::id()));
        match File::create_new(&path).await {
            Ok(file) => return Ok((TemporaryPath(path), file)),
            // Left behind by a killed process with the same id.
            Err(e) if e.kind() == io::ErrorKind::AlreadyExists => continue,
            Err(e) => return Err(e),
        }
    }
}

/// Renames `temporary` to `path`; fails with `AlreadyExists` if it exists and `overwrite` is
/// not set.
fn publish(temporary: &Path, path: &Path, overwrite: bool) -> io::Result<()> {
    if overwrite {
        return fs::rename(temporary, path);
    }
    // Renaming always replaces. Creating the file first fails if another one has appeared.
    fs::File::create_new(path)?;
    fs::rename(temporary, path).inspect_err(|_| {
        let _ = fs::remove_file(path);
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A directory that is deleted with its files when dropped.
    struct TempDirectory(PathBuf);

    impl TempDirectory {
        /// Creates the directory `name`, which must be unique among the tests.
        fn new(name: &str) -> Self {
            let name = format!("oxhttp_{}_{name}", std::process::id());
            let path = std::env::temp_dir().join(name);
            fs::create_dir(&path).unwrap();
            Self(path)
        }

        /// Returns the names of the files, sorted.
        fn names(&self) -> Vec<String> {
            let mut names: Vec<_> = fs::read_dir(&self.0)
                .unwrap()
                .map(|entry| entry.unwrap().file_name().into_string().unwrap())
                .collect();
            names.sort();
            names
        }
    }

    impl Drop for TempDirectory {
        /// Deletes the directory.
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }

    #[tokio::test]
    async fn replaces_a_file_only_when_complete() {
        let directory = TempDirectory::new("replace");
        let path = directory.0.join("file");
        fs::write(&path, "old").unwrap();

        let mut file = NewFile::create(&path, true).await.unwrap();
        let content = vec![7; 2 * BUFFER + 1];
        file.write(&content).await.unwrap();
        assert_eq!(fs::read(&path).unwrap(), b"old");
        file.finish().await.unwrap();
        assert!(fs::read(&path).unwrap() == content);
        assert_eq!(directory.names(), ["file"]);
    }

    #[tokio::test]
    async fn deletes_an_incomplete_file() {
        let directory = TempDirectory::new("incomplete");
        let path = directory.0.join("file");
        let mut file = NewFile::create(&path, true).await.unwrap();
        file.write(b"half").await.unwrap();
        assert_eq!(directory.names().len(), 1);
        drop(file);
        assert!(directory.names().is_empty());
    }

    #[tokio::test]
    async fn keeps_a_file_that_exists_or_appears_meanwhile() {
        let directory = TempDirectory::new("exists");
        let path = directory.0.join("file");

        let mut file = NewFile::create(&path, false).await.unwrap();
        file.write(b"new").await.unwrap();
        fs::write(&path, "other").unwrap();
        let error = file.finish().await.unwrap_err();
        assert_eq!(error.kind(), io::ErrorKind::AlreadyExists);

        let error = NewFile::create(&path, false).await.err().unwrap();
        assert_eq!(error.kind(), io::ErrorKind::AlreadyExists);
        assert_eq!(fs::read(&path).unwrap(), b"other");
        assert_eq!(directory.names(), ["file"]);
    }

    #[tokio::test]
    async fn creates_a_file_that_does_not_exist() {
        let directory = TempDirectory::new("create");
        let file = NewFile::create(&directory.0.join("file"), false).await;
        file.unwrap().finish().await.unwrap();
        assert_eq!(directory.names(), ["file"]);
    }

    #[tokio::test]
    async fn rejects_paths_that_cannot_be_a_file() {
        let directory = TempDirectory::new("invalid");
        for (path, kind) in [
            (directory.0.clone(), io::ErrorKind::IsADirectory),
            (directory.0.join("missing/file"), io::ErrorKind::NotFound),
            (PathBuf::new(), io::ErrorKind::InvalidInput),
        ] {
            let error = NewFile::create(&path, true).await.err().unwrap();
            assert_eq!(error.kind(), kind, "{path:?}");
        }
    }
}
