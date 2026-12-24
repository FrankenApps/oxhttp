import 'dart:convert';
import 'dart:io' hide HttpHeaders;

import 'package:oxhttp/oxhttp.dart' hide HttpRequest;
import 'package:test/test.dart';

void main() {
  setUpAll(OxHttp.init);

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
  Future<OxHttpClient> createClient({
    bool storeCookies = true,
    List<OxHttpCookie> cookies = const [],
  }) => OxHttpClient.create(
    settings: ClientSettings(
      cookieSettings: CookieSettings(
        storeCookies: storeCookies,
        cookies: cookies,
      ),
      proxySettings: const ProxySettings.noProxy(),
      // Host names, unlike IP addresses, allow domain cookies.
      dnsSettings: DnsSettings.static(
        overrides: {
          for (final host in [
            'example.test',
            'www.example.test',
            'shop.co.uk',
            'www.shop.co.uk',
            'bank.co.uk',
            'co.uk',
          ])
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
    OxHttpClient client,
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
      const OxHttpCookie(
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
        const OxHttpCookie(name: 'host', value: '1', domain: 'example.test'),
        const OxHttpCookie(
          name: 'domain',
          value: '2',
          domain: 'example.test',
          hostOnly: false,
        ),
        const OxHttpCookie(
          name: 'account',
          value: '3',
          domain: 'example.test',
          path: '/account',
        ),
        const OxHttpCookie(
          name: 'secure',
          value: '4',
          domain: 'example.test',
          secure: true,
        ),
        OxHttpCookie(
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
          OxHttpCookie.fromJson(json as Map<String, Object?>),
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
        const OxHttpCookie(name: 'a', value: '1', domain: 'example.test'),
        const OxHttpCookie(name: 'b', value: '2', domain: 'example.test'),
      ],
    );
    await get(client, url('example.test'), set: ['a=3', 'b=; Max-Age=0']);
    expect(client.getCookies(), [
      const OxHttpCookie(name: 'a', value: '3', domain: 'example.test'),
    ]);
  });

  test('ignores cookies for public suffixes', () async {
    final client = await createClient();
    await get(
      client,
      url('www.shop.co.uk'),
      set: [
        'listed=1; Domain=co.uk',
        'dotted=1; Domain=.CO.UK',
        'top=1; Domain=uk',
        'shared=1; Domain=shop.co.uk',
      ],
    );
    // `test` is not on the list, but is a top-level domain.
    await get(client, url('example.test'), set: ['unlisted=1; Domain=test']);
    expect(client.getCookies(), [
      const OxHttpCookie(
        name: 'shared',
        value: '1',
        domain: 'shop.co.uk',
        hostOnly: false,
      ),
    ]);

    received.clear();
    await get(client, url('bank.co.uk'));
    await get(client, url('www.example.test'));
    await get(client, url('shop.co.uk'));
    expect(received, [null, null, 'shared=1']);
  });

  test('makes cookies of a public suffix itself host-only', () async {
    final client = await createClient(
      cookies: [
        const OxHttpCookie(
          name: 'supplied',
          value: '1',
          domain: 'co.uk',
          hostOnly: false,
        ),
      ],
    );
    await get(client, url('co.uk'), set: ['received=1; Domain=co.uk']);
    expect(
      {for (final c in client.getCookies()) c.name: c.hostOnly},
      {'supplied': true, 'received': true},
    );

    received.clear();
    await get(client, url('co.uk'));
    await get(client, url('shop.co.uk'));
    expect(
      received[0]!.split('; '),
      unorderedEquals(['supplied=1', 'received=1']),
    );
    expect(received[1], isNull);
  });

  test('adds and replaces cookies', () async {
    final client = await createClient();
    await get(client, url('example.test'), set: ['a=server', 'b=server']);

    const added = OxHttpCookie(name: 'a', value: '1', domain: 'example.test');
    client.addCookie(added);
    client.addCookie(
      const OxHttpCookie(
        name: 'shared',
        value: '2',
        domain: 'example.test',
        hostOnly: false,
      ),
    );
    // An expired cookie removes the stored one.
    client.addCookie(
      OxHttpCookie(
        name: 'b',
        value: '',
        domain: 'example.test',
        expires: DateTime.utc(2000),
      ),
    );
    expect(client.getCookies(), hasLength(2));
    expect(client.getCookies(), contains(added));

    await get(client, url('example.test'));
    await get(client, url('www.example.test'));
    expect(received[1]!.split('; '), unorderedEquals(['a=1', 'shared=2']));
    expect(received[2], 'shared=2');
  });

  test('removes a cookie by its name, domain and path', () async {
    final client = await createClient();
    await get(
      client,
      url('www.example.test'),
      set: [
        'session=1; Path=/',
        'session=2; Path=/account',
        'session=3; Path=/; Domain=example.test',
        'other=4; Path=/',
      ],
    );

    // The other attributes do not have to match.
    const session = OxHttpCookie(
      name: 'session',
      value: '',
      domain: 'www.example.test',
      secure: true,
    );
    expect(client.removeCookie(session), isTrue);
    expect(client.removeCookie(session), isFalse);
    expect(
      client.getCookies().map((c) => c.value),
      unorderedEquals(['2', '3', '4']),
    );

    client.getCookies().where((c) => c.name == 'session').forEach((cookie) {
      expect(client.removeCookie(cookie), isTrue, reason: '$cookie');
    });
    await get(client, url('www.example.test', '/account'));
    expect(received.last, 'other=4');
  });

  test('removes all cookies', () async {
    final client = await createClient(
      cookies: [
        const OxHttpCookie(name: 'a', value: '1', domain: 'example.test'),
      ],
    );
    await get(client, url('example.test'), set: ['b=2']);
    client.removeAllCookies();
    expect(client.getCookies(), isEmpty);

    await get(client, url('example.test'), set: ['c=3']);
    await get(client, url('example.test'));
    expect(received, ['a=1', null, 'c=3']);
  });

  test('does not share cookies between clients', () async {
    const cookie = OxHttpCookie(name: 'a', value: '1', domain: 'example.test');
    final first = await createClient(cookies: [cookie]);
    final second = await createClient(cookies: [cookie]);
    first.removeAllCookies();
    expect(first.getCookies(), isEmpty);
    expect(second.getCookies(), [cookie]);
  });

  test('rejects invalid cookies and clients without a store', () async {
    for (final cookie in [
      const OxHttpCookie(name: 'a', value: '1', domain: ''),
      const OxHttpCookie(name: 'a', value: '1', domain: '.example.test'),
      const OxHttpCookie(name: 'a', value: '1', domain: 'exa mple.test'),
      const OxHttpCookie(name: 'a=b', value: '1', domain: 'example.test'),
      const OxHttpCookie(name: 'a', value: '1;2', domain: 'example.test'),
      const OxHttpCookie(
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
      final client = await createClient();
      expect(() => client.addCookie(cookie), throwsArgumentError);
      expect(client.getCookies(), isEmpty);
    }

    final withoutStore = await createClient(storeCookies: false);
    final disposed = await createClient();
    disposed.dispose();
    const cookie = OxHttpCookie(name: 'a', value: '1', domain: 'example.test');
    for (final client in [withoutStore, disposed]) {
      expect(client.getCookies, throwsStateError);
      expect(() => client.addCookie(cookie), throwsStateError);
      expect(() => client.removeCookie(cookie), throwsStateError);
      expect(client.removeAllCookies, throwsStateError);
    }
  });

  group('OxHttpCookie', () {
    final full = OxHttpCookie(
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
        OxHttpCookie.fromJson(
          jsonDecode(jsonEncode(full)) as Map<String, Object?>,
        ),
        full,
      );
      const minimal = OxHttpCookie(name: 'a', value: '', domain: 'x.test');
      expect(OxHttpCookie.fromJson(minimal.toJson()), minimal);
      expect(minimal.isSessionCookie, isTrue);
    });

    test('compares by value and keeps the value out of toString', () {
      final local = OxHttpCookie(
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
