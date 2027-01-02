part of 'mcp.dart';

extension _McpCoreTools on _McpBackend {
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
          .applyProfile(silence: true, force: true)
          .timeout(const Duration(seconds: 20), onTimeout: () => false);
      if (!applied) throw const McpToolError('查询端口注入失败或超时，配置恢复中');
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
      if (injected) {
        try {
          await _container
              .read(setupActionProvider.notifier)
              .applyProfile(silence: true, force: true)
              .timeout(const Duration(seconds: 20), onTimeout: () => false);
        } catch (_) {}
      }
      ModStore.speedTestRunning = false;
    }
  }

  McpToolOutcome _closeConnections(Map<String, Object?> args) {
    final rawIds = args['ids'];
    if (rawIds != null &&
        (rawIds is! List ||
            rawIds.any((id) => id is! int))) {
      throw const McpToolError('ids 必须是整数数组，不填才关全部');
    }
    final ids = rawIds == null
        ? null
        : [for (final id in rawIds as List) id as int];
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
    final profile = _profileByName(name);
    if (profile == null) throw McpToolError('订阅不存在：$name');
    return McpToolOutcome(
      {'ok': true, 'profile': name},
      afterResponse: () => _deferred(() async {
        final exists = _container
            .read(profilesProvider)
            .any((item) => item.id == profile.id);
        if (!exists) throw const McpToolError('订阅已被删除，放弃切换');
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
    if (_McpBackend.backupRestoreRunning) {
      throw const McpToolError('备份或恢复进行中，稍等一下');
    }
    _McpBackend.backupRestoreRunning = true;
    return McpToolOutcome(
      {'ok': true, 'backingUp': true},
      afterResponse: () => _deferred(() async {
        try {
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
        } finally {
          _McpBackend.backupRestoreRunning = false;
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
}
