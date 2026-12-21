import 'package:dio/dio.dart';
import 'package:dio_compatibility_layer/dio_compatibility_layer.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oxhttp_flutter/oxhttp_flutter.dart';

/// Initializes oxhttp and starts the demo of oxhttp as the HTTP adapter of dio.
Future<void> main() async {
  await Oxhttp.init();
  runApp(const MyApp());
}

/// The demo screen of oxhttp as the HTTP adapter of dio.
class MyApp extends StatefulWidget {
  /// Creates the demo screen.
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

/// The state of [MyApp].
class _MyAppState extends State<MyApp> {
  /// The dio instance, created on the first request.
  Dio? _client;
  /// The last response, shown below the button.
  Response? response;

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
                  _client ??= await _createDioClient();

                  final res = await _client!.getUri(
                    Uri.https('tienisto.com'),
                  );
                  setState(() {
                    response = res;
                  });
                },
                child: const Text('Test'),
              ),
              if (response != null) Text(response!.statusCode.toString()),
              if (response != null)
                Card(
                  child: Text(response!.data.substring(0, 100).toString()),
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

/// Creates a dio instance that sends requests with oxhttp.
Future<Dio> _createDioClient() async {
  final dio = Dio();
  final compatibleClient = await OxhttpCompatibleClient.create();
  dio.httpClientAdapter = ConversionLayerAdapter(compatibleClient);
  return dio;
}
