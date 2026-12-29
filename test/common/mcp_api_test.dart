import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/mcp_api.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeBackend implements McpBackend {
  @override
  String get token => 'test-token';

  @override
  String get version => '0.9.7';

  @override
  Future<Map<String, Object?>> callTool(
    String name,
    Map<String, Object?> arguments,
  ) async => {'tool': name, 'arguments': arguments};
}

void main() {
  group('McpServer', () {
    late McpServer server;
    late HttpClient client;

    setUp(() async {
      server = McpServer(_FakeBackend());
      await server.start(InternetAddress.loopbackIPv4);
      client = HttpClient();
    });

    tearDown(() async {
      client.close(force: true);
      await server.stop();
    });

    Future<(int, Object?)> post(Object? body, {bool auth = true}) async {
      final request = await client.post('127.0.0.1', mcpPort, '/mcp');
      if (auth) {
        request.headers.set('authorization', 'Bearer test-token');
      }
      request.headers.contentType = ContentType.json;
      request.write(json.encode(body));
      final response = await request.close();
      final text = await utf8.decoder.bind(response).join();
      return (response.statusCode, text.isEmpty ? null : json.decode(text));
    }

    test('rejects requests without the token', () async {
      final (status, _) = await post({
        'jsonrpc': '2.0',
        'id': 1,
        'method': 'ping',
      }, auth: false);
      expect(status, 401);
    });

    test('initialize negotiates the protocol version', () async {
      final (_, body) = await post({
        'jsonrpc': '2.0',
        'id': 1,
        'method': 'initialize',
        'params': {'protocolVersion': '2025-03-26'},
      });
      final result = (body as Map)['result'] as Map;
      expect(result['protocolVersion'], '2025-03-26');
      expect((result['serverInfo'] as Map)['name'], 'FlClash');
    });

    test('tools/list and tools/call round trip', () async {
      final (_, listBody) = await post({
        'jsonrpc': '2.0',
        'id': 2,
        'method': 'tools/list',
      });
      final tools = ((listBody as Map)['result'] as Map)['tools'] as List;
      expect(tools.length, mcpTools.length);
      final (_, callBody) = await post({
        'jsonrpc': '2.0',
        'id': 3,
        'method': 'tools/call',
        'params': {
          'name': 'get_status',
          'arguments': <String, Object?>{},
        },
      });
      final result = (callBody as Map)['result'] as Map;
      expect(result['isError'], false);
      expect((result['structuredContent'] as Map)['tool'], 'get_status');
    });

    test('notifications get 202 and unknown methods error', () async {
      final (status, _) = await post({
        'jsonrpc': '2.0',
        'method': 'notifications/initialized',
      });
      expect(status, 202);
      final (_, body) = await post({
        'jsonrpc': '2.0',
        'id': 4,
        'method': 'resources/list',
      });
      expect(((body as Map)['error'] as Map)['code'], -32601);
    });
  });
}
