// ignore_for_file: avoid_print

import 'package:material_ui/material_ui.dart';
import 'package:oxhttp_flutter/oxhttp_flutter.dart';
import 'package:oxhttp_flutter_example/widgets/response_card.dart';

/// Initializes oxhttp and starts the demo of custom DNS resolution.
Future<void> main() async {
  await OxHttp.init();
  runApp(const MyApp());
}

/// The demo screen of custom DNS resolution.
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
  /// The number of requests, used to alternate the resolved address.
  int counter = 0;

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
                    counter++;
                    final res = await OxHttp.get(
                      'http://portquiz.net:8080',
                      settings: ClientSettings(
                        dnsSettings: DnsSettings.dynamic(
                          resolver: (String host) async {
                            if (counter % 2 == 0) {
                              print('Resolving "$host" as localhost');
                              return ['127.0.0.1'];
                            } else {
                              print('Resolving "$host" as portquiz.net');
                              return ['35.180.139.74'];
                            }
                          }
                        ),
                      ),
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
              if (response != null) ResponseCard(response: response!),
            ],
          ),
        ),
      ),
    );
  }
}
