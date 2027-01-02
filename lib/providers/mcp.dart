import 'dart:async';
import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/mcp_api.dart';
import 'package:fl_clash/common/rulekit_api.dart';
import 'package:fl_clash/database/usage.dart';
import 'package:fl_clash/models/usage_period.dart';
import 'package:fl_clash/providers/mitm.dart';
import 'package:fl_clash/providers/service_status.dart';
import 'package:fl_clash/core/core.dart' show MeshMcpHttps, MeshPeer, ModelApi;
import 'package:fl_clash/models/custom_profile_issues.dart'
    show dialerLoopsOf;
import 'package:fl_clash/models/custom_proxy_names.dart'
    show reservedCustomProxyNames;
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/plugins/app.dart' show readDeviceName;
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/providers/rulekit.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod/misc.dart' show AsyncProviderListenable;

part 'mcp_core_tools.dart';
part 'mcp_custom_tools.dart';
part 'mcp_custom_tools_2.dart';
part 'mcp_custom_tools_3.dart';
part 'mcp_proxy_tools.dart';
part 'mcp_proxy_tools_2.dart';
part 'mcp_settings_tools.dart';
part 'mcp_settings_tools_2.dart';
part 'mcp_settings_tools_3.dart';
part 'mcp_settings_tools_4.dart';
part 'mcp_system_tools.dart';
part 'mcp_system_tools_2.dart';
part 'mcp_system_tools_3.dart';
part 'mcp_tools.dart';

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

  /// Awaits an async provider while holding a subscription: most are
  /// autoDispose, and a bare container.read(...future) has no listener,
  /// so the provider is disposed mid-await (ProviderDisposed) whenever
  /// no page happens to be watching it.
  Future<T> _readFuture<T>(AsyncProviderListenable<T> provider) async {
    final sub = _container.listen(provider, (_, _) {});
    try {
      return await _container.read(provider.future);
    } finally {
      sub.close();
    }
  }

  static bool backupRestoreRunning = false;

  @override
  String get token => ModStore.mcpToken;

  @override
  String get version => globalState.packageInfo.version;

  String _arg(Map<String, Object?> args, String key) {
    final value = args[key];
    if (value == null) return '';
    if (value is! String) throw McpToolError('$key 必须是字符串');
    return value.trim();
  }

  String _scope(Map<String, Object?> args) {
    final scope = _arg(args, 'scope').toLowerCase();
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
        'list_extra_nodes' => await _listExtraNodes(),
        'delete_extra_node' => await _deleteExtraNode(arguments),
        'refresh_node_subscription' => await _refreshNodeSubscription(
          arguments,
        ),
        'add_profile' => await _addProfile(arguments),
        'delete_profile' => _deleteProfile(arguments),
        'set_profile_auto_update' => _setProfileAutoUpdate(arguments),
        'export_share_link' => await _exportShareLink(arguments),
        'set_tun' => _setTun(arguments),
        'set_system_proxy' => _setSystemProxy(arguments),
        'restart_core' => _restartCore(),
        'list_speed_results' => _listSpeedResults(),
        'pin_proxy' => await _pinProxy(arguments),
        'get_settings' => await _getSettings(),
        'set_setting' => await _setSetting(arguments),
        'get_override' => _getOverride(arguments),
        'set_override' => _setOverride(arguments),
        'manage_user_agents' => _manageUserAgents(arguments),
        'manage_filters' => await _manageFilters(arguments),
        'set_chain_dialer' => await _setChainDialer(arguments),
        'get_chain_dialers' => _getChainDialers(arguments),
        'add_to_extra_nodes' => await _addToExtraNodes(arguments),
        'set_node_flag' => await _setNodeFlag(arguments),
        'set_pinned_list' => await _setPinnedList(arguments),
        'test_group_speed' => await _testGroupSpeed(arguments),
        'rename_profile' => _renameProfile(arguments),
        'reorder_profiles' => _reorderProfiles(arguments),
        'refresh_all_profiles' => _refreshAllProfiles(),
        'set_profile_trust_inbounds' => _setProfileTrustInbounds(arguments),
        'add_builtin_profile' => await _addBuiltinProfile(),
        'get_included_extra_nodes' => _getIncludedExtraNodes(arguments),
        'set_included_extra_nodes' => await _setIncludedExtraNodes(arguments),
        'edit_extra_node' => await _editExtraNode(arguments),
        'delete_extra_nodes' => await _deleteExtraNodes(arguments),
        'export_share_links' => await _exportShareLinks(arguments),
        'set_exit_target' => _setExitTarget(arguments),
        'select_profile_script' => await _selectProfileScript(arguments),
        'list_scripts' => await _listScripts(),
        'set_global_rule_enabled' => await _setGlobalRuleEnabled(arguments),
        'list_webdav_backups' => await _listWebdavBackups(),
        'restore_webdav' => await _restoreWebdav(arguments),
        'get_backup_status' => await _getBackupStatus(),
        'set_tailscale' => await _setTailscale(arguments),
        'set_tailscale_exit_node' => _setTailscaleExitNode(arguments),
        'ping_tailscale_peer' => await _pingTailscalePeer(arguments),
        'logout_tailscale' => _logoutTailscale(arguments),
        'set_mitm' => await _setMitm(arguments),
        'list_mitm_modules' => await _listMitmModules(),
        'set_mitm_module_enabled' => await _setMitmModuleEnabled(arguments),
        'update_mitm_module' => await _updateMitmModule(arguments),
        'delete_mitm_module' => _deleteMitmModule(arguments),
        'run_mitm_module_script' => await _runMitmModuleScript(arguments),
        'update_resources' => await _updateResources(arguments),
        'list_resources' => await _listResources(),
        'get_access_control' => _getAccessControl(),
        'set_access_control' => _setAccessControl(arguments),
        'clear_dns_cache' => await _clearDnsCache(),
        'list_dns_queries' => _listDnsQueries(arguments),
        'list_http_exchanges' => await _listHttpExchanges(arguments),
        'search_logs' => _searchLogs(arguments),
        'check_update' => await _checkUpdate(),
        'install_update' => _installUpdate(arguments),
        'release_memory' => await _releaseMemory(),
        'get_usage' => await _getUsage(arguments),
        'get_service_status' => await _getServiceStatus(arguments),
        'manage_rule_providers' => await _manageRuleProviders(arguments),
        'manage_scripts' => await _manageScripts(arguments),
        'manage_icon_sets' => await _manageIconSets(arguments),
        'add_rules' => await _addRules(arguments),
        'list_custom_groups' => await _listCustomGroups(arguments),
        'manage_custom_group' => await _manageCustomGroup(arguments),
        'list_node_library' => await _listNodeLibrary(arguments),
        'manage_node_library' => await _manageNodeLibrary(arguments),
        'list_custom_dialers' => await _listCustomDialers(arguments),
        'set_custom_dialer' => await _setCustomDialer(arguments),
        'get_runtime_config' => await _getRuntimeConfig(arguments),
        'export_profile' => await _exportProfile(arguments),
        'create_custom_profile' => _createCustomProfile(arguments),
        'import_custom_profile' => await _importCustomProfile(arguments),
        _ => throw McpToolError('unknown tool: $name'),
      };
    } on McpToolError {
      rethrow;
    } on RuleKitError catch (e) {
      throw McpToolError(_redactText(e.message));
    } catch (e) {
      throw McpToolError(_safeError(e));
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
      afterResponse: () => _deferred(() async {
        await _container
            .read(proxiesActionProvider.notifier)
            .changeProxy(groupName: groupName, proxyName: proxyName);
      }),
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
    } catch (e) {
      commonPrint.log(
        'MCP deferred action failed: ${_safeError(e)}',
        logLevel: LogLevel.error,
      );
    }
  }

  McpToolOutcome _refreshProfile(Map<String, Object?> args) {
    final name = _arg(args, 'name');
    final profile = name.isEmpty
        ? _container.read(currentProfileProvider)
        : _profileByName(name);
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
    if (level.isNotEmpty &&
        !LogLevel.values.any((item) => item.name == level)) {
      throw const McpToolError(
        'level 只能是 debug/info/warning/error/silent',
      );
    }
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
            'payload': _truncate(_redactText(log.payload), 2000),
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
    'auth',
    'authorization',
    'authentication',
    'cookie',
    'key',
    'userkey',
    'age-secret-key',
    'access-token',
    'client-secret',
    'api-key',
    'private-key-passphrase',
    'obfs-param',
    'protocol-param',
    'short-id',
  };

  Object? _masked(String key, Object? value) {
    final lower = key.toLowerCase().replaceAll('_', '-');
    if (_sensitiveKeys.contains(lower) ||
        lower.endsWith('password') ||
        lower.endsWith('private-key') ||
        lower.endsWith('-token') ||
        lower.endsWith('-secret')) {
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
      'enhancedMode': dns.enhancedMode.name == 'fakeIp'
          ? 'fake-ip'
          : dns.enhancedMode.name == 'redirHost'
          ? 'redir-host'
          : dns.enhancedMode.name,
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
