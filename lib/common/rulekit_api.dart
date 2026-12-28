import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// RuleKit extension local API (see the extension's API.md). Pure Dart so
/// the HTTP layer and rule merging can be exercised without the app.
const ruleKitPort = 28766;

const ruleKitRuleTypes = {'DOMAIN', 'DOMAIN-SUFFIX', 'IP-CIDR', 'IP-CIDR6'};

class RuleKitRule {
  const RuleKitRule({
    required this.type,
    required this.value,
    required this.policy,
    this.extra = const [],
  });

  final String type;
  final String value;
  final String policy;
  final List<String> extra;

  Map<String, Object?> toJson() => {
    'type': type,
    'value': value,
    'policy': policy,
    'extra': extra,
  };
}

class RuleKitError implements Exception {
  const RuleKitError(this.status, this.message);

  final int status;
  final String message;
}

typedef RuleKitProfile = ({String id, String name});
typedef RuleKitPolicy = ({String name, String sub});

abstract class RuleKitBackend {
  String get token;
  String get version;
  RuleKitProfile? get currentProfile;
  Future<({List<RuleKitPolicy> groups, List<RuleKitPolicy> nodes})>
  policies();
  Future<List<RuleKitRule>> readRules(String scope);
  Future<void> writeRules(String scope, List<RuleKitRule> rules);
}

/// Replaces the recognized entries of [existing] with [replacement] in
/// place: slot order is kept, surplus new entries land right after the
/// last recognized slot, and unrecognized entries never move or vanish.
List<T> mergeRuleKitRules<T>({
  required List<T> existing,
  required bool Function(T item) isRecognized,
  required List<T> replacement,
}) {
  final result = <T>[];
  var next = 0;
  var lastSlot = -1;
  for (final item in existing) {
    if (!isRecognized(item)) {
      result.add(item);
      continue;
    }
    if (next < replacement.length) {
      result.add(replacement[next++]);
      lastSlot = result.length - 1;
    }
  }
  if (next < replacement.length) {
    result.insertAll(
      lastSlot == -1 ? result.length : lastSlot + 1,
      replacement.sublist(next),
    );
  }
  return result;
}

String? ruleKitRuleError(RuleKitRule rule) {
  if (!ruleKitRuleTypes.contains(rule.type)) {
    return '不支持的规则类型：${rule.type}';
  }
  if (rule.value.trim().isEmpty) return '规则内容不能为空';
  if (rule.policy.trim().isEmpty) return '规则策略不能为空';
  for (final extra in rule.extra) {
    if (extra != 'no-resolve' && extra != 'src') {
      return '不支持的规则参数：$extra';
    }
  }
  final value = rule.value.trim();
  switch (rule.type) {
    case 'DOMAIN':
    case 'DOMAIN-SUFFIX':
      if (value.contains(RegExp(r'[\s,/]'))) return '域名不合法：$value';
    case 'IP-CIDR':
    case 'IP-CIDR6':
      final parts = value.split('/');
      final address = InternetAddress.tryParse(parts.first);
      final prefix = parts.length == 2 ? int.tryParse(parts[1]) : null;
      final wantV6 = rule.type == 'IP-CIDR6';
      if (address == null ||
          (address.type == InternetAddressType.IPv6) != wantV6 ||
          prefix == null ||
          prefix < 0 ||
          prefix > (wantV6 ? 128 : 32)) {
        return 'IP 段不合法：$value';
      }
  }
  return null;
}

class RuleKitServer {
  RuleKitServer(this._backend);

  final RuleKitBackend _backend;
  HttpServer? _server;

  bool get isRunning => _server != null;

  Future<void> start() async {
    if (_server != null) return;
    final server = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      ruleKitPort,
    );
    _server = server;
    server.listen(
      (request) => unawaited(_handle(request)),
      onError: (_) {},
    );
  }

  Future<void> stop() async {
    final server = _server;
    _server = null;
    await server?.close(force: true);
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    response.headers
      ..set('Access-Control-Allow-Origin', '*')
      ..set('Access-Control-Allow-Headers', 'Authorization, Content-Type')
      ..set('Access-Control-Allow-Methods', 'GET, PUT, OPTIONS')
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
        throw const RuleKitError(401, 'unauthorized');
      }
      final path = request.uri.path;
      final Object body = switch ((request.method, path)) {
        ('GET', '/api/v1/ping') => _ping(),
        ('GET', '/api/v1/policies') => await _policies(),
        ('GET', '/api/v1/rules') => await _readRules(request),
        ('PUT', '/api/v1/rules') => await _writeRules(request),
        _ => throw const RuleKitError(404, '接口不存在'),
      };
      response.write(json.encode(body));
    } on RuleKitError catch (e) {
      response.statusCode = e.status;
      response.write(json.encode({'error': e.message}));
    } catch (e) {
      response.statusCode = HttpStatus.internalServerError;
      response.write(json.encode({'error': '$e'}));
    }
    await response.close();
  }

  Map<String, Object?> _profileJson(RuleKitProfile? profile) =>
      profile == null
      ? const {}
      : {'id': profile.id, 'name': profile.name};

  Map<String, Object?> _ping() => {
    'ok': true,
    'app': 'FlClash',
    'version': _backend.version,
    'currentProfile': _backend.currentProfile == null
        ? null
        : _profileJson(_backend.currentProfile),
  };

  Future<Map<String, Object?>> _policies() async {
    final policies = await _backend.policies();
    List<Map<String, Object?>> items(List<RuleKitPolicy> list) => [
      for (final item in list) {'name': item.name, 'sub': item.sub},
    ];
    return {
      'currentProfile': _backend.currentProfile == null
          ? null
          : _profileJson(_backend.currentProfile),
      'groups': items(policies.groups),
      'nodes': items(policies.nodes),
    };
  }

  String _scopeOf(Object? scope) {
    if (scope == 'current' || scope == 'global') return scope as String;
    throw const RuleKitError(400, 'scope 只能是 current 或 global');
  }

  Future<Map<String, Object?>> _readRules(HttpRequest request) async {
    final scope = _scopeOf(request.uri.queryParameters['scope']);
    final rules = await _backend.readRules(scope);
    return {
      'scope': scope,
      'profile': _backend.currentProfile == null
          ? null
          : _profileJson(_backend.currentProfile),
      'rules': [for (final rule in rules) rule.toJson()],
    };
  }

  Future<Map<String, Object?>> _writeRules(HttpRequest request) async {
    final text = await utf8.decoder.bind(request).join();
    final Object? decoded;
    try {
      decoded = json.decode(text);
    } catch (_) {
      throw const RuleKitError(400, '请求不是合法 JSON');
    }
    if (decoded is! Map) throw const RuleKitError(400, '请求格式不对');
    final scope = _scopeOf(decoded['scope']);
    final rawRules = decoded['rules'];
    if (rawRules is! List) throw const RuleKitError(400, 'rules 必须是数组');
    final rules = <RuleKitRule>[];
    for (final raw in rawRules) {
      if (raw is! Map) throw const RuleKitError(400, '规则格式不对');
      final rule = RuleKitRule(
        type: '${raw['type'] ?? ''}'.trim().toUpperCase(),
        value: '${raw['value'] ?? ''}'.trim(),
        policy: '${raw['policy'] ?? ''}'.trim(),
        extra: [
          if (raw['extra'] is List)
            for (final item in raw['extra'] as List) '$item'.trim(),
        ],
      );
      final error = ruleKitRuleError(rule);
      if (error != null) throw RuleKitError(400, error);
      rules.add(rule);
    }
    await _backend.writeRules(scope, rules);
    return {'ok': true, 'scope': scope, 'count': rules.length};
  }
}
