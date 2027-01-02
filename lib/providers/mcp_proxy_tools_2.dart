part of 'mcp.dart';

extension _McpProxyTools2 on _McpBackend {
  List<({Profile profile, Map<String, dynamic> node})> _extraNodeMatches(
    Map<String, List<({Profile profile, Map<String, dynamic> node})>> index,
    String name,
    String source,
  ) {
    final all = index[name] ?? const [];
    if (source.isEmpty) return all;
    return [
      for (final match in all)
        if (match.profile.realLabel == source ||
            _extraSourceKind(match.profile) == source)
          match,
    ];
  }

  String _positionLabel(String? position) =>
      position == null || position.isEmpty ? 'last' : position;

  Map<String, Object?> _getIncludedExtraNodes(Map<String, Object?> args) {
    final profile = _profileArg(args);
    _rejectLocalNodesProfile(profile, '包含额外节点');
    final byId = {
      for (final item in _container.read(profilesProvider)) item.id: item,
    };
    final keys = ModStore.includedLocalNodesOf(profile.id).toList()..sort();
    final nodes = <Map<String, Object?>>[];
    for (final key in keys) {
      final split = key.indexOf('|');
      final sourceId = split > 0 ? int.tryParse(key.substring(0, split)) : null;
      final name = split > 0 ? key.substring(split + 1) : key;
      final source = sourceId == null ? null : byId[sourceId];
      nodes.add({
        'name': name,
        'sourceName': source?.realLabel,
        if (source != null) 'source': _extraSourceKind(source),
        if (source == null) 'missing': true,
      });
    }
    return {
      'profile': profile.realLabel,
      'count': nodes.length,
      'nodes': nodes,
      'position': _positionLabel(
        ModStore.includedGroupPositionOf(profile.id),
      ),
    };
  }

  Future<McpToolOutcome> _setIncludedExtraNodes(
    Map<String, Object?> args,
  ) async {
    final profile = _profileArg(args);
    _rejectLocalNodesProfile(profile, '包含额外节点');
    final names = _stringListArg(args, 'nodes');
    final rawPosition = args['position'];
    if (names == null && rawPosition == null) {
      throw const McpToolError('nodes 和 position 至少给一个');
    }
    final action = _container.read(profilesActionProvider.notifier);
    final Set<String> keys;
    final List<String> pickedNames;
    if (names == null) {
      keys = ModStore.includedLocalNodesOf(profile.id);
      pickedNames = [
        for (final key in keys)
          key.contains('|') ? key.substring(key.indexOf('|') + 1) : key,
      ];
    } else {
      keys = {};
      pickedNames = [];
      final index = await _extraNodeIndex();
      final sourceLabels = {
        for (final item in _extraProfiles) item.realLabel,
      };
      for (final entry in names) {
        var name = entry;
        var source = '';
        final split = entry.indexOf('|');
        if (split > 0 && sourceLabels.contains(entry.substring(0, split))) {
          source = entry.substring(0, split);
          name = entry.substring(split + 1);
        }
        final matches = _extraNodeMatches(index, name, source);
        if (matches.isEmpty) throw McpToolError('额外节点里没有这个节点：$name');
        if (matches.length > 1) {
          throw McpToolError(
            '有 ${matches.length} 个同名额外节点「$name」，'
            '用「来源名|节点名」指明来源'
            '（${matches.map((m) => m.profile.realLabel).join('、')}）',
          );
        }
        keys.add(
          ProfilesAction.includedNodeKey(matches.first.profile.id, name),
        );
        pickedNames.add(name);
      }
    }
    final String? position;
    if (rawPosition == null) {
      position = ModStore.includedGroupPositionOf(profile.id);
    } else {
      final value = _arg(args, 'position');
      if (value.isEmpty || value == 'last') {
        position = null;
      } else if (value == 'first') {
        position = 'first';
      } else if (value.startsWith('after:') && value.length > 6) {
        final groupName = value.substring(6);
        final groupNames = await action.profileGroupNames(profile);
        if (groupNames.isNotEmpty && !groupNames.contains(groupName)) {
          throw McpToolError('这个订阅里没有策略组：$groupName');
        }
        position = value;
      } else {
        throw const McpToolError('position 只能是 first、last 或 after:组名');
      }
    }
    return McpToolOutcome(
      {
        'ok': true,
        'profile': profile.realLabel,
        'nodes': pickedNames,
        'position': _positionLabel(position),
      },
      afterResponse: () => _deferred(
        () => action.setIncludedLocalNodes(profile, keys, position),
      ),
    );
  }

  Object? _deepConvert(Object? value) {
    if (value is Map) {
      return {
        for (final entry in value.entries)
          '${entry.key}': _deepConvert(entry.value),
      };
    }
    if (value is List) return [for (final item in value) _deepConvert(item)];
    return value;
  }

  Future<McpToolOutcome> _editExtraNode(Map<String, Object?> args) async {
    _requireConfirm(args, '修改额外节点');
    final name = _arg(args, 'name');
    if (name.isEmpty) throw const McpToolError('name 不能为空');
    final rawFields = args['fields'];
    if (rawFields is! Map || rawFields.isEmpty) {
      throw const McpToolError('fields 必须是非空对象（字段补丁，null 表示删字段）');
    }
    final fields = <String, Object?>{};
    for (final entry in rawFields.entries) {
      final key = '${entry.key}'.trim();
      if (key.isEmpty) throw const McpToolError('fields 里有空字段名');
      fields[key] = _deepConvert(entry.value);
    }
    final index = await _extraNodeIndex();
    final matches = _extraNodeMatches(index, name, _arg(args, 'source'));
    if (matches.isEmpty) throw McpToolError('额外节点里没有这个节点：$name');
    if (matches.length > 1) {
      throw McpToolError(
        '有 ${matches.length} 个同名额外节点，带上 source 指明来源'
        '（${matches.map((m) => m.profile.realLabel).join('、')}）',
      );
    }
    final match = matches.first;
    final edited = Map<String, dynamic>.from(match.node);
    for (final entry in fields.entries) {
      if (entry.value == null) {
        edited.remove(entry.key);
      } else {
        edited[entry.key] = entry.value;
      }
    }
    _validateExtraNodeEdit(edited, match.profile, index, name);
    final newName = '${edited['name'] ?? ''}'.trim();
    final action = _container.read(profilesActionProvider.notifier);
    return McpToolOutcome(
      {
        'ok': true,
        'name': newName,
        'sourceName': match.profile.realLabel,
        'changedFields': fields.keys.toList(),
      },
      afterResponse: () => _deferred(
        () => action.updateLocalNode(name, edited, match.profile.id),
      ),
    );
  }

  void _validateExtraNodeEdit(
    Map<String, dynamic> edited,
    Profile profile,
    Map<String, List<({Profile profile, Map<String, dynamic> node})>> index,
    String oldName,
  ) {
    final newName = '${edited['name'] ?? ''}'.trim();
    if (newName.isEmpty) throw const McpToolError('节点名字不能为空');
    final taken = {
      ...reservedCustomProxyNames,
      ProfilesAction.localNodesLabel,
      if (profile.label.isNotEmpty) profile.label,
    };
    if (taken.contains(newName)) {
      throw McpToolError('「$newName」是保留名或集合名，换个名字');
    }
    if (newName != oldName &&
        (index[newName] ?? const []).any(
          (match) => match.profile.id == profile.id,
        )) {
      throw McpToolError('已经有叫「$newName」的额外节点了');
    }
    final port = edited['port'];
    if (port != null) {
      final parsed = port is int ? port : int.tryParse(port.toString());
      if (parsed == null || parsed < 1 || parsed > 65535) {
        throw const McpToolError('端口要在 1-65535 之间');
      }
      edited['port'] = parsed;
    }
    for (final key in CustomProxy.fromDefinition(edited).requiredKeys) {
      final value = edited[key];
      if (value == null || value.toString().trim().isEmpty) {
        throw McpToolError('必填字段「$key」不能为空');
      }
    }
  }

  Future<McpToolOutcome> _deleteExtraNodes(Map<String, Object?> args) async {
    _requireConfirm(args, '批量删除额外节点');
    final names = _stringListArg(args, 'names');
    if (names == null || names.isEmpty) {
      throw const McpToolError('names 必须是非空字符串数组');
    }
    final source = _arg(args, 'source');
    final plan = <int, ({Profile profile, Set<String> names})>{};
    final deleted = <String>[];
    final missing = <String>[];
    final ambiguous = <String>[];
    final index = await _extraNodeIndex();
    for (final name in names) {
      final matches = _extraNodeMatches(index, name, source);
      if (matches.isEmpty) {
        missing.add(name);
      } else if (matches.length > 1) {
        ambiguous.add(name);
      } else {
        final profile = matches.first.profile;
        plan.putIfAbsent(
          profile.id,
          () => (profile: profile, names: <String>{}),
        ).names.add(name);
        deleted.add(name);
      }
    }
    final action = _container.read(profilesActionProvider.notifier);
    return McpToolOutcome(
      {
        'ok': true,
        'deleted': deleted,
        'missing': missing,
        'ambiguous': ambiguous,
      },
      afterResponse: plan.isEmpty
          ? null
          : () => _deferred(() async {
              for (final entry in plan.values) {
                await action.deleteLocalNodes(entry.names, entry.profile.id);
              }
            }),
    );
  }

  Future<Map<String, Object?>> _exportShareLinks(
    Map<String, Object?> args,
  ) async {
    _requireConfirm(args, '批量导出分享链接（含节点凭据）');
    final names = _stringListArg(args, 'names');
    if (names == null || names.isEmpty) {
      throw const McpToolError('names 必须是非空字符串数组');
    }
    if (names.length > 100) {
      throw McpToolError(
        '一次最多导出 100 个节点，这次给了 ${names.length} 个，分批来',
      );
    }
    final core = _container.read(coreHandlerProvider);
    final index = await _extraNodeIndex();
    final links = <Map<String, Object?>>[];
    final skippedNames = <String>[];
    for (final name in names) {
      final definitions = <({Map<String, dynamic> node, String? source})>[];
      for (final match in _extraNodeMatches(index, name, '')) {
        definitions.add((
          node: match.node,
          source: match.profile.realLabel,
        ));
      }
      if (definitions.isEmpty) {
        final definition = await core.api.proxyDefinition(name);
        if (definition != null) {
          definitions.add((
            node: {...definition, 'name': name},
            source: null,
          ));
        }
      }
      if (definitions.isEmpty) {
        skippedNames.add(name);
        continue;
      }
      var exported = false;
      for (final definition in definitions) {
        try {
          final encoded = await core.encodeShareLinks([definition.node]);
          final link = encoded.isEmpty ? '' : encoded.first.trim();
          if (!link.contains('://')) continue;
          links.add({
            'name': name,
            if (definition.source != null) 'sourceName': definition.source,
            'link': link,
          });
          exported = true;
        } catch (_) {}
      }
      if (!exported) skippedNames.add(name);
    }
    return {
      'ok': true,
      'count': links.length,
      'skipped': skippedNames.length,
      'skippedNames': skippedNames,
      'links': links,
    };
  }

  Future<McpToolOutcome> _setExitTarget(Map<String, Object?> args) async {
    final profile = _profileArg(args);
    _rejectLocalNodesProfile(profile, '设出口映射');
    final exit = _arg(args, 'exit');
    if (exit.isEmpty) throw const McpToolError('exit 不能为空');
    final target = _arg(args, 'target');
    final own = await _container.read(profileRulesProvider(profile.id).future);
    final global = await _container.read(globalRulesProvider.future);
    final disabled = (await _container.read(
      profileDisabledRuleIdsProvider(profile.id).future,
    )).toSet();
    final knownExits = customExitsOf([
      ...own,
      ...global.where((rule) => !disabled.contains(rule.id)),
    ]);
    if (target.isNotEmpty && !knownExits.contains(exit)) {
      throw McpToolError(
        '这个订阅的规则里没有出口「$exit」'
        '${knownExits.isEmpty ? '（还没有自定义出口）' : '（现有：${knownExits.join('、')}）'}',
      );
    }
    if (target.isNotEmpty) {
      final groups = _container.read(groupsProvider);
      final isCurrent =
          profile.id == _container.read(currentProfileIdProvider);
      if (isCurrent && groups.isNotEmpty) {
        final groupNames = {for (final group in groups) group.name};
        final known =
            groupNames.contains(target) ||
            RuleTarget.builtinTargets.contains(target) ||
            _container.read(meshOutboundsProvider).contains(target) ||
            groups.any(
              (group) => group.all.any(
                (member) =>
                    member.name == target && isRealProxy(member, groupNames),
              ),
            );
        if (!known) {
          throw McpToolError('目标不是现有策略组或节点：$target');
        }
      } else if (!isCurrent) {
        final groupNames = await _container
            .read(profilesActionProvider.notifier)
            .profileGroupNames(profile);
        final known =
            groupNames.contains(target) ||
            RuleTarget.builtinTargets.contains(target) ||
            _container.read(meshOutboundsProvider).contains(target);
        if (groupNames.isNotEmpty && !known) {
          throw McpToolError(
            '目标不是这个订阅的策略组（非当前订阅只能核对到组名）：$target',
          );
        }
      }
    }
    _container.read(profilesProvider.notifier).updateProfile(profile.id, (
      state,
    ) {
      final exitTargets = {...state.exitTargets}..remove(exit);
      return state.copyWith(
        exitTargets: target.isEmpty
            ? exitTargets
            : {...exitTargets, exit: target},
      );
    });
    final updated = _container
        .read(profilesProvider)
        .where((item) => item.id == profile.id)
        .firstOrNull;
    return McpToolOutcome(
      {
        'ok': true,
        'profile': profile.realLabel,
        'exit': exit,
        'target': target.isEmpty ? null : target,
        'exitTargets': updated?.exitTargets ?? const <String, String>{},
      },
      afterResponse: _applyIfCurrent(profile.id),
    );
  }

  Future<McpToolOutcome> _selectProfileScript(
    Map<String, Object?> args,
  ) async {
    final profile = _profileArg(args);
    _rejectLocalNodesProfile(profile, '选扩展脚本');
    final scriptName = _arg(args, 'script');
    int? scriptId;
    if (scriptName.isNotEmpty) {
      final scripts = await _container.read(scriptsProvider.future);
      final matches = [
        for (final script in scripts)
          if (script.label == scriptName) script,
      ];
      if (matches.isEmpty) throw McpToolError('脚本不存在：$scriptName');
      if (matches.length > 1) throw McpToolError('有多个同名脚本：$scriptName');
      scriptId = matches.first.id;
    }
    _container.read(profilesProvider.notifier).updateProfile(profile.id, (
      state,
    ) {
      return state.copyWith(scriptId: scriptId);
    });
    return McpToolOutcome(
      {
        'ok': true,
        'profile': profile.realLabel,
        'script': scriptName.isEmpty ? null : scriptName,
      },
      afterResponse: _applyIfCurrent(profile.id),
    );
  }

  Future<Map<String, Object?>> _listScripts() async {
    final scripts = await _container.read(scriptsProvider.future);
    return {
      'count': scripts.length,
      'scripts': [for (final script in scripts) script.label],
    };
  }

  Future<McpToolOutcome> _setGlobalRuleEnabled(
    Map<String, Object?> args,
  ) async {
    final profile = _profileArg(args);
    _rejectLocalNodesProfile(profile, '逐条开关全局规则');
    if (profile.type == ProfileType.custom) {
      throw McpToolError(
        '「${profile.realLabel}」是自定义配置，不吃全局附加规则，没法逐条开关',
      );
    }
    final type = _arg(args, 'type').toUpperCase();
    final value = _arg(args, 'value');
    final policy = _arg(args, 'policy');
    if (type.isEmpty || policy.isEmpty) {
      throw const McpToolError('type 和 policy 不能为空');
    }
    final enabled = _boolArg(args, 'enabled');
    final rules = await _container.read(globalRulesProvider.future);
    final matches = [
      for (final rule in rules)
        if (rule.ruleAction.value == type &&
            (rule.realContent ?? '') == value &&
            (rule.realTarget ?? '') == policy)
          rule,
    ];
    if (matches.isEmpty) {
      throw McpToolError('全局附加规则里没有这条：$type,$value,$policy');
    }
    await _container.read(profileDisabledRuleIdsProvider(profile.id).future);
    final notifier = _container.read(
      profileDisabledRuleIdsProvider(profile.id).notifier,
    );
    for (final rule in matches) {
      if (enabled) {
        notifier.del(rule.id);
      } else {
        notifier.put(rule.id);
      }
    }
    return McpToolOutcome(
      {
        'ok': true,
        'profile': profile.realLabel,
        'rule': {'type': type, 'value': value, 'policy': policy},
        'enabled': enabled,
        'matched': matches.length,
      },
      afterResponse: _applyIfCurrent(profile.id),
    );
  }
}
