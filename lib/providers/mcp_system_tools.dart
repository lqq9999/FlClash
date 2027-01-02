part of 'mcp.dart';

extension _McpSystemTools on _McpBackend {
  static final Set<int> _runningMitmModules = {};
  static bool _checkingUpdate = false;
  bool? _optBool(Map<String, Object?> args, String key) {
    final value = args[key];
    if (value == null) return null;
    if (value is! bool) throw McpToolError('$key 只能是 true 或 false');
    return value;
  }

  bool _reqBool(Map<String, Object?> args, String key) {
    final value = _optBool(args, key);
    if (value == null) throw McpToolError('$key 不能为空');
    return value;
  }

  void _requireConfirm(Map<String, Object?> args, String what) {
    if (args['confirm'] != true) {
      throw McpToolError('$what 需要 confirm=true 才执行');
    }
  }

  int _intValue(Object? raw, String key) {
    if (raw is! num || !raw.isFinite || raw % 1 != 0) {
      throw McpToolError('$key 必须是整数');
    }
    return raw.toInt();
  }

  int _limitArg(Map<String, Object?> args, int fallback, int max) {
    final raw = args['limit'];
    if (raw == null) return fallback;
    return _intValue(raw, 'limit').clamp(1, max);
  }

  List<String>? _optStringList(Map<String, Object?> args, String key) {
    final raw = args[key];
    if (raw == null) return null;
    if (raw is! List || raw.any((item) => item is! String)) {
      throw McpToolError('$key 必须是字符串数组');
    }
    return [for (final item in raw) (item as String).trim()];
  }

  List<int>? _optPortList(Map<String, Object?> args, String key) {
    final raw = args[key];
    if (raw == null) return null;
    if (raw is! List || raw.any((item) => item is! num)) {
      throw McpToolError('$key 必须是端口整数数组');
    }
    final ports = <int>{};
    for (final item in raw) {
      final port = _intValue(item, key);
      if (port < 1 || port > 65535) {
        throw McpToolError('$key 里有无效端口：$port');
      }
      ports.add(port);
    }
    return ports.toList()..sort();
  }

  String _safeError(Object error, [List<String> secrets = const []]) {
    var text = compactError(error);
    for (final secret in secrets) {
      if (secret.isNotEmpty) text = text.replaceAll(secret, '••••••');
    }
    text = _redactText(text);
    return text.length <= 300 ? text : '${text.substring(0, 300)}…';
  }

  bool _isTokenLike(String value) {
    if (value.length >= 32 &&
        RegExp(r'^[A-Za-z0-9._~+/=-]+$').hasMatch(value)) {
      return true;
    }
    if (value.length >= 20 &&
        RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(value) &&
        RegExp(r'[0-9]').hasMatch(value) &&
        RegExp(r'[A-Za-z]').hasMatch(value)) {
      return true;
    }
    final parts = value.split('.');
    return parts.length >= 2 &&
        parts.every(
          (part) =>
              part.length >= 8 &&
              RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(part),
        ) &&
        value.length >= 24;
  }

  String _redactText(String text) {
    var out = text.replaceAllMapped(
      RegExp(r'(?:https?|ftp|wss?)://[^\s\x27"<>\])}]+'),
      (match) => _maskedUrl(match.group(0)) ?? '••••••',
    );
    out = out.replaceAllMapped(
      RegExp(r'\b(Bearer|Basic)\s+[A-Za-z0-9._~+/=-]+', caseSensitive: false),
      (match) => '${match.group(1)} ••••••',
    );
    out = out.replaceAllMapped(
      RegExp(
        r'\b(token|password|passwd|secret|api[_-]?key|authorization|cookie|session)\b(\s*[:=]\s*)[^\s,;\x27"\]]+',
        caseSensitive: false,
      ),
      (match) => '${match.group(1)}${match.group(2)}••••••',
    );
    out = out.replaceAllMapped(
      RegExp(r'([?&][A-Za-z0-9_-]+=)[^\s&]+'),
      (match) => '${match.group(1)}••••••',
    );
    out = out.replaceAllMapped(
      RegExp(r'\b[^\s/@:]+:[^\s/@]{4,}@'),
      (_) => '••••••@',
    );
    out = out.replaceAllMapped(
      RegExp(
        r'\b[A-Za-z0-9_-]{16,}\.[A-Za-z0-9_-]{16,}(?:\.[A-Za-z0-9_-]{8,})?\b',
      ),
      (_) => '••••••',
    );
    out = out.replaceAllMapped(
      RegExp(r'\b[A-Za-z0-9_-]{32,}\b'),
      (_) => '••••••',
    );
    return out;
  }

  String _hostPort(Uri uri) {
    final host = uri.host.contains(':') ? '[${uri.host}]' : uri.host;
    return uri.hasPort ? '$host:${uri.port}' : host;
  }

  String? _maskedUrl(String? url) {
    if (url == null || url.isEmpty) return null;
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty) return '••••••';
    return '${uri.scheme}://${_hostPort(uri)}/…';
  }

  String _urlNoQuery(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty) return '••••••';
    final path = [
      for (final segment in uri.pathSegments)
        if (segment.isNotEmpty) _isTokenLike(segment) ? '••••••' : segment,
    ].join('/');
    return '${uri.scheme}://${_hostPort(uri)}/$path';
  }

  String _truncate(String text, int max) =>
      text.length <= max ? text : '${text.substring(0, max)}…';

  Future<T> _friendly<T>(String label, Future<T> Function() run) async {
    try {
      return await run();
    } on McpToolError {
      rethrow;
    } catch (e) {
      throw McpToolError('$label：${_safeError(e)}');
    }
  }

  void _logMcpFailure(String label, Object error) {
    final message = 'MCP $label 失败：${_safeError(error)}';
    commonPrint.log(message, logLevel: LogLevel.error);
    dialogs.showBanner(_truncate(message, 200));
  }

  Future<void> _deferredLogged(
    String label,
    Future<void> Function() action,
  ) {
    return _deferred(() async {
      try {
        await action();
      } catch (e) {
        _logMcpFailure(label, e);
      }
    });
  }

  String _autoStem(String stem, String fallback) =>
      stem.isEmpty || _isTokenLike(stem) ? fallback : stem;

  void _checkManageName(String name) {
    if (name.length > TextInputLimits.name) {
      throw McpToolError('name 不能超过 ${TextInputLimits.name} 个字符');
    }
  }

  bool _isHostName(String value) {
    if (value.contains(':')) {
      return InternetAddress.tryParse(value)?.type ==
          InternetAddressType.IPv6;
    }
    final label = RegExp(r'^[A-Za-z0-9_]([A-Za-z0-9_-]{0,61}[A-Za-z0-9_])?$');
    return value.length <= 253 && value.split('.').every(label.hasMatch);
  }

  DAVProps _davProps() {
    final dav = _container.read(davSettingProvider);
    if (dav == null) throw const McpToolError('WebDAV 没配置，先在备份设置里填');
    return dav;
  }

  Future<List<String>> _datedBackups(DAVProps dav) async {
    try {
      return await DAVClient(dav).listDatedBackups();
    } catch (e) {
      throw McpToolError('列 WebDAV 历史备份失败：${_safeError(e)}');
    }
  }

  Future<Map<String, Object?>> _listWebdavBackups() async {
    final dav = _davProps();
    final names = await _datedBackups(dav);
    return {
      'fileName': dav.fileName,
      'count': names.length,
      'backups': [
        for (final (index, name) in names.indexed)
          {'name': name, 'latest': index == 0},
      ],
    };
  }

  Future<McpToolOutcome> _restoreWebdav(Map<String, Object?> args) async {
    _requireConfirm(args, '从 WebDAV 恢复');
    final option = switch (_arg(args, 'option').toLowerCase()) {
      '' || 'all' => RestoreOption.all,
      'onlyprofiles' || 'only_profiles' || 'profiles' =>
        RestoreOption.onlyProfiles,
      _ => throw const McpToolError('option 只能是 all 或 onlyProfiles'),
    };
    final dav = _davProps();
    final fileName = _arg(args, 'fileName');
    if (fileName.contains('/') ||
        fileName.contains(r'\') ||
        fileName.contains('..')) {
      throw const McpToolError('fileName 只能是备份文件名，不能带路径');
    }
    final names = await _datedBackups(dav);
    final target = fileName.isEmpty
        ? (names.firstOrNull ?? dav.fileName)
        : fileName;
    final List<String> present;
    try {
      present = await DAVTransport(
        uri: dav.uri,
        user: dav.user,
        password: dav.password,
      ).propfind('/$appName');
    } catch (e) {
      throw McpToolError('预检 WebDAV 备份失败：${_safeError(e)}');
    }
    if (!present.contains(target)) {
      throw McpToolError(
        'WebDAV 上没有这个备份：$target'
        '${names.isEmpty ? '（暂无历史备份）' : '（最新是 ${names.first}）'}',
      );
    }
    if (_McpBackend.backupRestoreRunning) {
      throw const McpToolError('备份或恢复进行中，稍等一下');
    }
    _McpBackend.backupRestoreRunning = true;
    final client = DAVClient(dav);
    return McpToolOutcome(
      {'ok': true, 'restoring': target, 'option': option.name},
      afterResponse: () => _deferredLogged('从 WebDAV 恢复', () async {
        try {
        if (_container.read(davSettingProvider) != dav) {
          throw const McpToolError('WebDAV 配置已变化，放弃恢复');
        }
        final ok = await _container
            .read(backupActionProvider.notifier)
            .restore(option, (downloadPath) async {
              await client.downloadFile(target, downloadPath);
              return downloadPath;
            });
        if (!ok) throw const McpToolError('恢复未完成');
        } finally {
          _McpBackend.backupRestoreRunning = false;
        }
      }),
    );
  }

  Future<Map<String, Object?>> _getBackupStatus() async {
    final dav = _container.read(davSettingProvider);
    final last = ModStore.webDavLastBackupAt;
    return {
      'bound': dav != null,
      'host': _maskedUrl(dav?.uri),
      'fileName': dav?.fileName,
      'autoBackupDays': ModStore.webDavAutoBackupDays,
      'lastBackupAt': last <= 0
          ? null
          : DateTime.fromMillisecondsSinceEpoch(last).toIso8601String(),
      'reachable': dav == null ? null : await DAVClient(dav).ping(),
    };
  }

  Future<McpToolOutcome> _setTailscale(Map<String, Object?> args) async {
    final enabled = _optBool(args, 'enabled');
    final ephemeral = _optBool(args, 'ephemeral');
    final acceptRoutes = _optBool(args, 'acceptRoutes');
    final exitNodeAllowLanAccess = _optBool(args, 'exitNodeAllowLanAccess');
    final hostname = args.containsKey('hostname')
        ? _arg(args, 'hostname')
        : null;
    final controlUrl = args.containsKey('controlUrl')
        ? _arg(args, 'controlUrl')
        : null;
    final dialerProxy = args.containsKey('dialerProxy')
        ? _arg(args, 'dialerProxy')
        : null;
    final inboundTcp = _optPortList(args, 'inboundTcp');
    final inboundUdp = _optPortList(args, 'inboundUdp');
    if (hostname != null && hostname.isNotEmpty && !_isHostName(hostname)) {
      throw const McpToolError('hostname 不是有效主机名');
    }
    if (controlUrl != null &&
        controlUrl.isNotEmpty &&
        httpUri(controlUrl) == null) {
      throw const McpToolError('controlUrl 必须是 http/https 地址，空字符串为官方服务器');
    }
    if (inboundTcp != null && inboundTcp.contains(1)) {
      throw const McpToolError('inboundTcp 不能含 1（节点 PeerAPI 占用）');
    }
    final settingFields =
        enabled != null ||
        ephemeral != null ||
        acceptRoutes != null ||
        exitNodeAllowLanAccess != null ||
        hostname != null ||
        controlUrl != null;
    if (!settingFields &&
        dialerProxy == null &&
        inboundTcp == null &&
        inboundUdp == null) {
      throw const McpToolError('没有要改的字段');
    }
    final current = _container.read(tailscaleSettingProvider);
    if (enabled == false && current.enable) {
      _requireConfirm(args, '关闭 Tailscale');
    }
    final connected =
        _container.read(tailnetStatusProvider).current?.state.name ==
        'running';
    final identityChange =
        (ephemeral != null && ephemeral != current.ephemeral) ||
        (hostname != null && hostname != current.hostname) ||
        (controlUrl != null && controlUrl != current.controlUrl);
    if (connected && identityChange) {
      _requireConfirm(args, '已连接时改 Tailscale 身份设置（需重新登录/重连）');
    }
    final profile = dialerProxy == null
        ? null
        : _container.read(currentProfileProvider);
    if (dialerProxy != null && profile == null) {
      throw const McpToolError('没有当前订阅，前置无处可挂');
    }
    final hold = profile == null
        ? null
        : _container.listen(tailnetTargetsProvider(profile.id), (_, _) {});
    try {
      if (dialerProxy != null && dialerProxy.isNotEmpty) {
        final targets = await _friendly(
          '读前置候选失败',
          () => _container.read(tailnetTargetsProvider(profile!.id).future),
        );
        if (!targets.contains(dialerProxy)) {
          throw McpToolError('当前订阅里没有这个前置组/节点：$dialerProxy');
        }
      }
    } catch (_) {
      hold?.close();
      rethrow;
    }
    return McpToolOutcome(
      {
        'ok': true,
        if (enabled != null) 'enabled': enabled,
        if (ephemeral != null) 'ephemeral': ephemeral,
        if (acceptRoutes != null) 'acceptRoutes': acceptRoutes,
        if (exitNodeAllowLanAccess != null)
          'exitNodeAllowLanAccess': exitNodeAllowLanAccess,
        if (hostname != null) 'hostname': hostname,
        if (controlUrl != null) 'controlUrl': controlUrl,
        if (dialerProxy != null)
          'dialerProxy': dialerProxy.isEmpty ? null : dialerProxy,
        if (inboundTcp != null) 'inboundTcp': inboundTcp,
        if (inboundUdp != null) 'inboundUdp': inboundUdp,
      },
      afterResponse: () => _deferredLogged(
        '改 Tailscale 设置',
        () => _applyTailscale(
          snapshot: current,
          settingFields: settingFields,
          enabled: enabled,
          ephemeral: ephemeral,
          acceptRoutes: acceptRoutes,
          exitNodeAllowLanAccess: exitNodeAllowLanAccess,
          hostname: hostname,
          controlUrl: controlUrl,
          dialerProxy: dialerProxy,
          profile: profile,
          inboundTcp: inboundTcp,
          inboundUdp: inboundUdp,
          hold: hold,
        ),
      ),
    );
  }

  Future<void> _applyTailscale({
    required Tailscale snapshot,
    required bool settingFields,
    required bool? enabled,
    required bool? ephemeral,
    required bool? acceptRoutes,
    required bool? exitNodeAllowLanAccess,
    required String? hostname,
    required String? controlUrl,
    required String? dialerProxy,
    required Profile? profile,
    required List<int>? inboundTcp,
    required List<int>? inboundUdp,
    required ProviderSubscription<Object?>? hold,
  }) async {
    final failures = <String>[];
    try {
      final now = _container.read(tailscaleSettingProvider);
      final stale =
          (enabled != null && now.enable != snapshot.enable) ||
          (ephemeral != null && now.ephemeral != snapshot.ephemeral) ||
          (acceptRoutes != null &&
              now.acceptRoutes != snapshot.acceptRoutes) ||
          (exitNodeAllowLanAccess != null &&
              now.exitNodeAllowLanAccess !=
                  snapshot.exitNodeAllowLanAccess) ||
          (hostname != null && now.hostname != snapshot.hostname) ||
          (controlUrl != null && now.controlUrl != snapshot.controlUrl) ||
          (inboundTcp != null && now.inbound.tcp != snapshot.inbound.tcp) ||
          (inboundUdp != null && now.inbound.udp != snapshot.inbound.udp) ||
          (profile != null &&
              _container.read(currentProfileIdProvider) != profile.id);
      if (stale) throw const McpToolError('Tailscale 设置已变化，放弃本次修改');
      final setup = _container.read(setupActionProvider.notifier);
      if (settingFields) {
        try {
          await setup.updateTailnet(
            (s) => (
              s.enable,
              s.ephemeral,
              s.acceptRoutes,
              s.exitNodeAllowLanAccess,
              s.hostname,
              s.controlUrl,
            ),
            (s) => s.copyWith(
              enable: enabled ?? s.enable,
              ephemeral: ephemeral ?? s.ephemeral,
              acceptRoutes: acceptRoutes ?? s.acceptRoutes,
              exitNodeAllowLanAccess:
                  exitNodeAllowLanAccess ?? s.exitNodeAllowLanAccess,
              hostname: hostname ?? s.hostname,
              controlUrl: controlUrl ?? s.controlUrl,
            ),
            confirm: (_, _, _) async => true,
          );
          final after = _container.read(tailscaleSettingProvider);
          if ((enabled != null && after.enable != enabled) ||
              (ephemeral != null && after.ephemeral != ephemeral) ||
              (hostname != null && after.hostname != hostname) ||
              (controlUrl != null && after.controlUrl != controlUrl)) {
            failures.add('开关/身份设置未生效');
          }
        } catch (e) {
          failures.add('开关/身份设置：${_safeError(e)}');
        }
      }
      if (inboundTcp != null || inboundUdp != null) {
        try {
          _container
              .read(tailscaleSettingProvider.notifier)
              .update(
                (s) => s.copyWith(
                  inbound: s.inbound.copyWith(
                    tcp: inboundTcp ?? s.inbound.tcp,
                    udp: inboundUdp ?? s.inbound.udp,
                  ),
                ),
              );
          final after = _container.read(tailscaleSettingProvider).inbound;
          if ((inboundTcp != null && after.tcp != inboundTcp) ||
              (inboundUdp != null && after.udp != inboundUdp)) {
            failures.add('入站端口未生效');
          }
        } catch (e) {
          failures.add('入站端口：${_safeError(e)}');
        }
      }
      if (dialerProxy != null && profile != null) {
        try {
          final String? pickName = dialerProxy.isEmpty ? null : dialerProxy;
          await setup.updateTailnet(
            (s) => s.enable,
            (s) => s,
            pick: (
              profile: profile,
              name: pickName,
              valid: () =>
                  _container.read(currentProfileIdProvider) == profile.id,
            ),
            confirm: (_, _, _) async => true,
          );
          final applied = _container
              .read(currentProfileProvider)
              ?.overrides
              .tailscaleDialerProxy;
          if (applied != pickName) failures.add('前置代理未生效');
        } catch (e) {
          failures.add('前置代理：${_safeError(e)}');
        }
      }
    } finally {
      hold?.close();
    }
    if (failures.isNotEmpty) throw McpToolError(failures.join('；'));
  }

  MeshPeer? _peerByName(String name) {
    final status = _container.read(tailnetStatusProvider).current;
    if (status == null) return null;
    final matches = [
      for (final peer in status.peers)
        if (peer.id == name ||
            peer.name == name ||
            peer.dnsName == name ||
            status.nameOf(peer) == name)
          peer,
    ];
    if (matches.length > 1) {
      throw McpToolError(
        '有 ${matches.length} 台设备同名「$name」，用 id 或 dnsName 指明：'
        '${matches.map((peer) => '${peer.id}(${peer.dnsName})').join('、')}',
      );
    }
    return matches.firstOrNull;
  }

  McpToolOutcome _setTailscaleExitNode(Map<String, Object?> args) {
    final name = _arg(args, 'peer');
    final status = _container.read(tailnetStatusProvider).current;
    final running = status != null && status.state.name == 'running';
    final saved = _container.read(tailscaleSettingProvider).exitNode;
    if (name.isEmpty && !running) {
      if (saved.isEmpty) {
        return const McpToolOutcome({'ok': true, 'exitNode': null});
      }
      return McpToolOutcome(
        {'ok': true, 'exitNode': null, 'clearedSaved': saved},
        afterResponse: () => _deferredLogged('清已存出口节点', () async {
          if (_container.read(tailscaleSettingProvider).exitNode != saved) {
            throw const McpToolError('已存出口节点已变化，放弃清除');
          }
          await _container
              .read(setupActionProvider.notifier)
              .updateTailnet(
                (s) => s.exitNode,
                (s) => s.copyWith(exitNode: ''),
                confirm: (_, _, _) async => true,
              );
          if (_container.read(tailscaleSettingProvider).exitNode.isNotEmpty) {
            throw const McpToolError('已存出口节点未清掉');
          }
        }),
      );
    }
    if (!running) {
      throw const McpToolError('Tailscale 未连接，先连上再选出口节点');
    }
    MeshPeer? peer;
    if (name.isNotEmpty) {
      peer = _peerByName(name);
      if (peer == null) throw McpToolError('tailnet 里没有这个设备：$name');
      if (!peer.exitOption) {
        throw McpToolError('「${peer.name}」没有开启出口节点功能');
      }
      if (!peer.online || peer.addrs.isEmpty) {
        throw McpToolError('「${peer.name}」当前不在线');
      }
    }
    final node = status.localNode;
    return McpToolOutcome(
      {'ok': true, 'exitNode': peer?.name},
      afterResponse: () => _deferredLogged('选出口节点', () async {
        final now = _container.read(tailnetStatusProvider).current;
        if (now == null ||
            now.state.name != 'running' ||
            now.localNode != node ||
            _container.read(tailscaleSettingProvider).exitNode != saved) {
          throw const McpToolError('Tailscale 状态已变化，放弃选出口节点');
        }
        if (peer != null &&
            !now.peers.any(
              (item) =>
                  item.id == peer!.id &&
                  item.online &&
                  item.exitOption &&
                  item.addrs.isNotEmpty,
            )) {
          throw const McpToolError('出口节点已不在线，放弃选择');
        }
        final ok = await _container
            .read(setupActionProvider.notifier)
            .selectTailnetExit(peer);
        if (!ok) throw const McpToolError('出口节点未生效');
      }),
    );
  }

  Future<Map<String, Object?>> _pingTailscalePeer(
    Map<String, Object?> args,
  ) async {
    final name = _arg(args, 'peer');
    if (name.isEmpty) throw const McpToolError('peer 不能为空');
    final peer = _peerByName(name);
    final address = peer?.addrs.firstOrNull ?? name;
    if (address.contains(' ') || address.contains('/')) {
      throw const McpToolError('peer 填设备名或 tailnet 地址');
    }
    try {
      final result = await _container
          .read(coreHandlerProvider)
          .api
          .pingPeer(address, timeout: const Duration(seconds: 5))
          .timeout(const Duration(seconds: 10));
      return {
        'peer': peer?.name ?? name,
        'address': address,
        'latencyMs': result.latency.inMilliseconds,
        'path': result.path.name,
        'via': result.via,
      };
    } on TimeoutException {
      throw const McpToolError('ping 超时（10 秒）');
    } catch (e) {
      throw McpToolError('ping 失败：${_safeError(e)}');
    }
  }

  McpToolOutcome _logoutTailscale(Map<String, Object?> args) {
    _requireConfirm(args, '退出 Tailscale 登录');
    final status = _container.read(tailnetStatusProvider).current;
    if (status == null || status.state.name != 'running') {
      throw const McpToolError('Tailscale 当前未连接，没有可退出的登录');
    }
    final node = status.localNode;
    final registration = _container
        .read(tailscaleSettingProvider)
        .registration;
    return McpToolOutcome(
      {'ok': true, 'loggingOut': true},
      afterResponse: () => _deferredLogged('退出 Tailscale 登录', () async {
        final now = _container.read(tailnetStatusProvider).current;
        if (now == null ||
            now.state.name != 'running' ||
            now.localNode != node ||
            _container.read(tailscaleSettingProvider).registration !=
                registration) {
          throw const McpToolError('Tailscale 身份已变化，放弃退出登录');
        }
        await _container.read(coreHandlerProvider).api.logoutTailnet();
      }),
    );
  }

  Map<String, Object?> _mitmJson(Mitm mitm) => {
    'enabled': mitm.enable,
    'skipServerCertVerify': mitm.skipServerCertVerify,
    'autoQuicBlock': mitm.autoQuicBlock,
    'h2': mitm.h2,
    'decryptUntrusted': mitm.decryptUntrusted,
    'capture': mitm.capture,
    'captureEntries': mitm.captureEntries,
    'captureLimit': mitm.captureLimit,
    'hostnames': mitm.hostname,
  };

  bool _validMitmHostname(String line) {
    var value = line;
    if (value.startsWith('-')) value = value.substring(1);
    if (value.startsWith('*.') || value.startsWith('+.')) {
      value = value.substring(2);
    }
    if (value.isEmpty ||
        value.contains(' ') ||
        value.contains('/') ||
        value.contains('://')) {
      return false;
    }
    bool validPort(String text) {
      final port = int.tryParse(text);
      return port != null && port >= 1 && port <= 65535;
    }

    if (value.startsWith('[')) {
      final end = value.indexOf(']');
      if (end < 0 || !_isHostName(value.substring(1, end))) return false;
      final rest = value.substring(end + 1);
      return rest.isEmpty || (rest.startsWith(':') && validPort(rest.substring(1)));
    }
    final colon = value.lastIndexOf(':');
    if (colon > 0 && value.indexOf(':') == colon) {
      return validPort(value.substring(colon + 1)) &&
          _isHostName(value.substring(0, colon));
    }
    return _isHostName(value);
  }
}
