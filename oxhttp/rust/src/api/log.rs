//! Logging: forwards the records of oxhttp and its dependencies to Dart loggers.
use flutter_rust_bridge::frb;
use log::{Level, LevelFilter};

use crate::frb_generated::StreamSink;
use crate::utils::logger;

/// The severity of a log record, or the most verbose severity a logger accepts.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum LogLevel {
    /// Accepts nothing; never the level of a record.
    Off,
    /// An operation failed.
    Error,
    /// Something unexpected that does not stop the operation.
    Warn,
    /// A noteworthy event.
    Info,
    /// Details for debugging.
    Debug,
    /// Very verbose details, e.g. of the TLS handshake or HTTP/2 frames.
    Trace,
}

impl LogLevel {
    /// Converts the level of a `log` record.
    pub(crate) fn from_level(level: Level) -> LogLevel {
        match level {
            Level::Error => LogLevel::Error,
            Level::Warn => LogLevel::Warn,
            Level::Info => LogLevel::Info,
            Level::Debug => LogLevel::Debug,
            Level::Trace => LogLevel::Trace,
        }
    }

    /// Converts into the filter of the `log` crate.
    fn to_filter(self) -> LevelFilter {
        match self {
            LogLevel::Off => LevelFilter::Off,
            LogLevel::Error => LevelFilter::Error,
            LogLevel::Warn => LevelFilter::Warn,
            LogLevel::Info => LevelFilter::Info,
            LogLevel::Debug => LevelFilter::Debug,
            LogLevel::Trace => LevelFilter::Trace,
        }
    }
}

/// A log record of oxhttp or one of its dependencies.
#[derive(Clone, Debug)]
pub struct LogRecord {
    /// The severity.
    pub level: LogLevel,
    /// The module that logged the record, e.g. `reqwest::connect`.
    pub target: String,
    /// The formatted message.
    pub message: String,
}

/// Returns a new, process-wide unique logger id for `register_logger`.
#[frb(sync)]
pub fn create_logger_id() -> u32 {
    logger::next_id()
}

/// Forwards the records of the clients created with logger `id` to `sink`, up to `level`.
///
/// Records that cannot be attributed to a client, e.g. of shared connection tasks, go to
/// every registered logger. The registration ends when the Dart stream is cancelled.
#[frb(sync)]
pub fn register_logger(id: u32, level: LogLevel, sink: StreamSink<LogRecord>) {
    logger::register(id, level.to_filter(), sink);
}

/// Changes the most verbose level forwarded to logger `id`.
#[frb(sync)]
pub fn set_logger_level(id: u32, level: LogLevel) {
    logger::set_level(id, level.to_filter());
}
