// ignore_for_file: avoid_print

import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:oxhttp_flutter/oxhttp_flutter.dart';

/// Initializes oxhttp and starts the demo of streamed response bodies.
Future<void> main() async {
  await Oxhttp.init();
  runApp(const MyApp());
}

/// The demo screen of streamed response bodies.
class MyApp extends StatefulWidget {
  /// Creates the demo screen.
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

/// The state of [MyApp].
class _MyAppState extends State<MyApp> {
  /// The last response, shown below the button.
  HttpStreamResponse? response;
  /// The body received so far.
  String text = '';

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

                  final res = await Oxhttp.requestStream(
                    method: HttpMethod.get,
                    url: 'https://reqres.in/api/users',
                    query: {'page': '5'},
                    headers: const HttpHeaders.map({
                      HttpHeaderName.lastModified: 'application/json',
                    }),
                    settings: const ClientSettings(
                      httpVersionPref: HttpVersionPref.http3,
                    ),
                  );

                  print('Got response: $res');

                  setState(() {
                    response = res;
                  });

                  final bytes = <int>[];
                  res.body.listen((event) {
                    print('Bytes: $event');
                    bytes.addAll(event);
                    setState(() {
                      try {
                        text = utf8.decode(bytes);
                        print('Text: $text');
                      } catch (e) {
                        text = 'Error: $e';
                      }
                    });
                  }, onDone: () {
                    print('Stream done');
                  });
                },
                child: const Text('Test'),
              ),
              if (response != null) Text(response!.version.toString()),
              if (response != null) Text(response!.statusCode.toString()),
              if (response != null) Text(text),
              if (response != null) Text(response!.headers.toString()),
            ],
          ),
        ),
      ),
    );
  }
}
