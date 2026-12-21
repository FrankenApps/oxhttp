// ignore_for_file: avoid_print

import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:oxhttp_flutter/oxhttp_flutter.dart';
import 'package:oxhttp_flutter_example/widgets/response_card.dart';

/// Initializes oxhttp and starts the demo of streamed request bodies with upload progress.
Future<void> main() async {
  await OxHttp.init();
  runApp(const MyApp());
}

/// The demo screen of streamed request bodies with upload progress.
class MyApp extends StatefulWidget {
  /// Creates the demo screen.
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

/// The state of [MyApp].
class _MyAppState extends State<MyApp> {
  /// The last response, shown below the button.
  HttpTextResponse? response;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        appBar: AppBar(
          title: const Text('Test Page'),
        ),
        body: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              ElevatedButton(
                onPressed: () async {
                  print('Sending request...');

                  final payload = {
                    'name': 'oxhttp!',
                    'job': 'leader',
                  };

                  final bytes = utf8.encode(jsonEncode(payload));

                  final res = await OxHttp.post(
                    'https://reqres.in/api/users',
                    headers: const HttpHeaders.map({
                      HttpHeaderName.contentType: 'application/json',
                    }),
                    body: HttpBody.stream(Stream.fromIterable([bytes]), length: bytes.length),
                  );

                  print('Got response: $res');

                  setState(() {
                    response = res;
                  });
                },
                child: const Text('Test'),
              ),
              if (response != null) ResponseCard(response: response!),
            ],
          ),
        ),
      ),
    );
  }
}
