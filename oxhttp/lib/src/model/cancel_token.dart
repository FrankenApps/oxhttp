import 'dart:async';

import 'package:meta/meta.dart';
import 'package:oxhttp/src/rust/api/http.dart' as rust;
import 'package:oxhttp/src/rust/lib.dart' as rust_lib;

/// The cancellation progress of a [CancelToken].
enum CancelState {
  /// No cancellation is happening.
  /// This is the default state.
  idle,

  /// The token is waiting for the first reference
  /// of the cancellation token on the Rust side.
  waitingForRef,

  /// One or more requests are being cancelled.
  cancelling,

  /// The cancellation process has finished.
  done,
}

/// A token that can be used to cancel an HTTP request.
/// This token should be passed to the request method.
///
/// If the same token is passed to multiple requests,
/// all of them will be cancelled when [cancel] is called.
///
/// If a **cancelled** token is passed to a request method,
/// the request is cancelled immediately.
class CancelToken {
  /// Receives the Rust tokens of the requests using this token.
  final _refController = StreamController<rust_lib.CancellationToken>();

  /// Completes with the first Rust token, awaited when cancelling before any request started.
  final _firstRef = Completer<rust_lib.CancellationToken>();

  /// The Rust tokens received before cancelling.
  final _refs = <rust_lib.CancellationToken>[];

  /// The current state, see [state].
  CancelState _state = CancelState.idle;

  /// The current state of the token.
  CancelState get state => _state;

  /// Whether the request has been successfully cancelled.
  bool get isCancelled => _state == CancelState.done;

  /// Creates a token; cancels Rust tokens arriving after [cancel] immediately.
  CancelToken() {
    _refController.stream.listen((ref) {
      switch (_state) {
        case CancelState.idle:
          _refs.add(ref);
          break;
        case CancelState.waitingForRef:
          // Set the state first: `complete` runs listeners in a microtask, so a
          // second ref could otherwise complete [_firstRef] twice.
          _state = CancelState.cancelling;
          _firstRef.complete(ref);
          break;
        case CancelState.cancelling:
        case CancelState.done:
          rust.cancelRequest(token: ref);
          break;
      }
    });
  }

  /// Registers the Rust token of a request using this token, cancelling it if the
  /// token is already cancelled.
  @internal
  void addRef(rust_lib.CancellationToken ref) {
    if (_refController.isClosed) {
      rust.cancelRequest(token: ref);
      return;
    }
    _refController.add(ref);
  }

  /// Cancels the HTTP request.
  /// If the [CancelToken] is not passed to the request method,
  /// this method never finishes.
  Future<void> cancel() async {
    if (_state != CancelState.idle) {
      return;
    }

    if (_refs.isNotEmpty) {
      _state = CancelState.cancelling;
      for (final ref in _refs) {
        await rust.cancelRequest(token: ref);
      }
    } else {
      // No request has passed its Rust token yet.
      _state = CancelState.waitingForRef;
      final ref = await _firstRef.future;
      await rust.cancelRequest(token: ref);
    }

    _state = CancelState.done;
    _refController.close();
    _refs.clear();
  }
}
