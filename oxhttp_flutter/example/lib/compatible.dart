// ignore_for_file: avoid_print

import 'package:material_ui/material_ui.dart';
import 'package:http/http.dart' as http;
import 'package:oxhttp_flutter/oxhttp_flutter.dart';

/// Initializes oxhttp and starts the demo of the `package:http` compatible client.
Future<void> main() async {
  await Oxhttp.init();
  runApp(const MyApp());
}

/// The demo screen of the `package:http` compatible client.
class MyApp extends StatefulWidget {
  /// Creates the demo screen.
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

/// The state of [MyApp].
class _MyAppState extends State<MyApp> {
  /// The client, created on the first request.
  http.Client? _client;
  /// The last response, shown below the button.
  http.Response? response;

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
                    _client ??= await OxhttpCompatibleClient.create();

                    final res = await _client!.get(
                      Uri.https('reqres.in', '/apis/users', {'page': '5'}),
                    );
                    setState(() {
                      response = res;
                    });
                  } on OxhttpWrappedClientException catch (e) {
                    print(e);
                  }
                },
                child: const Text('Test'),
              ),
              if (response != null) Text(response!.statusCode.toString()),
              if (response != null)
                Card(
                  child: Text(response!.body.substring(0, 100).toString()),
                ),
              if (response != null)
                Card(
                  child: Text(response!.headers.toString()),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
