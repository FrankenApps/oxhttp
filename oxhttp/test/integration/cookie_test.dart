import 'dart:convert';
import 'dart:io' hide HttpHeaders;

import 'package:oxhttp/oxhttp.dart' hide HttpRequest;
import 'package:test/test.dart';

void main() {
  setUpAll(Oxhttp.init);

  /// Echoes the `set` query parameters as `Set-Cookie` headers and redirects
  /// to the `redirect` query parameter.
  late HttpServer server;

  /// The `Cookie` header of each request the server received.
  late List<String?> received;

  setUp(() async {
    received = [];
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      received.add(request.headers.value('cookie'));
      for (final value in request.uri.queryParametersAll['set'] ?? []) {
        request.response.headers.add('set-cookie', value);
      }
      final redirect = request.uri.queryParameters['redirect'];
      if (redirect != null) {
        request.response.statusCode = HttpStatus.found;
        request.response.headers.set('location', redirect);
      }
      await request.response.close();
    });
    addTearDown(() => server.close(force: true));
  });

  /// Creates a client resolving the test host names to the local server.
  Future<OxhttpClient> createClient({
    bool storeCookies = true,
    List<OxhttpCookie> cookies = const [],
  }) => OxhttpClient.create(
    settings: ClientSettings(
      cookieSettings: CookieSettings(
        storeCookies: storeCookies,
        cookies: cookies,
      ),
      proxySettings: const ProxySettings.noProxy(),
      // Host names, unlike IP addresses, allow domain cookies.
      dnsSettings: DnsSettings.static(
        overrides: {
          for (final host in ['example.test', 'www.example.test'])
            host: ['127.0.0.1'],
        },
      ),
    ),
  );

  /// Returns the URL of [path] on the local server under [host].
  String url(String host, [String path = '/']) =>
      'http://$host:${server.port}$path';

  /// Sends a GET to [url] asking the server to set the cookies in [set] and
  /// to redirect to [redirect].
  Future<void> get(
    OxhttpClient client,
    String url, {
    List<String> set = const [],
    String? redirect,
  }) => client.get(
    url,
    query: null,
    queryRaw: [
      for (final s in set) ('set', s),
      if (redirect != null) ('redirect', redirect),
    ],
  );

  test('returns cookies set by the server', () async {
    final client = await createClient();
    await get(
      client,
      url('example.test'),
      set: [
        'session=abc; Path=/; HttpOnly; SameSite=Strict',
        'remember=1; Max-Age=3600; Path=/account; Secure',
        'shared=x; Domain=example.test',
      ],
    );

    final cookies = {for (final c in client.getCookies()) c.name: c};
    expect(cookies.keys, unorderedEquals(['session', 'remember', 'shared']));

    expect(
      cookies['session'],
      const OxhttpCookie(
        name: 'session',
        value: 'abc',
        domain: 'example.test',
        httpOnly: true,
        sameSite: CookieSameSite.strict,
      ),
    );
    expect(cookies['session']!.isSessionCookie, isTrue);

    final remember = cookies['remember']!;
    expect(remember.path, '/account');
    expect(remember.secure, isTrue);
    expect(
      remember.expires!.difference(
        DateTime.now().add(const Duration(hours: 1)),
      ),
      lessThan(const Duration(minutes: 1)),
    );

    // A Domain attribute makes it a cookie that is also sent to subdomains.
    expect(cookies['shared']!.domain, 'example.test');
    expect(cookies['shared']!.hostOnly, isFalse);
  });

  test('stores cookies set by redirect responses', () async {
    final client = await createClient();
    await get(
      client,
      url('example.test', '/login'),
      set: ['session=abc; Path=/'],
      redirect: '/home',
    );

    expect(client.getCookies().map((c) => c.name), ['session']);
    expect(received, [null, 'session=abc']);
  });

  test('sends the supplied cookies', () async {
    final client = await createClient(
      cookies: [
        const OxhttpCookie(name: 'host', value: '1', domain: 'example.test'),
        const OxhttpCookie(
          name: 'domain',
          value: '2',
          domain: 'example.test',
          hostOnly: false,
        ),
        const OxhttpCookie(
          name: 'account',
          value: '3',
          domain: 'example.test',
          path: '/account',
        ),
        const OxhttpCookie(
          name: 'secure',
          value: '4',
          domain: 'example.test',
          secure: true,
        ),
        OxhttpCookie(
          name: 'expired',
          value: '5',
          domain: 'example.test',
          expires: DateTime.utc(2000),
        ),
      ],
    );
    expect(client.getCookies(), hasLength(4));

    await get(client, url('example.test'));
    await get(client, url('www.example.test'));
    await get(client, url('example.test', '/account'));

    expect(received[0]!.split('; '), unorderedEquals(['host=1', 'domain=2']));
    expect(received[1], 'domain=2');
    expect(
      received[2]!.split('; '),
      unorderedEquals(['host=1', 'domain=2', 'account=3']),
    );
  });

  test('restores persisted cookies in a new client', () async {
    final first = await createClient();
    await get(
      first,
      url('example.test'),
      set: [
        'session=abc; HttpOnly',
        'shared=x; Domain=example.test; Max-Age=3600',
        // Not allowed by dart:io, but by browsers and the cookie store.
        'spaced=a b',
      ],
    );

    // Persist the cookies as JSON, e.g. in secure storage.
    final persisted = jsonEncode(first.getCookies());

    final second = await createClient(
      cookies: [
        for (final json in jsonDecode(persisted) as List)
          OxhttpCookie.fromJson(json as Map<String, Object?>),
      ],
    );
    expect(second.getCookies().toSet(), first.getCookies().toSet());

    await get(second, url('example.test'));
    await get(second, url('www.example.test'));
    expect(
      received[1]!.split('; '),
      unorderedEquals(['session=abc', 'shared=x', 'spaced=a b']),
    );
    // The host-only cookies stay host-only.
    expect(received[2], 'shared=x');
  });

  test('server can replace and remove cookies', () async {
    final client = await createClient(
      cookies: [
        const OxhttpCookie(name: 'a', value: '1', domain: 'example.test'),
        const OxhttpCookie(name: 'b', value: '2', domain: 'example.test'),
      ],
    );
    await get(client, url('example.test'), set: ['a=3', 'b=; Max-Age=0']);
    expect(client.getCookies(), [
      const OxhttpCookie(name: 'a', value: '3', domain: 'example.test'),
    ]);
  });

  test('rejects invalid cookies and clients without a store', () async {
    for (final cookie in [
      const OxhttpCookie(name: 'a', value: '1', domain: ''),
      const OxhttpCookie(name: 'a', value: '1', domain: '.example.test'),
      const OxhttpCookie(name: 'a', value: '1', domain: 'exa mple.test'),
      const OxhttpCookie(name: 'a=b', value: '1', domain: 'example.test'),
      const OxhttpCookie(name: 'a', value: '1;2', domain: 'example.test'),
      const OxhttpCookie(
        name: 'a',
        value: '1',
        domain: 'example.test',
        path: 'relative',
      ),
    ]) {
      await expectLater(
        createClient(cookies: [cookie]),
        throwsArgumentError,
        reason: '$cookie',
      );
    }

    final withoutStore = await createClient(storeCookies: false);
    expect(withoutStore.getCookies, throwsStateError);

    final client = await createClient();
    client.dispose();
    expect(client.getCookies, throwsStateError);
  });

  group('OxhttpCookie', () {
    final full = OxhttpCookie(
      name: 'session',
      value: 'a b',
      domain: 'example.com',
      hostOnly: false,
      path: '/api',
      secure: true,
      httpOnly: true,
      sameSite: CookieSameSite.lax,
      expires: DateTime.utc(2030, 1, 2, 3, 4, 5, 6),
    );

    test('round trips JSON', () {
      expect(
        OxhttpCookie.fromJson(
          jsonDecode(jsonEncode(full)) as Map<String, Object?>,
        ),
        full,
      );
      const minimal = OxhttpCookie(name: 'a', value: '', domain: 'x.test');
      expect(OxhttpCookie.fromJson(minimal.toJson()), minimal);
      expect(minimal.isSessionCookie, isTrue);
    });

    test('compares by value and keeps the value out of toString', () {
      final local = OxhttpCookie(
        name: full.name,
        value: full.value,
        domain: full.domain,
        hostOnly: false,
        path: full.path,
        secure: true,
        httpOnly: true,
        sameSite: CookieSameSite.lax,
        expires: full.expires!.toLocal(),
      );
      expect(local, full);
      expect(local.hashCode, full.hashCode);
      expect(full.toString(), isNot(contains('a b')));
    });
  });
}
