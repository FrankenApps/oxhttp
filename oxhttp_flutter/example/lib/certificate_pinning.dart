// ignore_for_file: avoid_print

import 'package:material_ui/material_ui.dart';
import 'package:oxhttp_flutter/oxhttp_flutter.dart';
import 'package:oxhttp_flutter_example/widgets/response_card.dart';

/// Initializes oxhttp and starts the demo of certificate pinning.
Future<void> main() async {
  await OxHttp.init();
  runApp(const MyApp());
}

/// The demo screen of certificate pinning.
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

  /// The last error, shown below the button.
  Object? error;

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
                    final res = await OxHttp.get(
                      'https://example.com',
                      settings: const ClientSettings(
                        tlsSettings: TlsSettings(
                          certificatePins: [
                            // Replace it with the hash of the public key, which
                            // the error contains. Until then, the server is
                            // rejected although its certificate is valid.
                            CertificatePin.publicKey(
                              'sha256/AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=',
                            ),
                          ],
                        ),
                      ),
                    );
                    setState(() {
                      response = res;
                      error = null;
                    });
                  } catch (e, st) {
                    print(e);
                    print(st);
                    setState(() {
                      response = null;
                      error = e;
                    });
                  }
                },
                child: const Text('Test'),
              ),
              if (response != null) ResponseCard(response: response!),
              if (error != null) SelectableText('$error'),
            ],
          ),
        ),
      ),
    );
  }
}
