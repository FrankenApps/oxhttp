import 'dart:typed_data';

/// The downloads served by the benchmark server.
enum DownloadType {
  /// 10000 downloads of 1 KB.
  small(
    iterations: 10000,
    url: 'https://localhost:3000/small',
  ),
  /// 100 downloads of 10 MB.
  large(
    iterations: 100,
    url: 'https://localhost:3000/large',
  ),
  ;

  /// Creates a download type.
  const DownloadType({
    required this.iterations,
    required this.url,
  });

  /// The number of downloads.
  final int iterations;
  /// The URL of the file to download.
  final String url;
}

/// One benchmark: a library, its configuration and how to run it.
class BenchmarkMetadata {
  /// The name of the HTTP library under test.
  final String library;
  /// Labels describing the configuration.
  final List<String> tags;
  /// The download, or null for an upload benchmark.
  final DownloadType? downloadType;
  /// Whether this is an upload benchmark.
  final bool upload;
  /// Runs the benchmark.
  final BenchmarkExecutor executor;

  /// Creates a download benchmark.
  BenchmarkMetadata.download({
    required this.library,
    required this.tags,
    required this.downloadType,
    required this.executor,
  }) : upload = false;

  /// Creates an upload benchmark.
  BenchmarkMetadata.upload({
    required this.library,
    required this.tags,
    required this.executor,
  })  : downloadType = null,
        upload = true;

  /// Runs the benchmark and returns the elapsed milliseconds.
  Future<int> run() async {
    return await executor.run(this);
  }

  @override
  int get hashCode =>
      library.hashCode ^
      tags.hashCode ^
      downloadType.hashCode ^
      upload.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is BenchmarkMetadata &&
          runtimeType == other.runtimeType &&
          library == other.library &&
          tags == other.tags &&
          downloadType == other.downloadType &&
          upload == other.upload;

  @override
  String toString() {
    return 'BenchmarkMetadata($library, $tags, ${downloadType?.name}, $upload)';
  }
}

/// The progress of a benchmark.
class BenchmarkState {
  /// Whether the benchmark is running.
  final bool running;
  /// The elapsed milliseconds of the last run, or null.
  final int? time;

  /// Creates a state.
  const BenchmarkState({
    required this.running,
    required this.time,
  });
}

/// Runs the iterations of a benchmark with client type [T], URL type [U] and
/// result type [R].
sealed class BenchmarkExecutor<T, U, R> {
  /// Creates the client used for all iterations.
  final Future<T> Function() createClient;
  /// Converts the URL string into the type the client expects.
  final U Function(String) urlEncoder;
  /// Sends one request.
  final Future<R> Function(T client, U url) runIteration;

  /// Base constructor for the executor variants.
  BenchmarkExecutor({
    required this.createClient,
    required this.urlEncoder,
    required this.runIteration,
  });

  /// Creates an executor whose iterations return the body as bytes.
  static BenchmarkExecutor downloadBytes<T, U>({
    required Future<T> Function() createClient,
    required U Function(String) urlEncoder,
    required Future<Uint8List> Function(T client, U url) runIteration,
  }) => _BenchmarkExecutorDownloadBytes<T, U>._(
        createClient: createClient,
        urlEncoder: urlEncoder,
        runIteration: runIteration,
      );

  /// Creates an executor whose iterations return the body as a stream.
  static BenchmarkExecutor downloadStream<T, U>({
    required Future<T> Function() createClient,
    required U Function(String) urlEncoder,
    required Future<Stream<List<int>>> Function(T client, U url) runIteration,
  }) => _BenchmarkExecutorDownloadStream<T, U>._(
        createClient: createClient,
        urlEncoder: urlEncoder,
        runIteration: runIteration,
      );

  /// Creates an executor whose iterations upload a body and return the status.
  static BenchmarkExecutor upload<T, U>({
    required Future<T> Function() createClient,
    required U Function(String) urlEncoder,
    required Future<String> Function(T client, U url) runIteration,
  }) => _BenchmarkExecutorUpload<T, U>._(
        createClient: createClient,
        urlEncoder: urlEncoder,
        runIteration: runIteration,
      );

  /// Runs all iterations of [metadata] and returns the elapsed milliseconds.
  Future<int> run(BenchmarkMetadata metadata) async {
    print(
      'Starting Benchmark for ${metadata.library} (${metadata.tags.join(', ')}) ...',
    );

    final client = await createClient();
    final url = urlEncoder(
      metadata.upload
          ? 'https://localhost:3000/upload'
          : metadata.downloadType!.url,
    );
    final count = metadata.upload ? 100 : metadata.downloadType!.iterations;
    final padLeft = count.toString().length;

    final stopwatch = Stopwatch()..start();
    for (var i = 0; i < count; i++) {
      await runIterationWrapper(
        client: client,
        url: url,
        i: i,
        padLeft: padLeft,
      );
    }

    final time = stopwatch.elapsedMilliseconds;
    print('Elapsed time: $time ms');
    return stopwatch.elapsedMilliseconds;
  }

  /// Runs iteration [i] and prints its result.
  Future<void> runIterationWrapper({
    required T client,
    required U url,
    required int i,
    required int padLeft,
  });
}

/// An executor for downloads returning bytes.
class _BenchmarkExecutorDownloadBytes<T, U>
    extends BenchmarkExecutor<T, U, Uint8List> {
  _BenchmarkExecutorDownloadBytes._({
    required super.createClient,
    required super.urlEncoder,
    required super.runIteration,
  });

  /// Downloads once and prints the body length.
  Future<void> runIterationWrapper({
    required T client,
    required U url,
    required int i,
    required int padLeft,
  }) async {
    final response = await runIteration(client, url);
    print('[${'${i + 1}'.padLeft(padLeft)}] ${response.length}');
  }
}

/// An executor for downloads returning a stream.
class _BenchmarkExecutorDownloadStream<T, U>
    extends BenchmarkExecutor<T, U, Stream<List<int>>> {
  _BenchmarkExecutorDownloadStream._({
    required super.createClient,
    required super.urlEncoder,
    required super.runIteration,
  });

  /// Downloads once, reads the stream and prints the byte count.
  Future<void> runIterationWrapper({
    required T client,
    required U url,
    required int i,
    required int padLeft,
  }) async {
    final response = await runIteration(client, url);
    int bytes = 0;
    await for (final event in response) {
      bytes += event.length;
    }
    print('[${'${i + 1}'.padLeft(padLeft)}] $bytes');
  }
}

/// An executor for uploads.
class _BenchmarkExecutorUpload<T, U>
    extends BenchmarkExecutor<T, U, String> {
  _BenchmarkExecutorUpload._({
    required super.createClient,
    required super.urlEncoder,
    required super.runIteration,
  });

  /// Uploads once and prints the status.
  Future<void> runIterationWrapper({
    required T client,
    required U url,
    required int i,
    required int padLeft,
  }) async {
    final status = await runIteration(client, url);
    print('[${'${i + 1}'.padLeft(padLeft)}] $status');
  }
}
