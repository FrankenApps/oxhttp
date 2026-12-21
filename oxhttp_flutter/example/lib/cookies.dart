// ignore_for_file: avoid_print

import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:oxhttp_flutter/oxhttp_flutter.dart';
import 'package:oxhttp_flutter_example/widgets/response_card.dart';

/// Initializes oxhttp and starts the demo of storing, reading and restoring cookies.
Future<void> main() async {
  await OxHttp.init();
  runApp(const MyApp());
}

/// The demo screen of storing, reading and restoring cookies.
class MyApp extends StatefulWidget {
  /// Creates the demo screen.
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

/// The state of [MyApp].
class _MyAppState extends State<MyApp> {
  /// Settings of a client that stores cookies.
  static const _settings = ClientSettings(
    cookieSettings: CookieSettings(storeCookies: true),
  );

  /// The client; replaced to simulate an app restart.
  OxHttpClient client = OxHttpClient.createSync(settings: _settings);
  /// The last response, shown below the buttons.
  HttpResponse? response;

  /// The cookies saved as JSON. Use secure storage such as
  /// flutter_secure_storage in a real app.
  String? saved;

  /// Runs [action], prints a failure and rebuilds.
  Future<void> run(Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      print(e);
    }
    setState(() {});
  }

  @override
  void dispose() {
    client.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cookies = client.getCookies();
    return MaterialApp(
      home: Scaffold(
        appBar: AppBar(
          title: const Text('Cookies'),
        ),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ElevatedButton(
                  onPressed: () => run(() async {
                    // The server sets the cookies with Set-Cookie headers.
                    response = await client.get(
                      'https://httpbin.org/cookies/set',
                      query: {'cookie1': 'value1', 'cookie2': 'value2'},
                    );
                  }),
                  child: const Text('Let the server set cookies'),
                ),
                ElevatedButton(
                  onPressed: () => run(() async {
                    // httpbin.org returns the cookies that the client sent.
                    response = await client.get('https://httpbin.org/cookies');
                  }),
                  child: const Text('Send the cookies'),
                ),
                ElevatedButton(
                  onPressed: () => run(() async {
                    saved = jsonEncode(cookies);
                  }),
                  child: const Text('Save the cookies'),
                ),
                ElevatedButton(
                  onPressed: saved == null
                      ? null
                      : () => run(() async {
                          // Simulates an app restart: the saved cookies are
                          // supplied when creating the new client.
                          final json = jsonDecode(saved!) as List<Object?>;
                          client.dispose();
                          client = OxHttpClient.createSync(
                            settings: _settings.copyWith(
                              cookieSettings: CookieSettings(
                                cookies: [
                                  for (final cookie in json)
                                    OxHttpCookie.fromJson(
                                        cookie as Map<String, Object?>),
                                ],
                              ),
                            ),
                          );
                        }),
                  child: const Text('Restore them in a new client'),
                ),
                ElevatedButton(
                  onPressed: () => run(() async {
                    // A new client without cookies, e.g. after a logout.
                    client.dispose();
                    client = OxHttpClient.createSync(settings: _settings);
                  }),
                  child: const Text('Start without cookies'),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Text(
              'Stored cookies (${cookies.length})',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            for (final cookie in cookies)
              ListTile(
                title: Text('${cookie.name}=${cookie.value}'),
                subtitle: Text(
                  'Domain: ${cookie.domain}'
                  '${cookie.hostOnly ? '' : ' and subdomains'}, '
                  'path: ${cookie.path}\n'
                  'Expires: ${cookie.expires ?? 'end of session'}',
                ),
              ),
            if (response != null) ResponseCard(response: response!),
          ],
        ),
      ),
    );
  }
}
