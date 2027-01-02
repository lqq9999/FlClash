part of 'mcp.dart';

extension _McpCustomTools2 on _McpBackend {
  Map<String, List<String>> _ctEdges(
    List<ProxyGroup> groups,
    List<CustomProxy> library,
    Map<String, String> dialersByName, {
    ProxyGroup? overrideGroup,
  }) {
    final effective = [
      for (final group in groups)
        if (group.id != overrideGroup?.id) group,
      ?overrideGroup,
    ];
    final groupNames = {for (final group in effective) group.name};
    final nodeNames = {for (final proxy in library) proxy.name};
    List<String> expanded(ProxyGroup group) {
      if (group.includeAllProxies != true) return const [];
      var candidates = {...nodeNames, ...groupNames}..remove(group.name);
      final filters = (group.filter ?? '')
          .split('`')
          .where((part) => part.isNotEmpty)
          .toList();
      final excludes = (group.excludeFilter ?? '')
          .split('`')
          .where((part) => part.isNotEmpty)
          .toList();
      bool matches(String name, List<String> patterns) {
        for (final pattern in patterns) {
          var source = pattern;
          var caseSensitive = true;
          if (source.startsWith('(?i)')) {
            caseSensitive = false;
            source = source.substring(4);
          } else if (source.startsWith('(?-i)')) {
            source = source.substring(5);
          }
          try {
            if (RegExp(source, caseSensitive: caseSensitive).hasMatch(name)) {
              return true;
            }
          } catch (_) {
            return true;
          }
        }
        return false;
      }

      if (filters.isNotEmpty) {
        candidates = {
          for (final name in candidates)
            if (matches(name, filters)) name,
        };
      }
      if (excludes.isNotEmpty) {
        candidates = {
          for (final name in candidates)
            if (!matches(name, excludes)) name,
        };
      }
      return candidates.toList();
    }

    return {
      for (final group in effective)
        group.name: [...?group.proxies, ...expanded(group)],
      for (final proxy in library)
        proxy.name: [
          if (dialersByName[proxy.name] case final dialer?) dialer,
          if (proxy.definition['dialer-proxy'] case final String dialer
              when dialer.isNotEmpty)
            dialer,
        ],
    };
  }

  void _ctCheckGroupLoop(
    ProxyGroup group,
    List<ProxyGroup> groups,
    List<CustomProxy> library,
    Map<String, String> dialersByName,
  ) {
    final edges = _ctEdges(
      groups,
      library,
      dialersByName,
      overrideGroup: group,
    );
    for (final member in edges[group.name] ?? const <String>[]) {
      if (member == group.name || _ctLoopsTo(member, group.name, edges)) {
        throw McpToolError('成员 $member 会和 ${group.name} 形成环');
      }
    }
  }

  Future<McpToolOutcome> _manageCustomGroup(
    Map<String, Object?> args,
  ) async {
    final profile = _ctProfile(args, customOnly: true);
    final action = _arg(args, 'action').toLowerCase();
    if (!const {'add', 'update', 'delete', 'copy'}.contains(action)) {
      throw const McpToolError('action 只能是 add/update/delete/copy');
    }
    final provider = proxyGroupsProvider(profile.id);
    final groups = await _container.read(provider.future);
    final library = await _container.read(customProxiesProvider.future);
    final name = _ctStringArg(args, 'name');
    final existing = groups.where((group) => group.name == name).firstOrNull;

    Future<void> write(void Function() apply) async {
      final sub = _container.listen(provider, (_, _) {});
      try {
        await _container.read(provider.future);
        apply();
      } finally {
        sub.close();
      }
      _ctApplyIfCurrent(profile.id);
    }

    if (action == 'delete' || action == 'copy' || action == 'update') {
      if (name.isEmpty) throw const McpToolError('name 不能为空');
      if (existing == null) throw McpToolError('策略组不存在：$name');
    }
    if (action == 'delete') {
      return _ctDeleteGroup(args, profile, provider, existing!, write);
    }
    if (action == 'copy') {
      return _ctCopyGroup(
        args,
        profile,
        provider,
        groups,
        library,
        existing!,
        write,
      );
    }
    return _ctUpsertGroup(
      args,
      action,
      profile,
      provider,
      groups,
      library,
      name,
      existing,
      write,
    );
  }

  Future<McpToolOutcome> _ctDeleteGroup(
    Map<String, Object?> args,
    Profile profile,
    ProxyGroupsProvider provider,
    ProxyGroup existing,
    Future<void> Function(void Function()) write,
  ) async {
    _ctRequireConfirm(args, '删除策略组「${existing.name}」');
    final inUse = await _container
        .read(profilesActionProvider.notifier)
        .groupsInUse(profile.id, {existing.id});
    return McpToolOutcome(
      {
        'ok': true,
        'action': 'delete',
        'profile': profile.realLabel,
        'deleted': existing.name,
        'inUse': inUse.toList(),
      },
      afterResponse: () => _deferred(
        () => write(
          () => _container.read(provider.notifier).delAll([existing.id]),
        ),
      ),
    );
  }

  McpToolOutcome _ctCopyGroup(
    Map<String, Object?> args,
    Profile profile,
    ProxyGroupsProvider provider,
    List<ProxyGroup> groups,
    List<CustomProxy> library,
    ProxyGroup existing,
    Future<void> Function(void Function()) write,
  ) {
    final taken = {
      ..._McpCustomTools._ctReservedNames,
      for (final proxy in library) proxy.name,
      for (final group in groups) group.name,
    };
    var newName = _ctStringArg(args, 'newName');
    if (newName.isEmpty) {
      newName = _ctCopiedName(existing.name, taken);
    } else {
      _ctCheckGroupName(newName);
      if (taken.contains(newName)) {
        throw McpToolError('新组名已被占用：$newName');
      }
    }
    final copy = existing.copyWith(id: snowflake.id, name: newName);
    return McpToolOutcome(
      {
        'ok': true,
        'action': 'copy',
        'profile': profile.realLabel,
        'name': existing.name,
        'newName': newName,
      },
      afterResponse: () => _deferred(
        () => write(() {
          final current = _container.read(provider.notifier).value;
          if (current.any((group) => group.name == newName)) {
            commonPrint.log(
              'MCP 复制策略组失败：$newName 已存在',
              logLevel: LogLevel.error,
            );
            return;
          }
          _container.read(provider.notifier).insertAfterEach({
            existing.id: copy,
          });
        }),
      ),
    );
  }

  Future<McpToolOutcome> _ctUpsertGroup(
    Map<String, Object?> args,
    String action,
    Profile profile,
    ProxyGroupsProvider provider,
    List<ProxyGroup> groups,
    List<CustomProxy> library,
    String name,
    ProxyGroup? existing,
    Future<void> Function(void Function()) write,
  ) async {
    final groupArg = _ctAsMap(args['group'], 'group') ?? {};
    final rawGroupName = groupArg['name'];
    if (rawGroupName != null && rawGroupName is! String) {
      throw const McpToolError('group.name 必须是字符串');
    }
    final groupName = (rawGroupName as String? ?? '').trim();
    final newName = _ctStringArg(args, 'newName');
    final finalName = switch (action) {
      'add' => name.isNotEmpty ? name : groupName,
      _ => newName.isNotEmpty
          ? newName
          : (groupName.isNotEmpty ? groupName : name),
    };
    _ctCheckGroupName(finalName);
    if (groups.any(
      (group) => group.name == finalName && group.id != existing?.id,
    )) {
      throw McpToolError('策略组已存在：$finalName');
    }
    if (library.any((proxy) => proxy.name == finalName)) {
      throw McpToolError('节点库里已有同名节点：$finalName');
    }
    if (action == 'add' && existing != null) {
      throw McpToolError('策略组已存在：$name（改它用 action: update）');
    }
    final base = existing == null
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(existing.toJson());
    final rawTypeValue = groupArg['type'] ?? base['type'];
    if (rawTypeValue != null && rawTypeValue is! String) {
      throw const McpToolError('group.type 必须是字符串');
    }
    final rawType = (rawTypeValue as String? ?? '').trim().toLowerCase();
    final type = switch (rawType) {
      'selector' => 'select',
      'urltest' => 'url-test',
      'loadbalance' => 'load-balance',
      _ => rawType,
    };
    if (!const {
      'select',
      'url-test',
      'fallback',
      'load-balance',
      'relay',
      'smart',
    }.contains(type)) {
      throw McpToolError(
        'group.type 不合法：$rawType（select/url-test/fallback/load-balance/smart）',
      );
    }
    if (type == 'relay' && existing?.type != GroupType.Relay) {
      throw const McpToolError('内核拒绝 relay 策略组，不能新建');
    }
    if (groupArg.containsKey('members') ||
        groupArg.containsKey('proxies') ||
        groupArg.containsKey('use')) {
      _ctParseMembers(groupArg, base);
    }
    _ctValidateGroupOptions(
      _ctAsMap(groupArg['options'], 'group.options') ?? {},
      base,
    );
    base['id'] = existing?.id ?? snowflake.id;
    base['name'] = finalName;
    base['type'] = type;
    base.remove('profileId');
    final ProxyGroup parsed;
    try {
      parsed = ProxyGroup.fromJson(base);
    } catch (_) {
      throw const McpToolError('group 定义不合法，检查各字段类型');
    }
    final group = parsed.copyWith(
      proxies: parsed.proxies == null
          ? null
          : {...parsed.proxies!}.toList(),
      use: parsed.use == null ? null : {...parsed.use!}.toList(),
    );
    final hasSource =
        (group.proxies?.isNotEmpty ?? false) ||
        (group.use?.isNotEmpty ?? false) ||
        group.includeAllProxies == true ||
        group.includeAllProviders == true;
    if (!hasSource) {
      throw const McpToolError('策略组至少要有一个成员（group.members）');
    }
    if (group.proxies?.contains(finalName) ?? false) {
      throw const McpToolError('策略组不能把自己当成员');
    }
    if (group.proxies?.contains('GLOBAL') ?? false) {
      throw const McpToolError('成员不能是 GLOBAL');
    }
    return _ctFinishGroup(
      args,
      action,
      profile,
      provider,
      groups,
      library,
      group,
      write,
    );
  }

  Future<McpToolOutcome> _ctFinishGroup(
    Map<String, Object?> args,
    String action,
    Profile profile,
    ProxyGroupsProvider provider,
    List<ProxyGroup> groups,
    List<CustomProxy> library,
    ProxyGroup group,
    Future<void> Function(void Function()) write,
  ) async {
    final finalName = group.name;
    final type = group.type.value;
    await _ctValidateFilters([group.filter, group.excludeFilter]);
    final dialers = await _container.read(
      proxyDialersProvider(profile.id).future,
    );
    final nameById = {for (final proxy in library) proxy.id: proxy.name};
    _ctCheckGroupLoop(group, groups, library, {
      for (final entry in dialers.entries)
        if (nameById[entry.key] case final proxyName?)
          proxyName: entry.value,
    });
    final known = {
      ..._McpCustomTools._ctBuiltinTargets,
      ..._container.read(ruleBaseTargetsProvider),
      for (final proxy in library) proxy.name,
      for (final item in groups) item.name,
      finalName,
    };
    final missingMembers = [
      for (final member in group.proxies ?? const <String>[])
        if (!known.contains(member)) member,
    ];
    final providerNames = _container.read(
      appProviderNamesProvider(ProviderKind.proxy),
    );
    final missingProviders = [
      for (final item in group.use ?? const <String>[])
        if (!providerNames.contains(item)) item,
    ];
    if ((missingMembers.isNotEmpty || missingProviders.isNotEmpty) &&
        args['force'] != true) {
      throw McpToolError(
        '成员不存在：${[...missingMembers, ...missingProviders].join('、')}'
        '（确认要写带上 force: true）',
      );
    }
    return McpToolOutcome(
      {
        'ok': true,
        'action': action,
        'profile': profile.realLabel,
        'name': finalName,
        'type': type,
        'memberCount':
            (group.proxies?.length ?? 0) + (group.use?.length ?? 0),
        if (missingMembers.isNotEmpty) 'missingMembers': missingMembers,
        if (missingProviders.isNotEmpty)
          'missingProviders': missingProviders,
        if (args['force'] == true &&
            (missingMembers.isNotEmpty || missingProviders.isNotEmpty))
          'forced': true,
      },
      afterResponse: () => _deferred(
        () => write(() {
          if (!_container.read(provider.notifier).put(group)) {
            commonPrint.log(
              'MCP 写策略组失败：$finalName 与已有组重名',
              logLevel: LogLevel.error,
            );
          }
        }),
      ),
    );
  }

  Future<Map<String, Object?>> _listNodeLibrary(
    Map<String, Object?> args,
  ) async {
    final library = await _container.read(customProxiesProvider.future);
    return {
      'count': library.length,
      'nodes': [
        for (final proxy in library)
          {
            'name': proxy.name,
            'type': proxy.type,
            'server': proxy.server,
            'port': proxy.port,
          },
      ],
    };
  }

  String _ctScrub(String text, Iterable<String> secrets) {
    var result = text;
    for (final secret in secrets) {
      if (secret.length >= 4) result = result.replaceAll(secret, '***');
    }
    return result;
  }

  List<String> _ctSecretValues(Object? value, [String key = '']) {
    if (value is Map) {
      return [
        for (final entry in value.entries)
          ..._ctSecretValues(entry.value, '${entry.key}'),
      ];
    }
    if (value is List) {
      return [for (final item in value) ..._ctSecretValues(item, key)];
    }
    return _ctSensitiveKey(key) && value != null ? ['$value'] : const [];
  }

  void _ctCheckProxyDefinition(
    Map<String, dynamic> definition,
    CustomProxy proxy,
  ) {
    final missing = [
      for (final key in proxy.requiredKeys)
        if (definition[key] == null ||
            (definition[key] is String &&
                (definition[key] as String).trim().isEmpty))
          key,
    ];
    if (missing.isNotEmpty) {
      throw McpToolError('节点缺少必填字段：${missing.join('、')}');
    }
    final server = definition['server'];
    if (server != null && (server is! String || server.trim().isEmpty)) {
      throw const McpToolError('节点 server 必须是非空字符串');
    }
    final port = definition['port'];
    if (port != null) {
      final parsed = switch (port) {
        final num value when value == value.truncate() => value.toInt(),
        final String value => int.tryParse(value.trim()),
        _ => null,
      };
      if (parsed == null || parsed < 1 || parsed > 65535) {
        throw const McpToolError('节点 port 必须是 1 到 65535 的整数');
      }
      definition['port'] = parsed;
    }
    final dialer = definition['dialer-proxy'];
    if (dialer != null && dialer is! String) {
      throw const McpToolError('节点 dialer-proxy 必须是字符串');
    }
  }

  Future<Map<String, dynamic>> _ctResolveDefinition(
    Map<String, Object?> args,
  ) async {
    final link = _arg(args, 'link');
    final definition = _ctAsMap(args['definition'], 'definition');
    if (link.isNotEmpty && definition != null) {
      throw const McpToolError('definition 和 link 只能给一个');
    }
    if (link.isEmpty) {
      if (definition == null) {
        throw const McpToolError('要给 definition（完整节点定义）或 link（分享链接）');
      }
      return definition;
    }
    final List<List<Map<String, dynamic>>> decoded;
    try {
      decoded = await _container.read(coreHandlerProvider).decodeShareLinks([
        link,
      ]);
    } catch (_) {
      throw const McpToolError('分享链接读不出节点');
    }
    final definitions = decoded.firstOrNull ?? const [];
    if (definitions.length != 1) {
      throw McpToolError(
        definitions.isEmpty ? '分享链接读不出节点' : '一条链接里有多个节点，只支持单个',
      );
    }
    return Map<String, dynamic>.from(definitions.single);
  }

  Future<McpToolOutcome> _ctDeleteNode(
    Map<String, Object?> args,
    String name,
    CustomProxy? existing,
    Future<void> Function(void Function(), Set<String>) write,
  ) async {
    if (name.isEmpty) throw const McpToolError('name 不能为空');
    if (existing == null) throw McpToolError('节点库里没有这个节点：$name');
    _ctRequireConfirm(args, '删除节点「$name」');
    final users = await _container
        .read(profilesActionProvider.notifier)
        .proxyUsers({name});
    return McpToolOutcome(
      {
        'ok': true,
        'action': 'delete',
        'deleted': name,
        'inUseBy': [for (final user in users) user.realLabel],
      },
      afterResponse: () => _deferred(
        () => write(
          () => _container.read(customProxiesProvider.notifier).delAll([
            existing.id,
          ]),
          {name},
        ),
      ),
    );
  }

  Future<McpToolOutcome> _manageNodeLibrary(
    Map<String, Object?> args,
  ) async {
    final action = _arg(args, 'action').toLowerCase();
    if (!const {'add', 'update', 'delete'}.contains(action)) {
      throw const McpToolError('action 只能是 add/update/delete');
    }
    final library = await _container.read(customProxiesProvider.future);
    final name = _ctStringArg(args, 'name');
    final existing = library.where((proxy) => proxy.name == name).firstOrNull;

    Future<void> write(
      void Function() apply,
      Set<String> affectedNames,
    ) async {
      final sub = _container.listen(customProxiesProvider, (_, _) {});
      try {
        await _container.read(customProxiesProvider.future);
        apply();
      } finally {
        sub.close();
      }
      await _container
          .read(clashProvidersActionProvider.notifier)
          .applyIfProxiesNamed(affectedNames);
    }

    if (action == 'delete') {
      return _ctDeleteNode(args, name, existing, write);
    }
    if (action == 'update') {
      if (name.isEmpty) throw const McpToolError('name 不能为空');
      if (existing == null) throw McpToolError('节点库里没有这个节点：$name');
    }
    final definition = await _ctResolveDefinition(args);
    final rawDefName = definition['name'];
    if (rawDefName != null && rawDefName is! String) {
      throw const McpToolError('definition.name 必须是字符串');
    }
    final newName = _ctStringArg(args, 'newName');
    final defName = (rawDefName as String? ?? '').trim();
    final finalName = newName.isNotEmpty
        ? newName
        : (name.isNotEmpty && action == 'add'
              ? name
              : (defName.isNotEmpty ? defName : name));
    if (finalName.isEmpty) {
      throw const McpToolError('节点名不能为空（name 或 definition.name）');
    }
    if (finalName.length > 255) {
      throw const McpToolError('节点名最长 255 字');
    }
    definition['name'] = finalName;
    final rawType = definition['type'];
    if (rawType != null && rawType is! String) {
      throw const McpToolError('definition.type 必须是字符串');
    }
    final type = (rawType as String? ?? '').trim().toLowerCase();
    if (!customProxyTypes.contains(type)) {
      throw McpToolError('节点 type 不合法：$type');
    }
    definition['type'] = type;
    if (_McpCustomTools._ctReservedNames.contains(finalName) || finalName == 'GLOBAL') {
      throw McpToolError('节点名是保留名：$finalName');
    }
    if (library.any(
      (proxy) =>
          proxy.name == finalName &&
          (action == 'add' || proxy.id != existing?.id),
    )) {
      throw McpToolError(
        action == 'add'
            ? '节点库里已有同名节点：$finalName（改它用 action: update）'
            : '节点库里已有同名节点：$finalName',
      );
    }
    final groupNames = await _container.read(customGroupNamesProvider.future);
    if (groupNames.contains(finalName)) {
      throw McpToolError('已有同名策略组：$finalName');
    }
    return _ctFinishNode(
      args,
      action,
      existing,
      definition,
      finalName,
      type,
      write,
    );
  }

  Future<McpToolOutcome> _ctFinishNode(
    Map<String, Object?> args,
    String action,
    CustomProxy? existing,
    Map<String, dynamic> definition,
    String finalName,
    String type,
    Future<void> Function(void Function(), Set<String>) write,
  ) async {
    final proxy = CustomProxy.fromDefinition(definition, id: existing?.id);
    _ctCheckProxyDefinition(definition, proxy);
    var validated = false;
    try {
      final rejected = await _container
          .read(coreHandlerProvider)
          .validateProxies([definition]);
      if (rejected[0] case final issue?) {
        throw McpToolError(
          '内核校验不通过：${_ctScrub(issue, _ctSecretValues(definition))}',
        );
      }
      validated = true;
    } on McpToolError {
      rethrow;
    } catch (_) {
      if (args['confirm'] != true) {
        throw const McpToolError(
          '内核校验不可用，没法确认节点能用；确认要强写带上 confirm: true',
        );
      }
      validated = false;
    }
    final checked = CustomProxy.fromDefinition(definition, id: existing?.id);
    return McpToolOutcome(
      {
        'ok': true,
        'action': action,
        'name': finalName,
        'type': type,
        'server': checked.server,
        'port': checked.port,
        'validated': validated,
        if (!validated) 'forced': true,
      },
      afterResponse: () => _deferred(
        () => write(() {
          final current = _container.read(customProxiesProvider.notifier).value;
          if (current.any(
            (item) => item.name == finalName && item.id != checked.id,
          )) {
            commonPrint.log(
              'MCP 写节点失败：$finalName 与已有节点重名',
              logLevel: LogLevel.error,
            );
            return;
          }
          _container.read(customProxiesProvider.notifier).put(checked);
        }, {finalName, if (existing != null) existing.name}),
      ),
    );
  }

  Future<Map<String, Object?>> _listCustomDialers(
    Map<String, Object?> args,
  ) async {
    final profile = _ctProfile(args, customOnly: true);
    final dialers = await _container.read(
      proxyDialersProvider(profile.id).future,
    );
    final library = await _container.read(customProxiesProvider.future);
    final nameById = {for (final proxy in library) proxy.id: proxy.name};
    final entries = [
      for (final entry in dialers.entries)
        {'proxy': nameById[entry.key] ?? '#${entry.key}', 'target': entry.value},
    ]..sort((a, b) => '${a['proxy']}'.compareTo('${b['proxy']}'));
    return {
      'profile': profile.realLabel,
      'count': entries.length,
      'dialers': entries,
    };
  }
}
