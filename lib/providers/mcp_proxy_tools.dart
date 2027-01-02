part of 'mcp.dart';

extension _McpProxyTools on _McpBackend {
  List<String>? _stringListArg(
    Map<String, Object?> args,
    String key, {
    bool dedupe = true,
  }) {
    final raw = args[key];
    if (raw == null) return null;
    if (raw is! List) throw McpToolError('$key 必须是字符串数组');
    final result = <String>[];
    for (final item in raw) {
      if (item is! String) throw McpToolError('$key 必须是字符串数组');
      final value = item.trim();
      if (value.isEmpty) continue;
      if (!dedupe || !result.contains(value)) result.add(value);
    }
    return result;
  }

  Profile _profileArg(Map<String, Object?> args, {String key = 'profile'}) {
    final name = _arg(args, key);
    final profile = name.isEmpty
        ? _container.read(currentProfileProvider)
        : _profileByName(name);
    if (profile == null) {
      throw McpToolError(name.isEmpty ? '没有当前订阅' : '订阅不存在：$name');
    }
    return profile;
  }

  Profile _namedProfileArg(Map<String, Object?> args, String key) {
    final name = _arg(args, key);
    if (name.isEmpty) throw McpToolError('$key 不能为空');
    final profile = _profileByName(name);
    if (profile == null) throw McpToolError('订阅不存在：$name');
    return profile;
  }

  void _rejectLocalNodesProfile(Profile profile, String what) {
    if (ModStore.isLocalNodesProfileId(profile.id)) {
      throw McpToolError('「${profile.realLabel}」是额外节点集合，不能$what');
    }
  }

  Future<void> Function()? _applyIfCurrent(int profileId) {
    if (profileId != _container.read(currentProfileIdProvider)) return null;
    return () => _deferred(() async {
      if (profileId != _container.read(currentProfileIdProvider)) return;
      _container
          .read(setupActionProvider.notifier)
          .applyProfileDebounce(silence: true);
    });
  }

  Future<McpToolOutcome> _setChainDialer(Map<String, Object?> args) async {
    final proxyName = _arg(args, 'proxy');
    if (proxyName.isEmpty) throw const McpToolError('proxy 不能为空');
    final target = _arg(args, 'target');
    final profileId = _container.read(currentProfileIdProvider);
    if (profileId == null) throw const McpToolError('没有当前订阅');
    final groups = _container.read(groupsProvider);
    final groupNames = {for (final group in groups) group.name};
    Proxy? found;
    Proxy? targetProxy;
    for (final group in groups) {
      for (final member in group.all) {
        if (member.name == proxyName) found ??= member;
        if (member.name == target) targetProxy ??= member;
      }
    }
    if (found == null) {
      throw McpToolError('当前配置里没有这个节点（或内核未运行）：$proxyName');
    }
    if (target.isNotEmpty) {
      if (target == proxyName) {
        throw const McpToolError('前置代理不能是节点自己');
      }
      if (reservedCustomProxyNames.contains(proxyName) ||
          GroupTypeExtension.getGroupType(found.type) != null ||
          found.type == 'Direct' ||
          found.type == 'Reject' ||
          found.type == 'RejectDrop') {
        throw McpToolError('「$proxyName」是保留名、策略组或内置节点，不能设前置代理');
      }
      if (found.providerName != null) {
        throw const McpToolError('订阅源（provider）节点不能设前置代理');
      }
      if (target == 'DIRECT' || target == 'REJECT') {
        throw McpToolError('前置目标不能是 $target');
      }
      final targetKnown =
          groupNames.contains(target) ||
          (targetProxy != null && isRealProxy(targetProxy, groupNames));
      if (!targetKnown) {
        throw McpToolError('前置目标不是现有策略组或节点：$target');
      }
      final dialers = ModStore.chainDialersOfProfile(profileId);
      final loopOf = dialerLoopsOf(
        [
          for (final (index, group) in groups.indexed)
            ProxyGroup(
              id: index,
              name: group.name,
              type: group.type,
              proxies: [for (final member in group.all) member.name],
            ),
        ],
        proxy: proxyName,
        dialers: dialers,
      );
      if (loopOf(target).isNotEmpty) {
        throw McpToolError('把 $target 设为前置会形成回环');
      }
    }
    await ModStore.setChainDialer(
      profileId,
      proxyName,
      target.isEmpty ? null : target,
    );
    _container.read(chainDialersVersionProvider.notifier).bump();
    return McpToolOutcome(
      {
        'ok': true,
        'proxy': proxyName,
        'target': target.isEmpty ? null : target,
      },
      afterResponse: _applyIfCurrent(profileId),
    );
  }

  Map<String, Object?> _getChainDialers(Map<String, Object?> args) {
    final profile = _profileArg(args);
    final dialers = ModStore.chainDialersOfProfile(profile.id);
    final names = dialers.keys.toList()..sort();
    return {
      'profile': profile.realLabel,
      'count': names.length,
      'dialers': [
        for (final name in names)
          {
            'proxy': name,
            'target': dialers[name],
            if (ModStore.configDialerOf(profile.id, name) case final config?)
              'configTarget': config,
          },
      ],
    };
  }

  Future<Map<String, Object?>> _addToExtraNodes(
    Map<String, Object?> args,
  ) async {
    final proxyName = _arg(args, 'proxy');
    if (proxyName.isEmpty) throw const McpToolError('proxy 不能为空');
    final action = _container.read(profilesActionProvider.notifier);
    final manual = [
      for (final profile in _extraProfiles)
        if (profile.id == ModStore.localNodesProfileId) profile,
    ];
    if (manual.isNotEmpty) {
      final existing = await action.localNodes(manual.first.id);
      if (existing.any((node) => '${node['name']}' == proxyName)) {
        return {
          'ok': true,
          'proxy': proxyName,
          'name': proxyName,
          'alreadyExists': true,
          'sourceName': manual.first.realLabel,
        };
      }
    }
    final core = _container.read(coreHandlerProvider);
    final definition = await core.api.proxyDefinition(proxyName);
    if (definition == null) {
      throw McpToolError('内核里没有这个节点（或内核未运行）：$proxyName');
    }
    final List<String> links;
    try {
      links = await core.encodeShareLinks([
        {...definition, 'name': proxyName},
      ]);
    } catch (e) {
      throw McpToolError('这个节点生成不了分享链接，进不了额外节点：${_safeToolError(e)}');
    }
    final link = links.isEmpty ? '' : links.first.trim();
    if (!link.contains('://')) {
      throw McpToolError(
        '${definition['type'] ?? ''} 协议不支持生成分享链接，进不了额外节点',
      );
    }
    final ({List<String> names, int skipped}) added;
    try {
      added = await action.addLocalNodes([link]);
    } on MessageException catch (e) {
      throw McpToolError(e.message);
    }
    if (added.names.isEmpty) {
      throw const McpToolError('添加失败，分享链接里读不出节点');
    }
    final landed = added.names.first;
    final profile = _extraProfiles
        .where((item) => item.id == ModStore.localNodesProfileId)
        .firstOrNull;
    return {
      'ok': true,
      'proxy': proxyName,
      'name': landed,
      if (landed != proxyName) 'renamed': true,
      'source': '手动',
      'sourceName': profile?.realLabel,
    };
  }

  Future<Map<String, Object?>> _setNodeFlag(
    Map<String, Object?> args,
  ) async {
    final proxyName = _arg(args, 'proxy');
    if (proxyName.isEmpty) throw const McpToolError('proxy 不能为空');
    final profileId = _container.read(currentProfileIdProvider);
    if (profileId == null) throw const McpToolError('没有当前订阅');
    var code = _arg(args, 'countryCode').toUpperCase();
    if (code == 'UK') code = 'GB';
    final String? manual;
    if (code.isEmpty) {
      manual = null;
    } else if (code == 'NONE') {
      manual = '';
    } else if (proxyRegionOf(code) == null) {
      throw McpToolError('不认识的国家代码：$code（用 HK/TW/JP/SG/US 这类两位代码）');
    } else {
      manual = code;
    }
    final groups = _container.read(groupsProvider);
    final groupNames = {for (final group in groups) group.name};
    final exists = groups.any(
      (group) => group.all.any(
        (member) =>
            member.name == proxyName && isRealProxy(member, groupNames),
      ),
    );
    if (!exists) {
      throw McpToolError('当前配置里没有这个节点（或内核未运行）：$proxyName');
    }
    await ModStore.setManualFlag(profileId, proxyName, manual);
    _container.read(proxyFlagsVersionProvider.notifier).bump();
    return {
      'ok': true,
      'proxy': proxyName,
      'countryCode': manual == null
          ? null
          : manual.isEmpty
          ? 'none'
          : manual,
    };
  }

  Future<Map<String, Object?>> _setPinnedList(
    Map<String, Object?> args,
  ) async {
    final groupName = _arg(args, 'group');
    if (groupName.isEmpty) throw const McpToolError('group 不能为空');
    if (groupName.contains('全部节点') || groupName.contains('所有节点')) {
      throw McpToolError('「$groupName」组不排序，不能设置置顶');
    }
    final proxies = _stringListArg(args, 'proxies');
    if (proxies == null) {
      throw const McpToolError('proxies 必须是字符串数组（空数组清空置顶）');
    }
    final profileId = _container.read(currentProfileIdProvider);
    if (profileId == null) throw const McpToolError('没有当前订阅');
    final group = _container.read(groupsProvider).getGroup(groupName);
    if (group == null) {
      throw McpToolError('策略组不存在或内核未运行：$groupName');
    }
    final groups = _container.read(groupsProvider);
    final groupNames = {for (final item in groups) item.name};
    final members = {for (final proxy in group.all) proxy.name};
    final missing = [
      for (final name in proxies)
        if (!members.contains(name)) name,
    ];
    if (missing.isNotEmpty) {
      throw McpToolError('策略组 $groupName 里没有这些节点：${missing.join('、')}');
    }
    final ineligible = [
      for (final proxy in group.all)
        if (proxies.contains(proxy.name) && !isRealProxy(proxy, groupNames))
          proxy.name,
    ];
    if (ineligible.isNotEmpty) {
      throw McpToolError(
        '这些是子组或内置节点，不能置顶：${ineligible.toSet().join('、')}',
      );
    }
    await ModStore.setPinned(profileId, groupName, proxies);
    _container.read(pinnedVersionProvider.notifier).bump();
    _container.read(proxiesActionProvider.notifier).updateGroupsDebounce();
    return {'ok': true, 'group': groupName, 'pinned': proxies};
  }

  List<Proxy> _leafProxiesOf(Group group, List<Group> groups) {
    final groupNames = {for (final item in groups) item.name};
    final seen = <String>{};
    final result = <Proxy>[];
    void visit(Group current, Set<String> path) {
      if (!path.add(current.name)) return;
      for (final proxy in current.all) {
        final sub = groups.getGroup(proxy.name);
        if (sub != null) {
          visit(sub, path);
        } else if (isRealProxy(proxy, groupNames) && seen.add(proxy.name)) {
          result.add(proxy);
        }
      }
      path.remove(current.name);
    }

    visit(group, {});
    return result;
  }

  Future<Map<String, Object?>> _testGroupSpeed(
    Map<String, Object?> args,
  ) async {
    _requireConfirm(
      args,
      '整组测速（每个节点都要真实下载几秒，耗流量也耗时间）',
    );
    if (_container.read(coreStatusProvider) != CoreStatus.connected) {
      throw const McpToolError('内核未运行，先开 VPN 再测速');
    }
    final groupName = _arg(args, 'group');
    if (groupName.isEmpty) throw const McpToolError('group 不能为空');
    if (args['onlyMissing'] != null && args['onlyMissing'] is! bool) {
      throw const McpToolError('onlyMissing 只能是 true 或 false');
    }
    final onlyMissing = args['onlyMissing'] == true;
    if (ModStore.speedTestRunning) {
      throw const McpToolError('测速或查落地进行中，稍等一下');
    }
    final groups = _container.read(groupsProvider);
    final group = groups.getGroup(groupName);
    if (group == null) throw McpToolError('策略组不存在：$groupName');
    final profileId = _container.read(currentProfileIdProvider);
    final leaves = _leafProxiesOf(group, groups);
    final reachable = [
      for (final proxy in leaves)
        if ((ModStore.delayCache['$profileId|${proxy.name}']?[0] ?? -1) > 0)
          proxy,
    ];
    if (reachable.isEmpty) {
      throw const McpToolError('还没有延迟结果，先测一遍延迟，通了的节点再测速度');
    }
    final targets = onlyMissing
        ? [
            for (final proxy in reachable)
              if ((ModStore.speedOf(profileId, proxy.name) ?? 0) <= 0) proxy,
          ]
        : reachable;
    final source = speedTestSourceById(ModStore.speedTestSourceId);
    final seconds = ModStore.speedTestSeconds(profileId);
    if (targets.length > 50) {
      throw McpToolError(
        '要测 ${targets.length} 个节点，超过上限 50 个；'
        '换个小一点的组，或带 onlyMissing=true 只测没结果的',
      );
    }
    if (targets.isEmpty) {
      return {
        'ok': true,
        'group': groupName,
        'tested': 0,
        'failed': 0,
        'skipped': leaves.length,
        'abortedCount': 0,
        'source': source.name,
        'seconds': seconds,
        'results': const <Object?>[],
        'note': '通的节点都有速度结果了，无需再测',
      };
    }
    final run = await _runGroupSpeed(profileId, targets, source, seconds);
    final failed = run.results.where((item) => item['mbps'] == null).length;
    final abortedCount = targets.length - run.results.length;
    return {
      'ok': run.aborted == null,
      'group': groupName,
      'tested': run.results.length - failed,
      'failed': failed,
      'skipped': leaves.length - targets.length + abortedCount,
      'abortedCount': abortedCount,
      'source': source.name,
      'seconds': seconds,
      if (run.aborted != null) 'aborted': run.aborted,
      'results': run.results,
    };
  }

  Future<({List<Map<String, Object?>> results, String? aborted})>
  _runGroupSpeed(
    int? profileId,
    List<Proxy> targets,
    SpeedTestSource source,
    int seconds,
  ) async {
    bool environmentGone() =>
        _container.read(currentProfileIdProvider) != profileId ||
        _container.read(coreStatusProvider) != CoreStatus.connected;
    final results = <Map<String, Object?>>[];
    String? aborted;
    ModStore.speedTestRunning = true;
    _container.read(speedTestRunningVersionProvider.notifier).bump();
    try {
      final rounds = [
        [for (final proxy in targets) if (proxy.providerName == null) proxy],
        [for (final proxy in targets) if (proxy.providerName != null) proxy],
      ];
      for (final round in rounds) {
        if (round.isEmpty || aborted != null) continue;
        if (environmentGone()) {
          aborted = '订阅已切换或 VPN 已关闭';
          break;
        }
        aborted = await _runSpeedRound(
          profileId,
          round,
          source,
          seconds,
          environmentGone,
          results,
        );
      }
    } finally {
      ModStore.speedTestListeners = const [];
      ModStore.liveSpeed = null;
      ModStore.speedTestRunning = false;
      _container.read(speedTestRunningVersionProvider.notifier).bump();
    }
    unawaited(
      _container.read(proxiesActionProvider.notifier).applySmartSelection(),
    );
    return (results: results, aborted: aborted);
  }

  Future<String?> _runSpeedRound(
    int? profileId,
    List<Proxy> round,
    SpeedTestSource source,
    int seconds,
    bool Function() environmentGone,
    List<Map<String, Object?>> results,
  ) async {
    var injected = false;
    try {
      final ports = <String, int>{};
      final usedPorts = <int>{};
      for (final proxy in round) {
        final port = await freeLoopbackPort(exclude: usedPorts);
        usedPorts.add(port);
        ports[proxy.name] = port;
      }
      ModStore.speedTestListeners = [
        for (final (index, proxy) in round.indexed)
          {
            'name': 'mod-speedtest-$index',
            'type': 'mixed',
            'listen': '127.0.0.1',
            'port': ports[proxy.name],
            'proxy': proxy.name,
          },
      ];
      injected = true;
      final applied = await _container
          .read(setupActionProvider.notifier)
          .applyProfile(silence: true, force: true)
          .timeout(const Duration(seconds: 20), onTimeout: () => false);
      if (!applied) {
        for (final proxy in round) {
          await ModStore.recordSpeed(profileId, proxy.name, 0);
          results.add({
            'proxy': proxy.name,
            'mbps': null,
            'error': '测速端口注入失败',
          });
        }
        _container.read(speedVersionProvider.notifier).bump();
        return null;
      }
      for (final proxy in round) {
        if (environmentGone()) return '订阅已切换或 VPN 已关闭';
        final done = await _speedOneNode(
          profileId,
          proxy,
          ports[proxy.name]!,
          source,
          seconds,
          environmentGone,
          results,
        );
        if (!done) return '订阅已切换或 VPN 已关闭';
      }
      return null;
    } finally {
      ModStore.speedTestListeners = const [];
      ModStore.liveSpeed = null;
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

  Future<bool> _speedOneNode(
    int? profileId,
    Proxy proxy,
    int port,
    SpeedTestSource source,
    int seconds,
    bool Function() environmentGone,
    List<Map<String, Object?>> results,
  ) async {
    ModStore.liveSpeed = (profileId, proxy.name, 0);
    _container.read(speedVersionProvider.notifier).bump();
    Future<SpeedTestResult> attempt(SpeedTestSource from) {
      return downloadSpeedMbps(
        port,
        url: from.url,
        timeout: Duration(seconds: seconds),
        isCancelled: environmentGone,
        onSample: (speed) {
          ModStore.liveSpeed = (profileId, proxy.name, speed);
          _container.read(speedVersionProvider.notifier).bump();
        },
      );
    }

    var result = await attempt(source);
    if (result.mbps == null && result.failure != null && !environmentGone()) {
      final retried = await attempt(speedTestFallbackSource(source));
      if (retried.mbps != null || retried.failure != null) {
        result = retried;
      }
    }
    ModStore.liveSpeed = null;
    if (environmentGone()) return false;
    final mbps = result.mbps;
    final rounded = mbps == null
        ? null
        : double.parse(mbps.toStringAsFixed(1));
    await ModStore.recordSpeed(profileId, proxy.name, rounded ?? 0);
    results.add({
      'proxy': proxy.name,
      'mbps': rounded,
      if (mbps == null) 'error': result.failure ?? '未知原因',
    });
    _container.read(speedVersionProvider.notifier).bump();
    _container.read(proxiesActionProvider.notifier).updateGroupsDebounce();
    return true;
  }

  Map<String, Object?> _renameProfile(Map<String, Object?> args) {
    final profile = _namedProfileArg(args, 'name');
    final newName = _arg(args, 'newName');
    if (newName.isEmpty) throw const McpToolError('newName 不能为空');
    if (newName != profile.realLabel &&
        _container
            .read(profilesProvider)
            .any((item) => item.id != profile.id && item.realLabel == newName)) {
      throw McpToolError('已经有叫「$newName」的订阅了');
    }
    _container
        .read(profilesActionProvider.notifier)
        .putProfile(
          profile.copyWith(label: newName),
          selectIfMissing: false,
        );
    return {'ok': true, 'name': profile.realLabel, 'newName': newName};
  }

  Map<String, Object?> _reorderProfiles(Map<String, Object?> args) {
    final names = _stringListArg(args, 'names', dedupe: false);
    if (names == null || names.isEmpty) {
      throw const McpToolError('names 必须是非空字符串数组');
    }
    if (names.toSet().length != names.length) {
      throw const McpToolError('names 里有重复的订阅名');
    }
    final profiles = _container.read(profilesProvider);
    final ordered = <Profile>[];
    for (final name in names) {
      final matches = [
        for (final profile in profiles)
          if (profile.realLabel == name) profile,
      ];
      if (matches.isEmpty) throw McpToolError('订阅不存在：$name');
      if (matches.length > 1) throw McpToolError('有多个同名订阅：$name');
      ordered.add(matches.first);
    }
    final ids = {for (final profile in ordered) profile.id};
    final next = [
      ...ordered,
      for (final profile in profiles)
        if (!ids.contains(profile.id)) profile,
    ];
    _container.read(profilesProvider.notifier).reorder(next);
    return {
      'ok': true,
      'order': [for (final profile in next) profile.realLabel],
    };
  }

  static bool _refreshAllRunning = false;

  Future<Map<String, Object?>> _refreshAllProfiles() async {
    if (_refreshAllRunning) {
      throw const McpToolError('全部刷新正在进行中，等它跑完再调用');
    }
    final action = _container.read(profilesActionProvider.notifier);
    final urlProfiles = [
      for (final profile in _container.read(profilesProvider))
        if (profile.type == ProfileType.url &&
            !ModStore.isLocalNodesProfileId(profile.id))
          profile,
    ];
    final nodeSubscriptions = [
      for (final profile in _extraProfiles)
        if (action.localNodeSourceUrl(profile) != null) profile,
    ];
    if (urlProfiles.isEmpty && nodeSubscriptions.isEmpty) {
      throw const McpToolError('没有可刷新的订阅');
    }
    _refreshAllRunning = true;
    try {
      final results = await Future.wait([
        for (final profile in urlProfiles)
          _refreshOne(profile, () => action.updateProfile(profile)),
        for (final profile in nodeSubscriptions)
          _refreshOne(profile, () async {
            await action.refreshNodeSubscription(profile);
          }),
      ]);
      final failed = results.where((item) => item['ok'] != true).length;
      return {
        'ok': failed == 0,
        'count': results.length,
        'failed': failed,
        'results': results,
      };
    } finally {
      _refreshAllRunning = false;
    }
  }

  Future<Map<String, Object?>> _refreshOne(
    Profile profile,
    Future<void> Function() refresh,
  ) async {
    try {
      await refresh();
      return {'name': profile.realLabel, 'ok': true};
    } catch (e) {
      return {
        'name': profile.realLabel,
        'ok': false,
        'error': _safeToolError(e),
      };
    }
  }

  McpToolOutcome _setProfileTrustInbounds(Map<String, Object?> args) {
    final profile = _namedProfileArg(args, 'name');
    if (ModStore.isLocalNodesProfileId(profile.id)) {
      throw McpToolError('「${profile.realLabel}」是额外节点集合，没有入站信任可设');
    }
    if (profile.type != ProfileType.url) {
      throw McpToolError(
        '「${profile.realLabel}」不是链接订阅，入站信任只对链接订阅生效',
      );
    }
    final enabled = _boolArg(args, 'enabled');
    _container
        .read(profilesActionProvider.notifier)
        .putProfile(
          profile.copyWith(trustInbounds: enabled),
          selectIfMissing: false,
        );
    return McpToolOutcome(
      {'ok': true, 'name': profile.realLabel, 'enabled': enabled},
      afterResponse: _applyIfCurrent(profile.id),
    );
  }

  Future<Map<String, Object?>> _addBuiltinProfile() async {
    final String label;
    try {
      label = await _container
          .read(profilesActionProvider.notifier)
          .addBuiltinProfile();
    } catch (e) {
      throw McpToolError('添加内置保底配置失败：${_safeToolError(e)}');
    }
    return {'ok': true, 'name': label};
  }

  Future<Map<String, List<({Profile profile, Map<String, dynamic> node})>>>
  _extraNodeIndex() async {
    final action = _container.read(profilesActionProvider.notifier);
    final index =
        <String, List<({Profile profile, Map<String, dynamic> node})>>{};
    for (final profile in _extraProfiles) {
      for (final node in await action.localNodes(profile.id)) {
        index
            .putIfAbsent('${node['name']}', () => [])
            .add((profile: profile, node: node));
      }
    }
    return index;
  }
}
