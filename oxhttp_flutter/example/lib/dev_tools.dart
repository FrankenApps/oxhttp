// ignore_for_file: avoid_print

import 'dart:convert';

import 'package:cupertino_http/cupertino_http.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oxhttp_flutter/oxhttp_flutter.dart';
import 'package:http/http.dart' as http;
import 'package:oxhttp_flutter_example/widgets/response_card.dart';

/// Initializes oxhttp and starts the demo of requests shown in the DevTools Network tab.
Future<void> main() async {
  await Oxhttp.init();
  runApp(const MyApp());
}

/// The demo screen of requests shown in the DevTools Network tab.
class MyApp extends StatefulWidget {
  /// Creates the demo screen.
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

/// The state of [MyApp].
class _MyAppState extends State<MyApp> {
  /// The last response, shown below the buttons.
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
                  try {
                    final res = await Oxhttp.post(
                      'https://reqres.in/api/users',
                      body: const HttpBody.json({
                        'name': 'morpheus',
                        'job': 'leader',
                      }),
                    );
                    setState(() {
                      response = res;
                    });
                  } catch (e, st) {
                    print(e);
                    print(st);
                  }
                },
                child: const Text('Oxhttp Test'),
              ),
              ElevatedButton(
                onPressed: () async {
                  try {
                    final res = await Oxhttp.post(
                      'https://reqres.ina/api/users',
                      body: const HttpBody.json({
                        'name': 'morpheus',
                        'job': 'leader',
                      }),
                    );
                    setState(() {
                      response = res;
                    });
                  } catch (e, st) {
                    print(e);
                    print(st);
                  }
                },
                child: const Text('Oxhttp Connection Error Test'),
              ),
              ElevatedButton(
                onPressed: () async {
                  try {
                    final res = await Oxhttp.post(
                      'https://reqres.in/aapi/users',
                      body: const HttpBody.json({
                        'name': 'morpheus',
                        'job': 'leader',
                      }),
                    );
                    setState(() {
                      response = res;
                    });
                  } catch (e, st) {
                    print(e);
                    print(st);
                  }
                },
                child: const Text('Oxhttp 404 Error Test'),
              ),
              ElevatedButton(
                onPressed: () async {
                  try {
                    await http.post(
                      Uri.parse('https://reqres.in/api/users'),
                      body: jsonEncode({
                        'name': 'morpheus',
                        'job': 'leader',
                      }),
                    );
                  } catch (e, st) {
                    print(e);
                    print(st);
                  }
                },
                child: const Text('Http Test'),
              ),
              ElevatedButton(
                onPressed: () async {
                  try {
                    final config = URLSessionConfiguration.ephemeralSessionConfiguration();
                    config.cache = null;
                    final client = CupertinoClient.fromSessionConfiguration(config);
                    await client.post(
                      Uri.parse('https://reqres.in/api/users'),
                      body: {
                        'name': 'morpheus',
                        'job': 'leader',
                      },
                    );
                  } catch (e, st) {
                    print(e);
                    print(st);
                  }
                },
                child: const Text('Cupertino Test'),
              ),
              if (response != null) ResponseCard(response: response!),
            ],
          ),
        ),
      ),
    );
  }
}
