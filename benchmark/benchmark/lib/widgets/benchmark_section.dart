import 'package:material_ui/material_ui.dart';

/// A titled group of benchmark rows.
class BenchmarkSection extends StatelessWidget {
  /// The section title.
  final String title;
  /// The rows of benchmark cards.
  final List<List<Widget>> children;

  /// Creates a section.
  const BenchmarkSection({
    super.key,
    required this.title,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        const SizedBox(height: 20),
        Text(
          title,
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: children.map((column) {
            return Column(
              children: column,
            );
          }).toList(),
        ),
      ],
    );
  }
}
