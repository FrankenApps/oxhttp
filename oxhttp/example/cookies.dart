import 'dart:convert';
import 'dart:io' show Directory, File, exit;

import 'package:oxhttp/oxhttp.dart';

/// Persists the cookies of a client in a file, so they survive restarts.
/// In an app, prefer secure storage such as `flutter_secure_storage`.
///
/// Run it twice: the second run restores and sends the cookies of the first.
Future<void> main() async {
  await OxHttp.init();
  final file = File('${Directory.systemTemp.path}/oxhttp_cookies.json');

  // Load the cookies of the last run.
  final saved = file.existsSync()
      ? [
          for (final json in jsonDecode(file.readAsStringSync()) as List)
            OxHttpCookie.fromJson(json as Map<String, Object?>),
        ]
      : <OxHttpCookie>[];
  print('Loaded ${saved.length} cookies from ${file.path}');

  // Supply them, and a cookie of your own, when creating the client.
  final client = await OxHttpClient.create(
    settings: ClientSettings(
      cookieSettings: CookieSettings(
        cookies: [
          ...saved,
          // Host-only unless hostOnly is false.
          OxHttpCookie(
            name: 'theme',
            value: 'dark',
            domain: 'httpbin.org',
            expires: DateTime.now().add(const Duration(days: 30)),
          ),
        ],
      ),
    ),
  );

  // Let the server set a cookie with a Set-Cookie header.
  await client.get(
    'https://httpbin.org/cookies/set',
    query: {'visited': DateTime.now().toIso8601String()},
  );

  // Read out the stored cookies.
  for (final cookie in client.getCookies()) {
    print(
      '${cookie.name}=${cookie.value} '
      '(domain: ${cookie.domain}, path: ${cookie.path}, '
      'expires: ${cookie.expires ?? 'end of session'})',
    );
  }

  // The server echoes the cookies the client sent.
  final response = await client.get('https://httpbin.org/cookies');
  print('Sent: ${response.body}');

  // Save the cookies for the next run.
  file.writeAsStringSync(jsonEncode(client.getCookies()));
  print('Saved the cookies to ${file.path}');

  // The native library keeps the process alive.
  exit(0);
}
