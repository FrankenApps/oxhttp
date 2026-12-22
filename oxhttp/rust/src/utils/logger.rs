//! Routes `log` records (and `tracing` events, through its `log` feature) to Dart loggers.
//!
//! Every Dart `Logger` is registered with a sink and a level. Work done for a client runs
//! inside `scope` with the client's logger id, so its records reach only that logger.
//! Records of tasks outside any scope, such as connection tasks spawned by hyper or quinn,
//! cannot be attributed to a client and go to every registered logger.
use std::cell::Cell;
use std::collections::HashMap;
use std::future::Future;
use std::sync::atomic::{AtomicU32, Ordering};
use std::sync::{LazyLock, RwLock};

use log::{LevelFilter, Log, Metadata, Record};

use crate::api::log::{LogLevel, LogRecord};
use crate::frb_generated::StreamSink;

/// A registered Dart logger.
struct Registration {
    /// The most verbose level forwarded to Dart.
    level: LevelFilter,
    /// Delivers records to the Dart logger.
    sink: StreamSink<LogRecord>,
}

/// The registered loggers by id.
static REGISTRY: LazyLock<RwLock<HashMap<u32, Registration>>> = LazyLock::new(Default::default);

/// The global `log` level is never below this one.
// flutter_rust_bridge falls back to `println!` for its warnings unless `Warn` is enabled;
// this way they reach the registered loggers or are dropped instead.
const MIN_MAX_LEVEL: LevelFilter = LevelFilter::Warn;

/// The id handed out by the next `next_id` call.
static NEXT_ID: AtomicU32 = AtomicU32::new(1);

tokio::task_local! {
    /// The logger of the client the current task works for; `None` if it has none.
    static LOGGER_ID: Option<u32>;
}

thread_local! {
    /// Whether this thread is forwarding a record, to drop records logged while doing so.
    static FORWARDING: Cell<bool> = const { Cell::new(false) };
}

/// The `log` implementation that forwards records to the registered Dart loggers.
struct BridgeLogger;

impl Log for BridgeLogger {
    /// Whether `metadata` passes the global level, ignoring the registered loggers and
    /// the task's scope.
    fn enabled(&self, metadata: &Metadata) -> bool {
        metadata.level() <= log::max_level()
    }

    /// Forwards `record` to the logger of the current scope, or to all outside a scope.
    fn log(&self, record: &Record) {
        if record.level() > log::max_level() || FORWARDING.with(Cell::get) {
            return;
        }
        let target = match LOGGER_ID.try_with(|id| *id) {
            Ok(Some(id)) => Some(id),
            Ok(None) => return,
            Err(_) => None,
        };
        FORWARDING.with(|f| f.set(true));
        let failed = forward(target, record);
        if !failed.is_empty() {
            unregister(&failed);
        }
        FORWARDING.with(|f| f.set(false));
    }

    /// Records are sent immediately, there is nothing to flush.
    fn flush(&self) {}
}

/// Sends `record` to the logger `target`, or to every logger if `None`, and returns the
/// ids whose Dart stream is gone.
fn forward(target: Option<u32>, record: &Record) -> Vec<u32> {
    let registry = REGISTRY.read().unwrap();
    let accepts = |registration: &&Registration| record.level() <= registration.level;
    let recipients: Vec<(u32, &Registration)> = match target {
        Some(id) => registry
            .get(&id)
            .filter(accepts)
            .map(|r| vec![(id, r)])
            .unwrap_or_default(),
        None => registry
            .iter()
            .filter(|(_, r)| accepts(r))
            .map(|(id, r)| (*id, r))
            .collect(),
    };
    if recipients.is_empty() {
        return Vec::new();
    }
    let message = LogRecord {
        level: LogLevel::from_level(record.level()),
        target: record.target().to_string(),
        message: record.args().to_string(),
    };
    recipients
        .into_iter()
        .filter(|(_, r)| r.sink.add(message.clone()).is_err())
        .map(|(id, _)| id)
        .collect()
}

/// Sets the global `log` level to the most verbose registered level, but at least
/// `MIN_MAX_LEVEL`, so that disabled log statements cost no more than a comparison.
fn update_max_level(registry: &HashMap<u32, Registration>) {
    let max = registry
        .values()
        .map(|r| r.level)
        .fold(MIN_MAX_LEVEL, Ord::max);
    log::set_max_level(max);
}

/// Installs the bridge as the global logger; does nothing if another logger is installed.
pub(crate) fn install() {
    static LOGGER: BridgeLogger = BridgeLogger;
    if log::set_logger(&LOGGER).is_ok() {
        log::set_max_level(MIN_MAX_LEVEL);
    }
}

/// Returns a new, unique logger id.
pub(crate) fn next_id() -> u32 {
    NEXT_ID.fetch_add(1, Ordering::Relaxed)
}

/// Registers `sink` as logger `id`, replacing an earlier registration with this id.
pub(crate) fn register(id: u32, level: LevelFilter, sink: StreamSink<LogRecord>) {
    let mut registry = REGISTRY.write().unwrap();
    let replaced = registry.insert(id, Registration { level, sink });
    update_max_level(&registry);
    // Dropping a sink can log, which needs the registry.
    drop(registry);
    drop(replaced);
}

/// Removes the loggers `ids`.
fn unregister(ids: &[u32]) {
    let mut registry = REGISTRY.write().unwrap();
    let removed: Vec<_> = ids.iter().filter_map(|id| registry.remove(id)).collect();
    update_max_level(&registry);
    // Dropping a sink can log, which needs the registry.
    drop(registry);
    drop(removed);
}

/// Changes the level of logger `id`; does nothing if it is not registered.
pub(crate) fn set_level(id: u32, level: LevelFilter) {
    let mut registry = REGISTRY.write().unwrap();
    if let Some(registration) = registry.get_mut(&id) {
        registration.level = level;
        update_max_level(&registry);
    }
}

/// Runs `future` with its records going to logger `id`, or nowhere if `None`.
pub(crate) fn scope<F: Future>(id: Option<u32>, future: F) -> impl Future<Output = F::Output> {
    LOGGER_ID.scope(id, future)
}

/// Runs `f` with its records going to logger `id`, or nowhere if `None`.
pub(crate) fn sync_scope<R>(id: Option<u32>, f: impl FnOnce() -> R) -> R {
    LOGGER_ID.sync_scope(id, f)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ids_are_unique() {
        assert_ne!(next_id(), next_id());
    }

    #[tokio::test]
    async fn scope_sets_logger_id() {
        assert!(LOGGER_ID.try_with(|id| *id).is_err());
        scope(Some(7), async {
            assert_eq!(LOGGER_ID.try_with(|id| *id).ok(), Some(Some(7)));
        })
        .await;
        sync_scope(None, || {
            assert_eq!(LOGGER_ID.try_with(|id| *id).ok(), Some(None));
        });
    }
}
