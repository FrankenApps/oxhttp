import 'dart:io';

import 'package:rhttp_dart/rhttp_dart.dart';

Future<void> main() async {
  await Rhttp.init();

  try {
    final res = await Rhttp.get(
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
