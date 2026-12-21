// ignore_for_file: avoid_print

import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:oxhttp_flutter/oxhttp_flutter.dart';

/// Initializes oxhttp and starts the demo of the `dart:io` compatible client.
Future<void> main() async {
  await Oxhttp.init();
  runApp(const MyApp());
}

/// The demo screen of the `dart:io` compatible client.
class MyApp extends StatefulWidget {
  /// Creates the demo screen.
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

/// The state of [MyApp].
class _MyAppState extends State<MyApp> {
  /// The client, created on the first request.
  HttpClient? client;
  /// The last response body, shown below the button.
  String? response;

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

                  client ??= await IoCompatibleClient.create();

                  final req = await client!.postUrl(
                    Uri.parse('https://reqres.in/api/users'),
                  );
                  req.headers.add('content-type', 'application/json');

                  final bytes = utf8.encode(jsonEncode(payload));
                  req.add(bytes);

                  final res = await req.close();
                  final resText = await res.transform(utf8.decoder).toList();

                  print('Response: ${resText.join()}');

                  setState(() {
                    response = resText.join();
                  });
                },
                child: const Text('Test'),
              ),
              if (response != null) Text(response!),
            ],
          ),
        ),
      ),
    );
  }
}
