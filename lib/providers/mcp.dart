import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/mcp_api.dart';
import 'package:fl_clash/common/rulekit_api.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/providers/rulekit.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// MCP service: same switch/token discipline as RuleKit, plus a bind
/// scope (loopback, or all interfaces so LAN/Tailscale clients reach it).
class McpService {
  McpService._();

  static McpServer? _server;

  static bool get isRunning => _server?.isRunning ?? false;

  static Future<String?> sync(ProviderContainer container) async {
    await ModStore.ensureLoaded();
    if (!ModStore.mcpEnabled) {
      await _server?.stop();
      _server = null;
      return null;
    }
    if (ModStore.mcpToken.isEmpty) {
      await ModStore.setMcpToken(generateRandomSecret(32));
    }
    _server ??= McpServer(_McpBackend(container));
    try {
      await _server!.start(
        ModStore.mcpLan
            ? InternetAddress.anyIPv4
            : InternetAddress.loopbackIPv4,
      );
      return null;
    } catch (e) {
      return 'MCP 服务启动失败（端口 $mcpPort 可能被占用）：$e';
    }
  }

  /// Non-loopback IPv4 addresses of this device, for the settings page.
  static Future<List<String>> lanAddresses() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      return [
        for (final interface in interfaces)
          for (final address in interface.addresses) address.address,
      ];
    } catch (_) {
      return const [];
    }
  }
}

class _McpBackend implements McpBackend {
  _McpBackend(this._container) : _rules = ruleKitBackend(_container);

  final ProviderContainer _container;
  final RuleKitBackend _rules;

  @override
  String get token => ModStore.mcpToken;

  @override
  String get version => globalState.packageInfo.version;

  String _arg(Map<String, Object?> args, String key) =>
      '${args[key] ?? ''}'.trim();

  String _scope(Map<String, Object?> args) {
    final scope = _arg(args, 'scope');
    if (scope.isEmpty || scope == 'current') return 'current';
    if (scope == 'global') return 'global';
    throw const McpToolError('scope 只能是 current 或 global');
  }

  @override
  Future<Map<String, Object?>> callTool(
    String name,
    Map<String, Object?> arguments,
  ) async {
    try {
      return switch (name) {
        'get_status' => _status(),
        'list_policies' => await _policies(),
        'select_proxy' => await _select(arguments),
        'test_delay' => await _testDelay(arguments),
        'list_rules' => await _listRules(arguments),
        'add_rule' => await _addRule(arguments),
        'delete_rule' => await _deleteRule(arguments),
        'list_connections' => _connections(arguments),
        _ => throw McpToolError('unknown tool: $name'),
      };
    } on RuleKitError catch (e) {
      throw McpToolError(e.message);
    }
  }

  Map<String, Object?> _status() {
    final profile = _container.read(currentProfileProvider);
    final total = _container.read(totalTrafficProvider);
    final samples = _container.read(trafficsProvider);
    final latest = samples.list.lastOrNull;
    return {
      'running': _container.read(isStartProvider),
      'mode': _container.read(patchClashConfigProvider).mode.name,
      'version': version,
      'currentProfile': profile == null
          ? null
          : {'id': '${profile.id}', 'name': profile.realLabel},
      'connections': _container.read(connectionBookProvider).count,
      'traffic': {
        'uploadPerSecond': latest?.up ?? 0,
        'downloadPerSecond': latest?.down ?? 0,
        'totalUpload': total.up,
        'totalDownload': total.down,
      },
    };
  }

  Future<Map<String, Object?>> _policies() async {
    final policies = await _rules.policies();
    final groups = _container.read(groupsProvider);
    final nowByName = {for (final group in groups) group.name: group.now};
    final membersByName = {
      for (final group in groups)
        group.name: [for (final proxy in group.all) proxy.name],
    };
    return {
      'groups': [
        for (final group in policies.groups)
          {
            'name': group.name,
            'now': nowByName[group.name] ?? group.sub,
            'members': membersByName[group.name] ?? const <String>[],
          },
      ],
      'nodes': [
        for (final node in policies.nodes)
          {'name': node.name, 'type': node.sub},
      ],
    };
  }

  Future<Map<String, Object?>> _select(Map<String, Object?> args) async {
    final groupName = _arg(args, 'group');
    final proxyName = _arg(args, 'proxy');
    final group = _container.read(groupsProvider).getGroup(groupName);
    if (group == null) throw McpToolError('策略组不存在或内核未运行：$groupName');
    if (!group.all.any((proxy) => proxy.name == proxyName)) {
      throw McpToolError('策略组 $groupName 里没有节点：$proxyName');
    }
    await _container
        .read(proxiesActionProvider.notifier)
        .changeProxy(groupName: groupName, proxyName: proxyName);
    return {'ok': true, 'group': groupName, 'now': proxyName};
  }

  Future<Map<String, Object?>> _testDelay(Map<String, Object?> args) async {
    final proxyName = _arg(args, 'proxy');
    if (proxyName.isEmpty) throw const McpToolError('proxy 不能为空');
    final url = _container.read(realTestUrlProvider());
    final timeout = _container.read(appSettingProvider).delayTestTimeout;
    final result = await _container
        .read(coreHandlerProvider)
        .api
        .testDelay(proxyName, url: url, timeout: timeout);
    return {'proxy': proxyName, 'delayMs': result.value, 'url': url};
  }

  Future<Map<String, Object?>> _listRules(Map<String, Object?> args) async {
    final scope = _scope(args);
    final rules = await _rules.readRules(scope);
    return {
      'scope': scope,
      'rules': [for (final rule in rules) rule.toJson()],
    };
  }

  RuleKitRule _ruleOf(Map<String, Object?> args) {
    final rule = RuleKitRule(
      type: _arg(args, 'type').toUpperCase(),
      value: _arg(args, 'value'),
      policy: _arg(args, 'policy'),
    );
    final error = ruleKitRuleError(rule);
    if (error != null) throw McpToolError(error);
    return rule;
  }

  Future<Map<String, Object?>> _addRule(Map<String, Object?> args) async {
    final scope = _scope(args);
    final rule = _ruleOf(args);
    final rules = await _rules.readRules(scope);
    final exists = rules.any(
      (item) =>
          item.type == rule.type &&
          item.value == rule.value &&
          item.policy == rule.policy,
    );
    if (!exists) {
      await _rules.writeRules(scope, [...rules, rule]);
    }
    return {'ok': true, 'scope': scope, 'added': !exists, 'rule': rule.toJson()};
  }

  Future<Map<String, Object?>> _deleteRule(Map<String, Object?> args) async {
    final scope = _scope(args);
    final rule = _ruleOf(args);
    final rules = await _rules.readRules(scope);
    final kept = [
      for (final item in rules)
        if (!(item.type == rule.type &&
            item.value == rule.value &&
            item.policy == rule.policy))
          item,
    ];
    if (kept.length == rules.length) {
      throw const McpToolError('没有这条规则');
    }
    await _rules.writeRules(scope, kept);
    return {'ok': true, 'scope': scope, 'deleted': rule.toJson()};
  }

  Map<String, Object?> _connections(Map<String, Object?> args) {
    final rawLimit = args['limit'];
    final limit = rawLimit is num ? rawLimit.toInt().clamp(1, 500) : 100;
    final trackers = _container.read(connectionBookProvider).read().trackers;
    return {
      'count': trackers.length,
      'connections': [
        for (final tracker in trackers.take(limit))
          {
            'host': tracker.title,
            'network': tracker.metadata.network,
            'destinationPort': tracker.metadata.destinationPort,
            'chains': tracker.chains,
            'rule': tracker.ruleText,
            'upload': tracker.upload,
            'download': tracker.download,
            'start': tracker.start.toIso8601String(),
          },
      ],
    };
  }
}
