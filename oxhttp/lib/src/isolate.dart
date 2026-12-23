import 'package:meta/meta.dart';
import 'package:oxhttp/src/rust/api/isolate.dart' as rust;

/// The Rust handle of this isolate, created by `OxHttp.init`; null with a mocked Rust API.
///
/// It is passed to every request and only released when the isolate exits, e.g. on a
/// Flutter hot restart, which cancels the requests nobody waits for anymore.
@internal
rust.IsolateHandle? isolateHandle;
