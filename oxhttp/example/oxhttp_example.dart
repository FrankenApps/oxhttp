import 'dart:io';

import 'package:oxhttp/oxhttp.dart';

/// Sends a GET request over HTTP/3 and prints the response.
Future<void> main() async {
  await OxHttp.init();

  try {
    final res = await OxHttp.get(
      'https://api.restful-api.dev/objects',
      settings: const ClientSettings(httpVersionPref: HttpVersionPref.http3),
    );

    print('Response: ${res.body}');
    exit(0);
  } catch (e, st) {
    print(e);
    print(st);

    exit(1);
  }
}
