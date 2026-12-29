import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// MCP (Model Context Protocol) Streamable HTTP server, minimal tool set.
/// Pure Dart so the protocol layer can be exercised without the app.
const mcpPort = 28767;

const mcpProtocolVersions = ['2025-06-18', '2025-03-26', '2024-11-05'];

class McpToolError implements Exception {
  const McpToolError(this.message);

  final String message;
}

abstract class McpBackend {
  String get token;
  String get version;
  Future<Map<String, Object?>> callTool(
    String name,
    Map<String, Object?> arguments,
  );
}

Map<String, Object?> _tool(
  String name,
  String description,
  Map<String, Object?> properties, [
  List<String> required = const [],
]) => {
  'name': name,
  'description': description,
  'inputSchema': {
    'type': 'object',
    'properties': properties,
    if (required.isNotEmpty) 'required': required,
  },
};

Map<String, Object?> _stringProp(String description) => {
  'type': 'string',
  'description': description,
};

final mcpTools = <Map<String, Object?>>[
  _tool('get_status', '运行状态、代理模式、当前订阅与流量', {}),
  _tool('list_policies', '策略组（含当前选中）与节点列表', {}),
  _tool('select_proxy', '在策略组里切换到指定节点', {
    'group': _stringProp('策略组名'),
    'proxy': _stringProp('节点名'),
  }, ['group', 'proxy']),
  _tool('test_delay', '测一个节点的延迟（毫秒，-1 超时）', {
    'proxy': _stringProp('节点名'),
  }, ['proxy']),
  _tool('list_rules', '附加规则列表，scope 为 current（当前订阅）或 global（全局）', {
    'scope': _stringProp('current 或 global，默认 current'),
  }),
  _tool(
    'add_rule',
    '新增一条附加规则，type 为 DOMAIN/DOMAIN-SUFFIX/IP-CIDR/IP-CIDR6',
    {
      'scope': _stringProp('current 或 global，默认 current'),
      'type': _stringProp('规则类型'),
      'value': _stringProp('域名或 IP 段'),
      'policy': _stringProp('策略组或节点名，DIRECT/REJECT 亦可'),
    },
    ['type', 'value', 'policy'],
  ),
  _tool('delete_rule', '删除一条附加规则，按 type+value+policy 匹配', {
    'scope': _stringProp('current 或 global，默认 current'),
    'type': _stringProp('规则类型'),
    'value': _stringProp('域名或 IP 段'),
    'policy': _stringProp('策略组或节点名'),
  }, ['type', 'value', 'policy']),
  _tool('list_connections', '当前活动连接（主机、链路、规则、流量）', {
    'limit': {'type': 'integer', 'description': '最多返回条数，默认 100'},
  }),
];

class McpServer {
  McpServer(this._backend);

  final McpBackend _backend;
  HttpServer? _server;
  InternetAddress? _address;

  bool get isRunning => _server != null;
  InternetAddress? get address => _address;

  Future<void> start(InternetAddress address) async {
    if (_server != null && _address == address) return;
    await stop();
    final server = await HttpServer.bind(address, mcpPort);
    _server = server;
    _address = address;
    server.listen((request) => unawaited(_handle(request)), onError: (_) {});
  }

  Future<void> stop() async {
    final server = _server;
    _server = null;
    _address = null;
    await server?.close(force: true);
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    response.headers
      ..set('Access-Control-Allow-Origin', '*')
      ..set(
        'Access-Control-Allow-Headers',
        'Authorization, Content-Type, Mcp-Session-Id, MCP-Protocol-Version',
      )
      ..set('Access-Control-Allow-Methods', 'POST, OPTIONS')
      ..contentType = ContentType.json;
    try {
      if (request.method == 'OPTIONS') {
        response.statusCode = HttpStatus.ok;
        await response.close();
        return;
      }
      final token = _backend.token;
      if (token.isEmpty ||
          request.headers.value('authorization') != 'Bearer $token') {
        response.statusCode = HttpStatus.unauthorized;
        response.write(json.encode({'error': 'unauthorized'}));
        await response.close();
        return;
      }
      if (request.method != 'POST') {
        response.statusCode = HttpStatus.methodNotAllowed;
        response.write(json.encode({'error': 'only POST'}));
        await response.close();
        return;
      }
      final text = await utf8.decoder.bind(request).join();
      final Object? decoded;
      try {
        decoded = json.decode(text);
      } catch (_) {
        response.write(json.encode(_rpcError(null, -32700, 'parse error')));
        await response.close();
        return;
      }
      if (decoded is List) {
        final replies = <Map<String, Object?>>[];
        for (final item in decoded) {
          final reply = await _dispatch(item);
          if (reply != null) replies.add(reply);
        }
        if (replies.isEmpty) {
          response.statusCode = HttpStatus.accepted;
        } else {
          response.write(json.encode(replies));
        }
        await response.close();
        return;
      }
      final reply = await _dispatch(decoded);
      if (reply == null) {
        response.statusCode = HttpStatus.accepted;
      } else {
        response.write(json.encode(reply));
      }
    } catch (e) {
      response.statusCode = HttpStatus.internalServerError;
      response.write(json.encode({'error': '$e'}));
    }
    await response.close();
  }

  Map<String, Object?> _rpcError(Object? id, int code, String message) => {
    'jsonrpc': '2.0',
    'id': id,
    'error': {'code': code, 'message': message},
  };

  Map<String, Object?> _rpcResult(Object? id, Object? result) => {
    'jsonrpc': '2.0',
    'id': id,
    'result': result,
  };

  Future<Map<String, Object?>?> _dispatch(Object? message) async {
    if (message is! Map) return _rpcError(null, -32600, 'invalid request');
    final id = message['id'];
    final method = '${message['method'] ?? ''}';
    final params = message['params'] is Map
        ? (message['params'] as Map).cast<String, Object?>()
        : <String, Object?>{};
    if (id == null) return null;
    switch (method) {
      case 'initialize':
        final asked = '${params['protocolVersion'] ?? ''}';
        return _rpcResult(id, {
          'protocolVersion': mcpProtocolVersions.contains(asked)
              ? asked
              : mcpProtocolVersions.first,
          'capabilities': {
            'tools': {'listChanged': false},
          },
          'serverInfo': {'name': 'FlClash', 'version': _backend.version},
        });
      case 'ping':
        return _rpcResult(id, <String, Object?>{});
      case 'tools/list':
        return _rpcResult(id, {'tools': mcpTools});
      case 'tools/call':
        return _callTool(id, params);
      default:
        return _rpcError(id, -32601, 'method not found: $method');
    }
  }

  Future<Map<String, Object?>> _callTool(
    Object? id,
    Map<String, Object?> params,
  ) async {
    final name = '${params['name'] ?? ''}';
    if (!mcpTools.any((tool) => tool['name'] == name)) {
      return _rpcError(id, -32602, 'unknown tool: $name');
    }
    final arguments = params['arguments'] is Map
        ? (params['arguments'] as Map).cast<String, Object?>()
        : <String, Object?>{};
    try {
      final result = await _backend.callTool(name, arguments);
      return _rpcResult(id, {
        'content': [
          {'type': 'text', 'text': json.encode(result)},
        ],
        'structuredContent': result,
        'isError': false,
      });
    } on McpToolError catch (e) {
      return _rpcResult(id, {
        'content': [
          {'type': 'text', 'text': e.message},
        ],
        'isError': true,
      });
    } catch (e) {
      return _rpcResult(id, {
        'content': [
          {'type': 'text', 'text': '$e'},
        ],
        'isError': true,
      });
    }
  }
}
