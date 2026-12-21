import 'package:logging/logging.dart';
import 'package:meta/meta.dart';
import 'package:oxhttp/src/rust/api/log.dart' as rust_log;

/// The Rust registrations of the loggers used in this isolate. Loggers stay
/// registered for the lifetime of the isolate, like loggers created with the
/// [Logger] constructor.
final _registrations = Map<Logger, _Registration>.identity();

/// The Rust side of a registered [Logger].
class _Registration {
  /// The id passed to Rust with the client settings.
  final int id;

  /// The most verbose level Rust currently forwards.
  rust_log.LogLevel level;

  _Registration(this.id, this.level);
}

/// Returns the Rust logger id of [logger], registering it on first use.
///
/// Updates the level forwarded by Rust if the effective level of [logger]
/// changed, so the cost of a disabled Rust log statement stays negligible.
@internal
int loggerId(Logger logger) {
  final level = _rustLevelOf(logger);
  final registration = _registrations[logger];
  if (registration != null) {
    if (registration.level != level) {
      registration.level = level;
      rust_log.setLoggerLevel(id: registration.id, level: level);
    }
    return registration.id;
  }

  final id = rust_log.createLoggerId();
  _registrations[logger] = _Registration(id, level);
  rust_log
      .registerLogger(id: id, level: level)
      .listen(
        (record) => logger.log(
          _dartLevels[record.level]!,
          '[${record.target}] ${record.message}',
        ),
      );
  // Parent level changes of hierarchical loggers are picked up on the next use.
  void sync(Level? _) => loggerId(logger);
  logger.onLevelChanged.listen(sync);
  if (logger != Logger.root) {
    Logger.root.onLevelChanged.listen(sync);
  }
  return id;
}

/// The Dart level of each Rust level, from the least to the most verbose.
const _dartLevels = {
  rust_log.LogLevel.error: Level.SEVERE,
  rust_log.LogLevel.warn: Level.WARNING,
  rust_log.LogLevel.info: Level.INFO,
  rust_log.LogLevel.debug: Level.FINE,
  rust_log.LogLevel.trace: Level.FINEST,
};

/// Returns the most verbose Rust level whose records [logger] would log.
rust_log.LogLevel _rustLevelOf(Logger logger) {
  var level = rust_log.LogLevel.off;
  for (final MapEntry(key: rustLevel, value: dartLevel)
      in _dartLevels.entries) {
    if (logger.isLoggable(dartLevel)) {
      level = rustLevel;
    }
  }
  return level;
}
