import 'package:oxhttp/oxhttp.dart';
import 'package:oxhttp/src/rust/api/client.dart' as rust_client;
import 'package:oxhttp/src/rust/frb_generated.dart';
import 'package:test/test.dart';

import '../mocks.dart';

void main() {
  late MockRustLibApi mockApi;

  const settings = ClientSettings(userAgent: 'agent');

  setUpAll(() async {
    mockApi = MockRustLibApi.createAndRegister();

    RustLib.initMock(api: mockApi);
  });

  test('Should pass the settings with a request without a client', () async {
    rust_client.ClientSettings? observedSettings;
    mockApi.mockDefaultResponse(
      onAnswer: (invocation) => observedSettings = invocation.settings,
    );

    await OxHttp.get('https://example.com', settings: settings);

    expect(observedSettings?.userAgent, 'agent');
  });

  test(
    'Should not pass the settings again with a request of a client',
    () async {
      mockApi.mockCreateClient();
      final observedSettings = <rust_client.ClientSettings?>[];
      mockApi.mockDefaultResponse(
        onAnswer: (invocation) => observedSettings.add(invocation.settings),
      );
      final client = await OxHttpClient.create(settings: settings);

      await client.get('https://example.com');

      expect(observedSettings, [null]);
    },
  );
}
