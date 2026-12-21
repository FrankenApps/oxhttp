import 'package:benchmark/benchmark.dart';
import 'package:material_ui/material_ui.dart';

/// Shows a benchmark with its last time and a button to run it.
class BenchmarkCard extends StatelessWidget {
  /// The benchmark to show.
  final BenchmarkMetadata benchmark;
  /// The states of all benchmarks, updated when this one runs.
  final Map<BenchmarkMetadata, BenchmarkState> state;
  /// Rebuilds the page after [state] changed.
  final void Function() rebuild;

  /// Creates a card for [benchmark].
  const BenchmarkCard({
    super.key,
    required this.benchmark,
    required this.state,
    required this.rebuild,
  });

  @override
  Widget build(BuildContext context) {
    final state = this.state[benchmark] ??
        const BenchmarkState(
          running: false,
          time: null,
        );

    return SizedBox(
      width: 300,
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          title: Text(benchmark.library),
          subtitle: Row(
            children: benchmark.tags
                .map(
                  (tag) => Container(
                    margin: const EdgeInsets.only(right: 5),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.grey[300],
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: Text(tag),
                  ),
                )
                .toList(),
          ),
          trailing: state.running
              ? const CircularProgressIndicator()
              : Text('${state.time ?? '-'} ms'),
          onTap: state.running
              ? null
              : () async {
                  this.state[benchmark] = BenchmarkState(
                    running: true,
                    time: state.time,
                  );
                  rebuild();
                  final result = await benchmark.run();
                  this.state[benchmark] = BenchmarkState(
                    running: false,
                    time: result,
                  );
                  rebuild();
                },
        ),
      ),
    );
  }
}
