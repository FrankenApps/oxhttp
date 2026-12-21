// ignore_for_file: avoid_print

import 'package:material_ui/material_ui.dart';
import 'package:oxhttp_flutter/oxhttp_flutter.dart';
import 'package:oxhttp_flutter_example/widgets/response_card.dart';

/// Initializes oxhttp and starts the demo of interceptors that fake, replace and handle responses.
Future<void> main() async {
  await OxHttp.init();
  runApp(const MyApp());
}

/// The demo screen of interceptors that fake, replace and handle responses.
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
                    final res = await OxHttp.get(
                      'https://reqres.in/api/users',
                      query: {'page': '5'},
                      settings: const ClientSettings(
                        httpVersionPref: HttpVersionPref.http3,
                      ),
                      interceptors: [
                        _ReturnFakeInterceptor(),
                      ],
                    );
                    setState(() {
                      response = res;
                    });
                  } catch (e, st) {
                    print(e);
                    print(st);
                  }
                },
                child: const Text('Fake before sending'),
              ),
              ElevatedButton(
                onPressed: () async {
                  try {
                    final res = await OxHttp.get(
                      'https://reqres.in/api/users',
                      query: {'page': '5'},
                      settings: const ClientSettings(
                        httpVersionPref: HttpVersionPref.http3,
                      ),
                      interceptors: [
                        _ReturnFakeAfterSendInterceptor(),
                      ],
                    );
                    setState(() {
                      response = res;
                    });
                  } catch (e, st) {
                    print(e);
                    print(st);
                  }
                },
                child: const Text('Fake after receiving'),
              ),
              ElevatedButton(
                onPressed: () async {
                  try {
                    final client = await OxHttpClient.create(
                      interceptors: [
                        RetryInterceptor(
                          maxRetries: 1,
                          beforeRetry: (
                            int retryCount,
                            HttpRequest request,
                            HttpResponse? response,
                            OxHttpException? exception,
                          ) async {
                            print('Got Retry!: $exception');
                            return request.copyWith(
                              url: 'https://reqres.in/api/users',
                              query: {'page': '2'},
                            );
                          },
                        ),
                      ],
                    );
                    final res = await client.get(
                      'https://reqres.in/apiw/usersa',
                      query: {'page': '5'},
                    );
                    setState(() {
                      response = res;
                    });
                  } catch (e, st) {
                    print(e);
                    print(st);
                  }
                },
                child: const Text('Handle 404'),
              ),
              if (response != null) ResponseCard(response: response!),
            ],
          ),
        ),
      ),
    );
  }
}

/// Resolves every request with a fake response without sending it.
class _ReturnFakeInterceptor extends Interceptor {
  /// Resolves [request] with a fake 204 response.
  @override
  Future<InterceptorResult<HttpRequest>> beforeRequest(
      HttpRequest request) async {
    return Interceptor.resolve(HttpTextResponse(
      remoteIp: null,
      request: request,
      version: HttpVersion.http1_1,
      statusCode: 204,
      headers: [],
      body: 'Intercepted!',
    ));
  }
}

/// Replaces every response with a fake one that quotes its body.
class _ReturnFakeAfterSendInterceptor extends Interceptor {
  /// Resolves with a fake 204 response quoting the body of [response].
  @override
  Future<InterceptorResult<HttpResponse>> afterResponse(
      HttpResponse response) async {
    return Interceptor.resolve(HttpTextResponse(
      remoteIp: response.remoteIp,
      request: response.request,
      version: HttpVersion.http1_1,
      statusCode: 204,
      headers: [],
      body: 'Intercepted >> ${(response as HttpTextResponse).body}',
    ));
  }
}
