import 'dart:async';
import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/mcp_api.dart';
import 'package:fl_clash/common/rulekit_api.dart';
import 'package:fl_clash/core/core.dart' show MeshMcpHttps, MeshPeer;
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/plugins/app.dart' show readDeviceName;
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/providers/rulekit.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// MCP service: same switch/token discipline as RuleKit, plus a bind
/// scope (loopback, or all interfaces so LAN/Tailscale clients reach it).
class McpService {
  McpService._();

  static McpServer? _server;
  static MeshMcpHttps? _https;
  static String? _httpsError;

  /// Fires when the MCP switch changes, so the log feed can follow it:
  /// get_logs must see kernel logs while MCP is on, even when the
  /// log-capture setting is off.
  static final changes = StreamController<void>.broadcast();

  static bool get isRunning => _server?.isRunning ?? false;
  static MeshMcpHttps? get https => _https;
  static String? get httpsError => _httpsError;

  static Future<String?> _syncHttps(ProviderContainer container) async {
    final wanted = ModStore.mcpEnabled && ModStore.mcpHttps;
    try {
      _https = await container
          .read(coreHandlerProvider)
          .api
          .setTailnetMcpHttps(wanted);
      _httpsError = null;
      return null;
    } catch (e) {
      _httpsError = '$e';
      return wanted ? 'MCP HTTPS 接入失败（需先连上 Tailscale）：$e' : null;
    }
  }

  static Future<String?> sync(ProviderContainer container) async {
    await ModStore.ensureLoaded();
    changes.add(null);
    if (!ModStore.mcpEnabled) {
      await _server?.stop();
      _server = null;
      await _syncHttps(container);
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
      return await _syncHttps(container);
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
      return rankLanAddresses([
        for (final interface in interfaces)
          for (final address in interface.addresses)
            (interface: interface.name, address: address.address),
      ]);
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
  Future<Object?> callTool(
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
        'refresh_profile' => _refreshProfile(arguments),
        'set_mode' => _setMode(arguments),
        'add_node' => _addNode(arguments),
        'get_logs' => _logs(arguments),
        'get_exit_geo' => await _exitGeo(arguments),
        'close_connections' => _closeConnections(arguments),
        'switch_profile' => _switchProfile(arguments),
        'set_vpn' => _setVpn(arguments),
        'test_speed' => await _testSpeed(arguments),
        'query_route' => await _queryRoute(arguments),
        'backup_webdav' => _backupWebdav(),
        'get_traffic' => _traffic(),
        'list_profiles' => _listProfiles(),
        'get_node' => await _getNode(arguments),
        'test_group_delay' => await _testGroupDelay(arguments),
        'get_dns' => _getDns(),
        'get_tailscale' => await _getTailscale(),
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

  Future<McpToolOutcome> _select(Map<String, Object?> args) async {
    final groupName = _arg(args, 'group');
    final proxyName = _arg(args, 'proxy');
    final group = _container.read(groupsProvider).getGroup(groupName);
    if (group == null) throw McpToolError('策略组不存在或内核未运行：$groupName');
    if (!group.all.any((proxy) => proxy.name == proxyName)) {
      throw McpToolError('策略组 $groupName 里没有节点：$proxyName');
    }
    return McpToolOutcome(
      {'ok': true, 'group': groupName, 'now': proxyName},
      afterResponse: () async {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        await _container
            .read(proxiesActionProvider.notifier)
            .changeProxy(groupName: groupName, proxyName: proxyName);
      },
    );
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

  Future<McpToolOutcome> _addRule(Map<String, Object?> args) async {
    final scope = _scope(args);
    final rule = _ruleOf(args);
    final rules = await _rules.readRules(scope);
    final exists = rules.any(
      (item) =>
          item.type == rule.type &&
          item.value == rule.value &&
          item.policy == rule.policy,
    );
    return McpToolOutcome(
      {'ok': true, 'scope': scope, 'added': !exists, 'rule': rule.toJson()},
      afterResponse: exists
          ? null
          : () => _deferred(() => _rules.writeRules(scope, [...rules, rule])),
    );
  }

  Future<McpToolOutcome> _deleteRule(Map<String, Object?> args) async {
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
    return McpToolOutcome({
      'ok': true,
      'scope': scope,
      'deleted': rule.toJson(),
    }, afterResponse: () => _deferred(() => _rules.writeRules(scope, kept)));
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

  /// Write tools reply first: applying changes resets connections,
  /// which would cut this request's relay chain before the reply lands.
  Future<void> _deferred(Future<void> Function() action) async {
    await Future<void>.delayed(const Duration(milliseconds: 500));
    try {
      await action();
    } catch (_) {}
  }

  McpToolOutcome _refreshProfile(Map<String, Object?> args) {
    final name = _arg(args, 'name');
    final profiles = _container.read(profilesProvider);
    final profile = name.isEmpty
        ? _container.read(currentProfileProvider)
        : profiles.where((item) => item.realLabel == name).firstOrNull;
    if (profile == null) {
      throw McpToolError(name.isEmpty ? '没有当前订阅' : '订阅不存在：$name');
    }
    if (profile.url.isEmpty) {
      throw McpToolError('「${profile.realLabel}」不是链接订阅，刷不了');
    }
    return McpToolOutcome(
      {'ok': true, 'refreshing': profile.realLabel},
      afterResponse: () => _deferred(
        () => _container
            .read(profilesActionProvider.notifier)
            .updateProfile(profile),
      ),
    );
  }

  McpToolOutcome _setMode(Map<String, Object?> args) {
    final raw = _arg(args, 'mode').toLowerCase();
    final mode = switch (raw) {
      'rule' || '规则' => Mode.rule,
      'global' || '全局' => Mode.global,
      'direct' || '直连' => Mode.direct,
      _ => throw const McpToolError('mode 只能是 rule/global/direct'),
    };
    return McpToolOutcome(
      {'ok': true, 'mode': mode.name},
      afterResponse: () => _deferred(() async {
        _container.read(setupActionProvider.notifier).changeMode(mode);
      }),
    );
  }

  McpToolOutcome _addNode(Map<String, Object?> args) {
    final text = _arg(args, 'text');
    if (text.isEmpty) throw const McpToolError('text 不能为空');
    final extracted = extractNodes(text);
    final count = extracted.links.length + extracted.proxies.length;
    if (count == 0) {
      throw const McpToolError('读不出节点，只认节点链接、圈X/Surge/Loon 格式的节点行');
    }
    final lines = [
      for (final line in text.split('\n'))
        if (line.trim().isNotEmpty) line.trim(),
    ];
    return McpToolOutcome(
      {'ok': true, 'accepted': count},
      afterResponse: () => _deferred(() async {
        await _container
            .read(profilesActionProvider.notifier)
            .addLocalNodes(lines);
      }),
    );
  }

  Map<String, Object?> _logs(Map<String, Object?> args) {
    final rawLimit = args['limit'];
    final limit = rawLimit is num ? rawLimit.toInt().clamp(1, 500) : 100;
    final level = _arg(args, 'level').toLowerCase();
    final all = _container.read(logsProvider).list;
    final filtered = [
      for (final log in all)
        if (level.isEmpty || log.logLevel.name == level) log,
    ];
    final tail = filtered.length <= limit
        ? filtered
        : filtered.sublist(filtered.length - limit);
    return {
      'count': tail.length,
      'logs': [
        for (final log in tail)
          {
            'time': log.dateTime,
            'level': log.logLevel.name,
            'payload': log.payload,
          },
      ],
    };
  }

  Future<Map<String, Object?>> _exitGeo(Map<String, Object?> args) async {
    if (_container.read(coreStatusProvider) != CoreStatus.connected) {
      throw const McpToolError('内核未运行，先开 VPN 再查落地');
    }
    final proxyName = _arg(args, 'proxy');
    if (proxyName.isEmpty) {
      final port = _container.read(patchClashConfigProvider).mixedPort;
      final result = await fetchExitGeo(port, isCancelled: () => false);
      final geo = result.geo;
      if (geo == null) throw McpToolError('查询失败：${result.failure}');
      return {'proxy': null, ...geo.toJson()};
    }
    if (ModStore.speedTestRunning) {
      throw const McpToolError('测速或查落地进行中，稍等一下');
    }
    final profileId = _container.read(currentProfileIdProvider);
    ModStore.speedTestRunning = true;
    var injected = false;
    try {
      final port = await freeLoopbackPort();
      ModStore.speedTestListeners = [
        {
          'name': 'mod-geo-0',
          'type': 'mixed',
          'listen': '127.0.0.1',
          'port': port,
          'proxy': proxyName,
        },
      ];
      injected = true;
      final applied = await _container
          .read(setupActionProvider.notifier)
          .applyProfile(silence: true, force: true);
      if (!applied) throw const McpToolError('查询端口注入失败，配置已恢复');
      final result = await fetchExitGeo(
        port,
        isCancelled: () =>
            _container.read(currentProfileIdProvider) != profileId,
      );
      final geo = result.geo;
      if (geo == null) {
        throw McpToolError('查询失败：${result.failure ?? '订阅已切换'}');
      }
      if (profileId != null) {
        await ModStore.recordExitGeo(profileId, proxyName, geo);
      }
      return {'proxy': proxyName, ...geo.toJson()};
    } finally {
      ModStore.speedTestListeners = const [];
      ModStore.speedTestRunning = false;
      if (injected) {
        try {
          await _container
              .read(setupActionProvider.notifier)
              .applyProfile(silence: true, force: true);
        } catch (_) {}
      }
    }
  }

  McpToolOutcome _closeConnections(Map<String, Object?> args) {
    final rawIds = args['ids'];
    final ids = rawIds is List
        ? [
            for (final id in rawIds)
              if (id is num) id.toInt(),
          ]
        : null;
    final count = ids?.length ?? _container.read(connectionBookProvider).count;
    return McpToolOutcome(
      {'ok': true, 'closing': count},
      afterResponse: () => _deferred(
        () =>
            _container.read(coreHandlerProvider).api.closeConnections(ids: ids),
      ),
    );
  }

  McpToolOutcome _switchProfile(Map<String, Object?> args) {
    final name = _arg(args, 'name');
    final profile = _container
        .read(profilesProvider)
        .where((item) => item.realLabel == name)
        .firstOrNull;
    if (profile == null) throw McpToolError('订阅不存在：$name');
    return McpToolOutcome(
      {'ok': true, 'profile': name},
      afterResponse: () => _deferred(() async {
        _container.read(currentProfileIdProvider.notifier).value = profile.id;
      }),
    );
  }

  McpToolOutcome _setVpn(Map<String, Object?> args) {
    final running = args['running'];
    if (running is! bool) {
      throw const McpToolError('running 只能是 true 或 false');
    }
    return McpToolOutcome(
      {'ok': true, 'running': running},
      afterResponse: () => _deferred(
        () => _container
            .read(setupActionProvider.notifier)
            .setRunning(running),
      ),
    );
  }

  Future<Map<String, Object?>> _testSpeed(Map<String, Object?> args) async {
    if (_container.read(coreStatusProvider) != CoreStatus.connected) {
      throw const McpToolError('内核未运行，先开 VPN 再测速');
    }
    final proxyName = _arg(args, 'proxy');
    if (proxyName.isEmpty) throw const McpToolError('proxy 不能为空');
    if (ModStore.speedTestRunning) {
      throw const McpToolError('测速或查落地进行中，稍等一下');
    }
    final profileId = _container.read(currentProfileIdProvider);
    final seconds = ModStore.speedTestSeconds(profileId);
    final source = speedTestSourceById(ModStore.speedTestSourceId);
    ModStore.speedTestRunning = true;
    var injected = false;
    try {
      final port = await freeLoopbackPort();
      ModStore.speedTestListeners = [
        {
          'name': 'mod-speedtest-0',
          'type': 'mixed',
          'listen': '127.0.0.1',
          'port': port,
          'proxy': proxyName,
        },
      ];
      injected = true;
      final applied = await _container
          .read(setupActionProvider.notifier)
          .applyProfile(silence: true, force: true)
          .timeout(const Duration(seconds: 20), onTimeout: () => false);
      if (!applied) throw const McpToolError('测速端口注入失败，配置已恢复');
      bool cancelled() =>
          _container.read(currentProfileIdProvider) != profileId;
      var result = await downloadSpeedMbps(
        port,
        url: source.url,
        timeout: Duration(seconds: seconds),
        isCancelled: cancelled,
      );
      var usedSource = source;
      if (result.mbps == null && result.failure != null && !cancelled()) {
        usedSource = speedTestFallbackSource(source);
        final retried = await downloadSpeedMbps(
          port,
          url: usedSource.url,
          timeout: Duration(seconds: seconds),
          isCancelled: cancelled,
        );
        if (retried.mbps != null) result = retried;
      }
      final mbps = result.mbps;
      await ModStore.recordSpeed(
        profileId,
        proxyName,
        mbps == null ? 0 : double.parse(mbps.toStringAsFixed(1)),
      );
      _container.read(speedVersionProvider.notifier).bump();
      if (mbps == null) {
        throw McpToolError('测速失败：${result.failure ?? '未知原因'}');
      }
      return {
        'proxy': proxyName,
        'mbps': double.parse(mbps.toStringAsFixed(1)),
        'source': usedSource.name,
        'seconds': seconds,
      };
    } finally {
      ModStore.speedTestListeners = const [];
      ModStore.speedTestRunning = false;
      if (injected) {
        try {
          await _container
              .read(setupActionProvider.notifier)
              .applyProfile(silence: true, force: true)
              .timeout(const Duration(seconds: 20), onTimeout: () => false);
        } catch (_) {}
      }
    }
  }

  Future<Map<String, Object?>> _queryRoute(
    Map<String, Object?> args,
  ) async {
    final domain = _arg(args, 'domain').toLowerCase();
    if (domain.isEmpty) throw const McpToolError('domain 不能为空');
    final mode = _container.read(patchClashConfigProvider).mode;
    if (mode != Mode.rule) {
      return {'domain': domain, 'mode': mode.name, 'policy': mode.name};
    }
    final added = [
      ...await _rules.readRules('current'),
      ...await _rules.readRules('global'),
    ];
    final profileId = _container.read(currentProfileIdProvider);
    final preview = profileId == null
        ? null
        : await _container.read(sourcePreviewProvider(profileId).future);
    final lines = [
      for (final rule in added) '${rule.type},${rule.value},${rule.policy}',
      ...?preview?.matchRules,
    ];
    for (final line in lines) {
      final parts = line.split(',');
      if (parts.length < 2) continue;
      final type = parts[0].trim().toUpperCase();
      final matched = switch (type) {
        'MATCH' => true,
        'DOMAIN' => parts[1].trim().toLowerCase() == domain,
        'DOMAIN-SUFFIX' =>
          domain == parts[1].trim().toLowerCase() ||
              domain.endsWith('.${parts[1].trim().toLowerCase()}'),
        'DOMAIN-KEYWORD' => domain.contains(parts[1].trim().toLowerCase()),
        _ => false,
      };
      if (!matched) continue;
      final policy = (type == 'MATCH' ? parts[1] : parts[2]).trim();
      final group = _container.read(groupsProvider).getGroup(policy);
      return {
        'domain': domain,
        'rule': line,
        'policy': policy,
        'now': group?.now,
      };
    }
    return {'domain': domain, 'rule': null, 'policy': null, 'now': null};
  }

  McpToolOutcome _backupWebdav() {
    final dav = _container.read(davSettingProvider);
    if (dav == null) throw const McpToolError('WebDAV 没配置，先在备份设置里填');
    return McpToolOutcome(
      {'ok': true, 'backingUp': true},
      afterResponse: () => _deferred(() async {
        final ok = await _container
            .read(backupActionProvider.notifier)
            .backup((archivePath) async {
              await DAVClient(dav).uploadWithRotation(
                archivePath,
                deviceName: await readDeviceName(),
              );
              return true;
            });
        if (ok) {
          await ModStore.setWebDavLastBackupAt(
            DateTime.now().millisecondsSinceEpoch,
          );
        }
      }),
    );
  }

  Map<String, Object?> _traffic() {
    final total = _container.read(totalTrafficProvider);
    final samples = _container.read(trafficsProvider);
    final latest = samples.list.lastOrNull;
    return {
      'uploadPerSecond': latest?.up ?? 0,
      'downloadPerSecond': latest?.down ?? 0,
      'totalUpload': total.up,
      'totalDownload': total.down,
      'connections': _container.read(connectionBookProvider).count,
    };
  }
  Map<String, Object?> _listProfiles() {
    final currentId = _container.read(currentProfileIdProvider);
    return {
      'profiles': [
        for (final profile in _container.read(profilesProvider))
          {
            'id': '${profile.id}',
            'name': profile.realLabel,
            'type': profile.type.name,
            'current': profile.id == currentId,
            'hasUrl': profile.url.isNotEmpty,
            'autoUpdate': profile.autoUpdate,
            'lastUpdate': profile.lastUpdateDate?.toIso8601String(),
            if (profile.subscriptionInfo case final info?)
              'subscription': {
                'upload': info.upload,
                'download': info.download,
                'total': info.total,
                'expire': info.expireDate?.toIso8601String(),
              },
          },
      ],
    };
  }

  static const _sensitiveKeys = {
    'password',
    'uuid',
    'private-key',
    'pre-shared-key',
    'auth-key',
    'token',
    'secret',
    'psk',
  };

  Object? _masked(String key, Object? value) {
    final lower = key.toLowerCase();
    if (_sensitiveKeys.contains(lower) ||
        lower.endsWith('password') ||
        lower.endsWith('private-key')) {
      return '••••••';
    }
    if (value is Map) {
      return {
        for (final entry in value.entries)
          '${entry.key}': _masked('${entry.key}', entry.value),
      };
    }
    if (value is List) {
      return [for (final item in value) _masked(key, item)];
    }
    return value;
  }

  Future<Map<String, Object?>> _getNode(Map<String, Object?> args) async {
    final proxyName = _arg(args, 'proxy');
    if (proxyName.isEmpty) throw const McpToolError('proxy 不能为空');
    final definition = await _container
        .read(coreHandlerProvider)
        .api
        .proxyDefinition(proxyName);
    if (definition == null) {
      throw McpToolError('内核里没有这个节点（或内核未运行）：$proxyName');
    }
    return {'proxy': proxyName, 'definition': _masked('', definition)};
  }

  Future<Map<String, Object?>> _testGroupDelay(
    Map<String, Object?> args,
  ) async {
    final groupName = _arg(args, 'group');
    final group = _container.read(groupsProvider).getGroup(groupName);
    if (group == null) throw McpToolError('策略组不存在或内核未运行：$groupName');
    final url = group.testUrl?.isNotEmpty == true
        ? group.testUrl!
        : _container.read(realTestUrlProvider());
    await _container
        .read(proxiesActionProvider.notifier)
        .delayTest(group.all, url);
    final delays = _container.read(delayDataSourceProvider)[url] ?? const {};
    return {
      'group': groupName,
      'now': group.now,
      'url': url,
      'results': [
        for (final proxy in group.all)
          {'proxy': proxy.name, 'delayMs': delays[proxy.name] ?? -1},
      ],
    };
  }

  Map<String, Object?> _getDns() {
    final dns = _container.read(patchClashConfigProvider).dns;
    return {
      'enable': dns.enable,
      'listen': dns.listen,
      'enhancedMode': dns.enhancedMode.name,
      'fakeIpRange': dns.fakeIpRange,
      'ipv6': dns.ipv6,
      'respectRules': dns.respectRules,
      'nameserver': dns.nameserver,
      'defaultNameserver': dns.defaultNameserver,
      'fallback': dns.fallback,
      'proxyServerNameserver': dns.proxyServerNameserver,
      'directNameserver': dns.directNameserver,
      'nameserverPolicy': dns.nameserverPolicy,
    };
  }

  Map<String, Object?> _peerJson(MeshPeer peer) => {
    'name': peer.name,
    'dnsName': peer.dnsName,
    'addrs': peer.addrs,
    'os': peer.os,
    'online': peer.online,
    'exitOption': peer.exitOption,
    'routes': peer.routes,
    'rx': peer.rx,
    'tx': peer.tx,
  };

  Future<Map<String, Object?>> _getTailscale() async {
    // Ask the kernel again so the certificate state is current, not the
    // snapshot from when the switch last changed.
    await McpService._syncHttps(_container);
    final setting = _container.read(tailscaleSettingProvider);
    final status = _container.read(tailnetStatusProvider).current;
    return {
      'enabled': setting.enable,
      'hostname': setting.hostname,
      'acceptRoutes': setting.acceptRoutes,
      'exitNodeSetting': setting.exitNode,
      'mcpHttps': {
        'enabled': McpService.https?.enabled ?? false,
        'domains': McpService.https?.domains ?? const <String>[],
        'certState': McpService.https?.certState ?? '',
        'certError': McpService.https?.certError ?? '',
        'error': McpService.httpsError,
      },
      'state': status?.state.name,
      'tailnet': status?.name,
      'error': status?.error,
      'own': status?.own == null ? null : _peerJson(status!.own!),
      'exitNode': status?.exitPeer?.name,
      'peers': [
        for (final peer in status?.peers ?? const <MeshPeer>[]) _peerJson(peer),
      ],
    };
  }
}
