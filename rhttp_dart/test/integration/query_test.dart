import 'package:rhttp_dart/rhttp_dart.dart';
import 'package:rhttp_dart/src/rust/frb_generated.dart';
import 'package:test/test.dart';

import '../mocks.dart';

void main() {
  late MockRustLibApi mockApi;

  setUpAll(() async {
    mockApi = MockRustLibApi.createAndRegister();

    RustLib.initMock(api: mockApi);
  });

  test('Should pass no query parameters by default', () async {
    List<(String, String)>? observedQuery;
    mockApi.mockDefaultResponse(
      onAnswer: (invocation) => observedQuery = invocation.query,
    );

    await Rhttp.get('https://example.com');

    expect(observedQuery, isNull);
  });

  test('Should pass query parameters', () async {
    List<(String, String)>? observedQuery;
    mockApi.mockDefaultResponse(
      onAnswer: (invocation) => observedQuery = invocation.query,
    );

    await Rhttp.get('https://example.com', query: {'a': '1', 'b': '2'});

    expect(observedQuery, [('a', '1'), ('b', '2')]);
  });

  test('Should pass raw query parameters with duplicate keys', () async {
    List<(String, String)>? observedQuery;
    mockApi.mockDefaultResponse(
      onAnswer: (invocation) => observedQuery = invocation.query,
    );

    await Rhttp.get('https://example.com', queryRaw: [('a', '1'), ('a', '2')]);

    expect(observedQuery, [('a', '1'), ('a', '2')]);
  });

  test(
    'Should not allow query and raw query parameters at the same time',
    () async {
      mockApi.mockDefaultResponse();

      await expectLater(
        Rhttp.get(
          'https://example.com',
          query: {'a': '1'},
          queryRaw: [('b', '2')],
        ),
        throwsArgumentError,
      );
    },
  );
}
