import 'dart:async';

import 'package:flutter/widgets.dart';

/// The progress of the declared tests, reported by the test functions of
/// `integration_test/e2e_test.dart`.
///
/// Notifies its listeners when a test starts or ends, and once a second for [elapsed].
/// Errors outside of the body of a test, e.g. in a tear-down, are only in the log.
class TestProgress extends ChangeNotifier {
  final _groups = <String>[];
  final _failures = <String>[];
  final _stopwatch = Stopwatch();
  late final Timer _clock;
  var _total = 0;
  var _passed = 0;
  var _group = '';
  String? _test;
  var _isRunning = false;
  var _isFinished = false;

  /// Creates the progress and starts its clock.
  TestProgress() {
    _clock = Timer.periodic(
      const Duration(seconds: 1),
      (_) => notifyListeners(),
    );
  }

  /// The number of declared tests, also of those that a filter excludes.
  int get total => _total;

  /// The number of tests that passed.
  int get passed => _passed;

  /// The names of the tests that failed.
  List<String> get failures => List.unmodifiable(_failures);

  /// The number of tests that ended.
  int get completed => _passed + _failures.length;

  /// The groups of the current or last test, joined by spaces.
  String get group => _group;

  /// The name of the current or last test within [group], or `null` before the first one.
  String? get test => _test;

  /// Whether all tests ended.
  bool get isFinished => _isFinished;

  /// The time since the first test started.
  Duration get elapsed => _stopwatch.elapsed;

  /// Declares a group with [define], so that the tests in [body] belong to it.
  void trackGroup(
    String description,
    void Function() body,
    void Function(String description, void Function() body) define,
  ) => define(description, () {
    _groups.add(description);
    body();
    _groups.removeLast();
  });

  /// Counts a test and returns a [body] that reports its start and its result.
  Future<void> Function() track(String description, dynamic Function() body) {
    _total++;
    final group = _groups.join(' ');
    return () async {
      _start(group, description);
      try {
        await body();
      } catch (_) {
        _end(group, description, isPassed: false);
        rethrow;
      }
      _end(group, description, isPassed: true);
    };
  }

  /// Ends the last test.
  void finish() {
    _endAbandoned();
    _isFinished = true;
    _stopwatch.stop();
    _clock.cancel();
    notifyListeners();
  }

  void _start(String group, String test) {
    _stopwatch.start();
    _endAbandoned();
    _group = group;
    _test = test;
    _isRunning = true;
    notifyListeners();
  }

  /// Ignores tests that end after their timeout, see [_endAbandoned].
  void _end(String group, String test, {required bool isPassed}) {
    if (!_isRunning || group != _group || test != _test) {
      return;
    }
    _isRunning = false;
    if (isPassed) {
      _passed++;
    } else {
      _failures.add('$group $test');
    }
    notifyListeners();
  }

  /// Counts the current test as failed: the next one only starts before it ends if it timed out.
  void _endAbandoned() {
    if (_isRunning) {
      _isRunning = false;
      _failures.add('$_group $_test');
    }
  }
}

/// Shows [progress] on the whole screen.
class TestProgressApp extends StatelessWidget {
  /// The progress to show.
  final TestProgress progress;

  const TestProgressApp({super.key, required this.progress});

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: ColoredBox(
      color: const Color(0xFF000000),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: DefaultTextStyle(
            style: const TextStyle(color: Color(0xFFFFFFFF), fontSize: 16),
            child: ListenableBuilder(
              listenable: progress,
              builder: (_, _) => _buildProgress(),
            ),
          ),
        ),
      ),
    ),
  );

  /// Builds the counts, a bar, the current test and the failed tests.
  Widget _buildProgress() {
    final failures = progress.failures;
    final color = failures.isEmpty
        ? const Color(0xFF4CAF50)
        : const Color(0xFFFF5252);
    final seconds = progress.elapsed.inSeconds;
    final time =
        '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '${progress.completed} of ${progress.total} tests',
          style: const TextStyle(fontSize: 28),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 6,
          child: ColoredBox(
            color: const Color(0xFF424242),
            child: FractionallySizedBox(
              alignment: Alignment.centerLeft,
              widthFactor: progress.total == 0
                  ? 0
                  : progress.completed / progress.total,
              child: ColoredBox(color: color),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Text('${progress.passed} passed · ${failures.length} failed · $time'),
        const SizedBox(height: 24),
        if (progress.isFinished)
          Text(_describeResult(), style: TextStyle(color: color, fontSize: 20))
        else ...[
          Text(
            progress.group,
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          Text(progress.test ?? 'Connecting to the test server'),
        ],
        const SizedBox(height: 24),
        Expanded(
          child: ListView(
            children: [
              for (final failure in failures)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(failure, style: TextStyle(color: color)),
                ),
            ],
          ),
        ),
      ],
    );
  }

  /// Describes the result of the finished tests.
  String _describeResult() {
    final missing = progress.total - progress.completed;
    if (missing > 0) {
      return 'Finished, $missing tests did not run';
    }
    return progress.failures.isEmpty
        ? 'All tests passed'
        : 'Finished with failures';
  }
}
