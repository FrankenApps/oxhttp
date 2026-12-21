// ignore_for_file: avoid_print

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:oxhttp_flutter/oxhttp_flutter.dart';
import 'package:oxhttp_flutter_example/widgets/response_card.dart';

/// The tokens of a logged-in user.
class Auth {
  /// The token used to get a new access token.
  final String refreshToken;
  /// The token sent with authenticated requests.
  final String accessToken;

  /// Creates the tokens.
  Auth({
    required this.refreshToken,
    required this.accessToken,
  });
}

/// The tokens of the logged-in user, or null.
final authProvider = StateProvider<Auth?>((ref) {
  return null;
});

/// The client with the authentication and logging interceptors.
final clientProvider = Provider<OxhttpClient>((ref) {
  return OxhttpClient.createSync(
    interceptors: [
      AuthInterceptor(ref),
      RefreshTokenInterceptor(ref),
      LoggingInterceptor(),
    ],
  );
});

/// This interceptor adds the Authorization header to the request.
class AuthInterceptor extends Interceptor {
  /// Reads the tokens.
  final Ref ref;

  /// Creates the interceptor reading tokens from [ref].
  AuthInterceptor(this.ref);

  /// Adds the access token as bearer token if logged in.
  @override
  Future<InterceptorResult<HttpRequest>> beforeRequest(
    HttpRequest request,
  ) async {
    final auth = ref.read(authProvider);
    if (auth != null) {
      return Interceptor.next(request.addHeader(
        name: HttpHeaderName.authorization,
        value: 'Bearer ${auth.accessToken}',
      ));
    }
    return Interceptor.next();
  }
}

/// This interceptor refreshes the token if the request fails with a 401 or 403.
class RefreshTokenInterceptor extends RetryInterceptor {
  /// Stores the refreshed tokens.
  final Ref ref;

  /// Creates the interceptor storing tokens in [ref].
  RefreshTokenInterceptor(this.ref);

  /// Retries once with the refreshed token.
  @override
  int get maxRetries => 1;

  /// Retries on 401 and 403.
  @override
  bool shouldRetry(HttpResponse? response, OxhttpException? exception) {
    return exception is OxhttpStatusCodeException &&
        (exception.statusCode == 401 || exception.statusCode == 403);
  }

  /// Refreshes the tokens before retrying.
  @override
  Future<HttpRequest?> beforeRetry(
    int attempt,
    HttpRequest request,
    HttpResponse? response,
    OxhttpException? exception,
  ) async {
    ref.read(authProvider.notifier).state = await refresh();
    return null;
  }

  /// Logs in again to get new tokens.
  Future<Auth?> refresh() async {
    print('Refreshing token...');
    final response = await Oxhttp.post(
      'https://dummyjson.com/auth/login',
      interceptors: [LoggingInterceptor()],
      body: const HttpBody.json({
        'username': 'emilys',
        'password': 'emilyspass',
      }),
    );

    final body = response.bodyToJson;

    return Auth(
      refreshToken: body['refreshToken'] as String,
      accessToken: body['token'] as String,
    );
  }
}

/// Prints every request.
class LoggingInterceptor extends SimpleInterceptor {
  /// Prints the URL and headers of [request].
  @override
  Future<InterceptorResult<HttpRequest>> beforeRequest(
    HttpRequest request,
  ) async {
    print('Request: ${request.url}, headers: ${request.headers}');
    return Interceptor.next();
  }
}

/// Initializes oxhttp and starts the demo of authentication interceptors backed by Riverpod.
Future<void> main() async {
  await Oxhttp.init();

  runApp(const ProviderScope(
    child: MyApp(),
  ));
}

/// The demo screen of authentication interceptors backed by Riverpod.
class MyApp extends ConsumerStatefulWidget {
  /// Creates the demo screen.
  const MyApp({super.key});

  @override
  ConsumerState<MyApp> createState() => _MyAppState();
}

/// The state of [MyApp].
class _MyAppState extends ConsumerState<MyApp> {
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
                    final res = await ref.read(clientProvider).get(
                          'https://dummyjson.com/auth/me',
                        );

                    setState(() {
                      response = res;
                    });
                  } catch (e) {
                    if (e is OxhttpStatusCodeException) {
                      print('Body: ${e.body}');
                    }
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
