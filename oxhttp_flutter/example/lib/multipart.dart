// ignore_for_file: avoid_print

import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:oxhttp_flutter/oxhttp_flutter.dart';

/// Initializes oxhttp and starts the demo of multipart uploads.
Future<void> main() async {
  await OxHttp.init();
  runApp(const MyApp());
}

/// The demo screen of multipart uploads.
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
                  try {
                    final res = await OxHttp.post(
                      'http://localhost:3000/',
                      body: HttpBody.multipart({
                        'name': const MultipartItem.text(
                          text: 'Tom',
                          fileName: 'name.txt',
                        ),
                        'binary': MultipartItem.bytes(
                          bytes: Uint8List.fromList([
                            for (int i = 0; i < 256; i++) i,
                          ]),
                          fileName: 'test.txt',
                        ),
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
                child: const Text('Test'),
              ),
              if (response != null) Text(response!.version.toString()),
              if (response != null) Text(response!.statusCode.toString()),
              if (response != null)
                Text(response!.body.codeUnits.take(100).toString()),
            ],
          ),
        ),
      ),
    );
  }
}
