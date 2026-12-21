import 'package:material_ui/material_ui.dart';
import 'package:oxhttp_flutter/oxhttp_flutter.dart';

/// Shows the version, status, remote IP and the start of the body of a response.
class ResponseCard extends StatelessWidget {
  /// The response to show.
  final HttpResponse response;

  /// Creates a card for [response].
  const ResponseCard({
    super.key,
    required this.response,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${response.version.name} / ${response.statusCode}'),
            const SizedBox(height: 8),
            DecoratedBox(
              decoration: BoxDecoration(
                border: Border.all(color: Colors.grey),
              ),
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Column(
                  children: [
                    SelectableText('Remote IP: ${response.remoteIp}'),
                    SelectableText(response.bodyLabel),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Formatting of the response body.
extension on HttpResponse {
  /// The first 100 characters or bytes of the body.
  String get bodyLabel {
    return switch (this) {
      HttpTextResponse r =>
        r.body.length > 100 ? r.body.substring(0, 100) : r.body,
      HttpBytesResponse r => r.body.length > 100
          ? r.body.sublist(0, 100).toString()
          : r.body.toString(),
      HttpStreamResponse _ => '<Stream>',
    };
  }
}
