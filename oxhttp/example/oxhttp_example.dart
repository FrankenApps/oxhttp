import 'dart:io';

import 'package:oxhttp/oxhttp.dart';

Future<void> main() async {
  await Oxhttp.init();

  try {
    final res = await Oxhttp.get(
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
