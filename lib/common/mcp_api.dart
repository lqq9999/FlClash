import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// MCP (Model Context Protocol) Streamable HTTP server, minimal tool set.
/// Pure Dart so the protocol layer can be exercised without the app.
const mcpPort = 28767;

const mcpProtocolVersions = ['2025-06-18', '2025-03-26', '2024-11-05'];

/// LAN addresses worth showing for MCP, best first: TUN fake-IP and
/// link-local dropped, virtual interfaces below physical ones.
List<String> rankLanAddresses(
  List<({String interface, String address})> candidates,
) {
  final scored = <({int score, int index, String address})>[];
  final seen = <String>{};
  for (var i = 0; i < candidates.length; i++) {
    final candidate = candidates[i];
    final octets = candidate.address.split('.').map(int.tryParse).toList();
    if (octets.length != 4 ||
        octets.any((o) => o == null || o < 0 || o > 255)) {
      continue;
    }
    final a = octets[0]!;
    final b = octets[1]!;
    if (a == 0 ||
        a == 127 ||
        a >= 224 ||
        (a == 198 && (b == 18 || b == 19)) ||
        (a == 169 && b == 254)) {
      continue;
    }
    if (!seen.add(candidate.address)) continue;
    final range = switch ((a, b)) {
      (192, 168) => 0,
      (10, _) => 1,
      (172, >= 16 && <= 31) => 2,
      (100, >= 64 && <= 127) => 3,
      _ => 4,
    };
    final name = candidate.interface.toLowerCase();
    final virtual = RegExp(
      r'^(tun|tap|utun|wg|ppp|docker|veth|virbr|vmnet|vbox|tailscale|clash|meta|sing|shadow|vpn)',
    ).hasMatch(name);
    final mobile = RegExp(r'^(rmnet|ccmni|pdp|wwan)').hasMatch(name);
    final physical = RegExp(r'^(wlan|wifi|eth|en\d|ap\d)').hasMatch(name);
    final penalty = virtual
        ? 10
        : mobile
        ? 5
        : physical
        ? 0
        : 2;
    scored.add((
      score: range + penalty,
      index: i,
      address: candidate.address,
    ));
  }
  scored.sort(
    (x, y) => x.score != y.score ? x.score - y.score : x.index - y.index,
  );
  return [for (final item in scored) item.address];
}

class McpToolError implements Exception {
  const McpToolError(this.message);

  final String message;
}

/// Tool outcome whose side effect runs after the HTTP response is sent.
/// Switching proxies resets every connection, including this request's
/// relay chain, so the reply must leave before the switch happens.
class McpToolOutcome {
  const McpToolOutcome(this.result, {this.afterResponse});

  final Map<String, Object?> result;
  final Future<void> Function()? afterResponse;
}

abstract class McpBackend {
  String get token;
  String get version;
  Future<Object?> callTool(String name, Map<String, Object?> arguments);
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
  _tool('refresh_profile', '刷新订阅（不填 name 刷新当前订阅）', {
    'name': _stringProp('订阅名，可选'),
  }),
  _tool(
    'set_mode',
    '切换代理模式：rule 规则 / global 全局 / direct 直连',
    {'mode': _stringProp('rule、global 或 direct')},
    ['mode'],
  ),
  _tool(
    'add_node',
    '添加额外节点：分享链接或圈X/Surge/Loon 节点行，一行一个',
    {'text': _stringProp('节点链接或节点行，可多行')},
    ['text'],
  ),
  _tool('get_logs', '最近日志，可按级别过滤', {
    'limit': {'type': 'integer', 'description': '最多返回条数，默认 100'},
    'level': _stringProp('级别过滤，如 info/warning/error，可选'),
  }),
  _tool('get_exit_geo', '查落地 IP 与地区（不填 proxy 查当前出口）', {
    'proxy': _stringProp('节点名，可选'),
  }),
  _tool('close_connections', '关闭连接（不填 ids 关全部）', {
    'ids': {
      'type': 'array',
      'items': {'type': 'integer'},
      'description': '连接 id 列表，可选',
    },
  }),
  _tool('switch_profile', '切换到指定订阅', {
    'name': _stringProp('订阅名'),
  }, ['name']),
  _tool(
    'set_vpn',
    '启动或停止 VPN',
    {
      'running': {'type': 'boolean', 'description': 'true 启动，false 停止'},
    },
    ['running'],
  ),
  _tool('test_speed', '测一个节点的真实下载速度（MB/s，耗时较长）', {
    'proxy': _stringProp('节点名'),
  }, ['proxy']),
  _tool('query_route', '查域名会走哪个策略组/节点（GEOSITE/GEOIP 规则不评估）', {
    'domain': _stringProp('域名'),
  }, ['domain']),
  _tool('backup_webdav', '立即备份到 WebDAV', {}),
  _tool('get_traffic', '流量统计（实时速率与累计）', {}),
  _tool('list_profiles', '订阅列表（不含订阅链接）', {}),
  _tool('get_node', '节点详情，密码/密钥等敏感字段打码', {
    'proxy': _stringProp('节点名'),
  }, ['proxy']),
  _tool('test_group_delay', '测一个策略组全部成员的延迟（毫秒，-1 超时）', {
    'group': _stringProp('策略组名'),
  }, ['group']),
  _tool('get_dns', '当前 DNS 配置', {}),
  _tool('get_tailscale', '内置 Tailscale 状态与设备列表（不含密钥）', {}),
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
    final deferred = <Future<void> Function()>[];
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
          final reply = await _dispatch(item, deferred);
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
      final reply = await _dispatch(decoded, deferred);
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
    for (final action in deferred) {
      unawaited(action());
    }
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

  Future<Map<String, Object?>?> _dispatch(
    Object? message,
    List<Future<void> Function()> deferred,
  ) async {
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
        return _callTool(id, params, deferred);
      default:
        return _rpcError(id, -32601, 'method not found: $method');
    }
  }

  Future<Map<String, Object?>> _callTool(
    Object? id,
    Map<String, Object?> params,
    List<Future<void> Function()> deferred,
  ) async {
    final name = '${params['name'] ?? ''}';
    if (!mcpTools.any((tool) => tool['name'] == name)) {
      return _rpcError(id, -32602, 'unknown tool: $name');
    }
    final arguments = params['arguments'] is Map
        ? (params['arguments'] as Map).cast<String, Object?>()
        : <String, Object?>{};
    try {
      final outcome = await _backend.callTool(name, arguments);
      final result = outcome is McpToolOutcome
          ? outcome.result
          : (outcome as Map).cast<String, Object?>();
      if (outcome is McpToolOutcome && outcome.afterResponse != null) {
        deferred.add(outcome.afterResponse!);
      }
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
