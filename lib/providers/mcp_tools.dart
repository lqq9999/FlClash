part of 'mcp.dart';

extension _McpExtraTools on _McpBackend {
  static bool _addingProfile = false;
  bool _boolArg(Map<String, Object?> args, String key) {
    final value = args[key];
    if (value is! bool) throw McpToolError('$key 只能是 true 或 false');
    return value;
  }

  Profile? _profileByName(String name) {
    final matches = [
      for (final item in _container.read(profilesProvider))
        if (item.realLabel == name) item,
    ];
    if (matches.length > 1) {
      throw McpToolError(
        '有 ${matches.length} 个同名订阅「$name」，先在 App 里把其中一个改名消歧再操作',
      );
    }
    return matches.firstOrNull;
  }

  String _safeToolError(Object error) {
    final text = error is MessageException ? error.message : '$error';
    final cleaned = text.replaceAll(
      RegExp(r'[a-zA-Z][a-zA-Z0-9+.-]*://\S+'),
      '<链接已隐藏>',
    );
    return cleaned.length > 300 ? '${cleaned.substring(0, 300)}…' : cleaned;
  }

  String _extraSourceKind(Profile profile) {
    if (profile.id == ModStore.localNodesProfileId) return '手动';
    final source = ModStore.localNodeSources['${profile.id}'];
    return source == null || source.isEmpty ? '本地文件' : '节点订阅';
  }

  List<Profile> get _extraProfiles => [
    for (final profile in _container.read(profilesProvider))
      if (ModStore.isLocalNodesProfileId(profile.id)) profile,
  ];

  Future<Map<String, Object?>> _listExtraNodes() async {
    final action = _container.read(profilesActionProvider.notifier);
    final nodes = <Map<String, Object?>>[];
    for (final profile in _extraProfiles) {
      for (final node in await action.localNodes(profile.id)) {
        nodes.add({
          'name': '${node['name'] ?? ''}',
          'type': '${node['type'] ?? ''}',
          'source': _extraSourceKind(profile),
          'sourceName': profile.realLabel,
        });
      }
    }
    return {'count': nodes.length, 'nodes': nodes};
  }

  Future<McpToolOutcome> _deleteExtraNode(Map<String, Object?> args) async {
    _requireConfirm(args, '删除额外节点');
    final name = _arg(args, 'name');
    if (name.isEmpty) throw const McpToolError('name 不能为空');
    final sourceName = _arg(args, 'source');
    final action = _container.read(profilesActionProvider.notifier);
    final matches = <({Profile profile, int count})>[];
    for (final profile in _extraProfiles) {
      if (sourceName.isNotEmpty &&
          profile.realLabel != sourceName &&
          _extraSourceKind(profile) != sourceName) {
        continue;
      }
      final nodes = await action.localNodes(profile.id);
      final count = nodes.where((node) => '${node['name']}' == name).length;
      if (count > 0) matches.add((profile: profile, count: count));
    }
    if (matches.isEmpty) throw McpToolError('额外节点里没有这个节点：$name');
    final total = matches.fold(0, (sum, item) => sum + item.count);
    if (total > 1) {
      throw McpToolError(
        '有 $total 个同名额外节点「$name」'
        '（${matches.map((item) => '${item.profile.realLabel}×${item.count}').join('、')}），'
        '带上 source（集合名或手动/本地文件/节点订阅）消歧；'
        '同一集合里重名的先在 App 里改名',
      );
    }
    final profile = matches.first.profile;
    return McpToolOutcome(
      {
        'ok': true,
        'deleted': name,
        'source': _extraSourceKind(profile),
        'sourceName': profile.realLabel,
      },
      afterResponse: () =>
          _deferred(() => action.deleteLocalNode(name, profile.id)),
    );
  }

  Future<Map<String, Object?>> _refreshNodeSubscription(
    Map<String, Object?> args,
  ) async {
    final name = _arg(args, 'name');
    final action = _container.read(profilesActionProvider.notifier);
    final targets = [
      for (final profile in _extraProfiles)
        if (action.localNodeSourceUrl(profile) != null &&
            (name.isEmpty || profile.realLabel == name))
          profile,
    ];
    if (targets.isEmpty) {
      throw McpToolError(name.isEmpty ? '没有节点订阅' : '节点订阅不存在：$name');
    }
    if (name.isNotEmpty && targets.length > 1) {
      throw McpToolError(
        '有 ${targets.length} 个同名节点订阅「$name」，先在 App 里把其中一个改名消歧再刷新',
      );
    }
    final results = <Map<String, Object?>>[];
    for (final profile in targets) {
      try {
        final refreshed = await action.refreshNodeSubscription(profile);
        results.add({
          'name': profile.realLabel,
          'ok': true,
          'count': refreshed.count,
          'skipped': refreshed.skipped,
        });
      } catch (e) {
        final message = _safeToolError(e);
        if (targets.length == 1) throw McpToolError(message);
        results.add({
          'name': profile.realLabel,
          'ok': false,
          'error': message,
        });
      }
    }
    return {'results': results};
  }

  Future<Map<String, Object?>> _addProfile(Map<String, Object?> args) async {
    final url = _arg(args, 'url');
    if (url.isEmpty) throw const McpToolError('url 不能为空');
    if (!url.isUrl && !url.isShareLink) {
      throw const McpToolError('url 不是有效的订阅链接');
    }
    if (url.contains(RegExp(r'\s'))) {
      throw const McpToolError('url 里不能有空格或换行，只传一条完整链接');
    }
    final name = _arg(args, 'name');
    if (_addingProfile) {
      throw const McpToolError('上一次添加订阅还没结束（可能在等 App 里填密钥），先去 App 里处理完再试');
    }
    _addingProfile = true;
    final before = {
      for (final profile in _container.read(profilesProvider)) profile.id,
    };
    final adding = _container
        .read(profilesActionProvider.notifier)
        .addProfileFromLink(url, label: name.isEmpty ? null : name);
    adding.whenComplete(() => _addingProfile = false).ignore();
    try {
      await adding.timeout(const Duration(seconds: 60));
    } on TimeoutException {
      throw const McpToolError(
        '添加超时（60 秒）：可能是 age 加密订阅，App 里弹了密钥输入框等你填；'
        '也可能是下载慢。超时不代表失败——去 App 里填密钥或取消弹窗，'
        '再用 list_profiles 核对，不要直接重试，以免加出重复订阅',
      );
    }
    final added = [
      for (final profile in _container.read(profilesProvider))
        if (!before.contains(profile.id)) profile,
    ];
    if (added.isEmpty) {
      throw const McpToolError('添加失败，链接可能无效或下载失败，详情看 App 内提示');
    }
    if (added.length > 1) {
      throw McpToolError(
        '添加期间多了 ${added.length} 个订阅'
        '（${added.map((item) => item.realLabel).join('、')}），'
        '分不清哪个是这次加的，用 list_profiles 核对',
      );
    }
    return {'ok': true, 'name': added.first.realLabel};
  }

  McpToolOutcome _deleteProfile(Map<String, Object?> args) {
    _requireConfirm(args, '删除订阅');
    final name = _arg(args, 'name');
    if (name.isEmpty) throw const McpToolError('name 不能为空');
    final profile = _profileByName(name);
    if (profile == null) throw McpToolError('订阅不存在：$name');
    if (ModStore.isLocalNodesProfileId(profile.id)) {
      throw McpToolError('「$name」是额外节点集合，不是订阅，不能这样删');
    }
    if (profile.id == _container.read(currentProfileIdProvider)) {
      throw McpToolError('「$name」是当前在用的订阅，先切到别的订阅再删');
    }
    return McpToolOutcome(
      {'ok': true, 'deleted': name},
      afterResponse: () => _deferred(() async {
        if (profile.id == _container.read(currentProfileIdProvider)) return;
        await _container
            .read(profilesActionProvider.notifier)
            .deleteProfile(profile.id);
      }),
    );
  }

  Map<String, Object?> _setProfileAutoUpdate(Map<String, Object?> args) {
    final name = _arg(args, 'name');
    if (name.isEmpty) throw const McpToolError('name 不能为空');
    final enabled = _boolArg(args, 'enabled');
    final rawInterval = args['interval_minutes'];
    if (rawInterval != null &&
        (rawInterval is! num ||
            rawInterval != rawInterval.roundToDouble() ||
            rawInterval <= 0 ||
            rawInterval > 43200)) {
      throw const McpToolError(
        'interval_minutes 必须是 1-43200 之间的整数（分钟）',
      );
    }
    final interval = rawInterval is num ? rawInterval.toInt() : null;
    final profile = _profileByName(name);
    if (profile == null) throw McpToolError('订阅不存在：$name');
    final action = _container.read(profilesActionProvider.notifier);
    final refreshable =
        profile.type == ProfileType.url ||
        action.localNodeSourceUrl(profile) != null;
    if (!refreshable) {
      throw McpToolError('「$name」没有来源链接，自动更新无从刷起');
    }
    final updated = profile.copyWith(
      autoUpdate: enabled,
      autoUpdateDuration: interval == null
          ? profile.autoUpdateDuration
          : Duration(minutes: interval),
    );
    action.putProfile(updated, selectIfMissing: false);
    return {
      'ok': true,
      'name': name,
      'enabled': enabled,
      'intervalMinutes': updated.autoUpdateDuration.inMinutes,
    };
  }

  Future<Map<String, Object?>> _exportShareLink(
    Map<String, Object?> args,
  ) async {
    _requireConfirm(args, '导出分享链接（含节点凭据）');
    final proxyName = _arg(args, 'proxy');
    if (proxyName.isEmpty) throw const McpToolError('proxy 不能为空');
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
      throw McpToolError('生成分享链接失败：${_safeToolError(e)}');
    }
    final link = links.isEmpty ? '' : links.first.trim();
    if (!link.contains('://')) {
      throw McpToolError(
        '${definition['type'] ?? ''} 协议不支持生成分享链接',
      );
    }
    return {'proxy': proxyName, 'link': link};
  }

  McpToolOutcome _setTun(Map<String, Object?> args) {
    final enabled = _boolArg(args, 'enabled');
    if (!system.isDesktop) {
      throw const McpToolError('安卓没有 TUN 开关，VPN 本身就是 TUN，用 set_vpn 开关');
    }
    return McpToolOutcome(
      {'ok': true, 'tun': enabled},
      afterResponse: () => _deferred(() async {
        _container.read(setupActionProvider.notifier).setTun(enabled);
      }),
    );
  }

  McpToolOutcome _setSystemProxy(Map<String, Object?> args) {
    final enabled = _boolArg(args, 'enabled');
    if (!system.isDesktop) {
      throw const McpToolError('安卓没有系统代理开关，这个只在电脑版有');
    }
    return McpToolOutcome(
      {'ok': true, 'systemProxy': enabled},
      afterResponse: () => _deferred(() async {
        _container
            .read(networkSettingProvider.notifier)
            .update((state) => state.copyWith(systemProxy: enabled));
      }),
    );
  }

  McpToolOutcome _restartCore() {
    return McpToolOutcome(
      {'ok': true, 'restarting': true},
      afterResponse: () => _deferred(
        () => _container.read(setupActionProvider.notifier).restartCore(),
      ),
    );
  }

  Map<String, Object?> _listSpeedResults() {
    final profileId = _container.read(currentProfileIdProvider);
    final entries = ModStore.speedEntriesOf(profileId).entries.toList()
      ..sort((a, b) => b.value.$2.compareTo(a.value.$2));
    return {
      'count': entries.length,
      'results': [
        for (final entry in entries)
          {
            'proxy': entry.key,
            'mbps': entry.value.$1,
            'testedAt': DateTime.fromMillisecondsSinceEpoch(
              entry.value.$2,
            ).toIso8601String(),
          },
      ],
    };
  }

  Future<Map<String, Object?>> _pinProxy(Map<String, Object?> args) async {
    final proxyName = _arg(args, 'proxy');
    if (proxyName.isEmpty) throw const McpToolError('proxy 不能为空');
    final pinned = _boolArg(args, 'pinned');
    final profileId = _container.read(currentProfileIdProvider);
    if (profileId == null) throw const McpToolError('没有当前订阅');
    final groupName = _arg(args, 'group');
    if (groupName.contains('全部节点') || groupName.contains('所有节点')) {
      throw McpToolError('「$groupName」组不排序，不能设置置顶');
    }
    final groups = _container.read(groupsProvider);
    final groupNames = {for (final group in groups) group.name};
    final targets = <String>[];
    for (final group in groups) {
      if (group.name.contains('全部节点') || group.name.contains('所有节点')) {
        continue;
      }
      if (groupName.isNotEmpty && group.name != groupName) continue;
      final member = group.all
          .where((proxy) => proxy.name == proxyName)
          .firstOrNull;
      if (member == null) continue;
      if (!isRealProxy(member, groupNames)) {
        throw McpToolError(
          '「$proxyName」在组 ${group.name} 里是子组或内置节点，不能置顶',
        );
      }
      targets.add(group.name);
    }
    if (targets.isEmpty) {
      throw McpToolError(
        groupName.isEmpty
            ? '当前订阅的策略组里没有这个节点（或内核未运行）：$proxyName'
            : '策略组 $groupName 里没有节点：$proxyName',
      );
    }
    final plan = <String, ({List<String> before, List<String> next})>{};
    for (final target in targets) {
      final current = ModStore.pinnedOf(profileId, target);
      plan[target] = (
        before: current,
        next: pinned
            ? (current.contains(proxyName)
                  ? current
                  : [...current, proxyName])
            : [
                for (final name in current)
                  if (name != proxyName) name,
              ],
      );
    }
    final written = <String>[];
    try {
      for (final entry in plan.entries) {
        await ModStore.setPinned(profileId, entry.key, entry.value.next);
        written.add(entry.key);
      }
    } catch (e) {
      for (final target in written) {
        try {
          await ModStore.setPinned(profileId, target, plan[target]!.before);
        } catch (_) {}
      }
      throw McpToolError('置顶写入失败，已回滚：${_safeToolError(e)}');
    }
    _container.read(pinnedVersionProvider.notifier).bump();
    _container.read(proxiesActionProvider.notifier).updateGroupsDebounce();
    return {'ok': true, 'proxy': proxyName, 'pinned': pinned, 'groups': targets};
  }
}
