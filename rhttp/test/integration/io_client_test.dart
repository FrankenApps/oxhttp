import 'dart:io' as io;

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rhttp/src/client/io/io_request.dart';

import '../mocks.dart';

void main() {
  final mockRhttpClient = MockRhttpClient.createAndRegister();

  setUp(() {
    clearInteractions(mockRhttpClient);
  });

  group('response', () {
    test('Should report an uncompressed body', () async {
      mockRhttpClient.mockStreamResponse();
      final request = RhttpIoRequest(
        mockRhttpClient,
        'GET',
        Uri.parse('https://example.com'),
      );

      final response = await request.close();

      expect(
        response.compressionState,
        io.HttpClientResponseCompressionState.notCompressed,
      );
    });

    test('Should report a persistent connection by default', () async {
      mockRhttpClient.mockStreamResponse();
      final request = RhttpIoRequest(
        mockRhttpClient,
        'GET',
        Uri.parse('https://example.com'),
      );

      final response = await request.close();

      expect(response.persistentConnection, isTrue);
    });

    test('Should not report a persistent connection on close', () async {
      mockRhttpClient.mockStreamResponse(headers: [('connection', 'Close')]);
      final request = RhttpIoRequest(
        mockRhttpClient,
        'GET',
        Uri.parse('https://example.com'),
      );

      final response = await request.close();

      expect(response.persistentConnection, isFalse);
    });
  });
}
