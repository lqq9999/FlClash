part of 'mcp.dart';

extension _McpCustomTools on _McpBackend {
  static const _ctReservedNames = {
    'DIRECT',
    'REJECT',
    'REJECT-DROP',
    'COMPATIBLE',
    'PASS',
    'PASS-RULE',
  };
  static const _ctBuiltinTargets = {..._ctReservedNames, 'GLOBAL'};
  static const _ctConfigLimit = 200 * 1024;

  Profile _ctProfile(Map<String, Object?> args, {bool customOnly = false}) {
    final name = _arg(args, 'profile');
    final Profile? profile;
    if (name.isEmpty) {
      profile = _container.read(currentProfileProvider);
      if (profile == null) {
        throw const McpToolError('没有当前订阅，带上 profile 指明订阅名');
      }
    } else {
      profile = _profileByName(name);
      if (profile == null) throw McpToolError('订阅不存在：$name');
    }
    if (customOnly && profile.type != ProfileType.custom) {
      throw McpToolError('「${profile.realLabel}」不是自定义配置');
    }
    return profile;
  }

  void _ctRequireConfirm(Map<String, Object?> args, String what) {
    if (args['confirm'] != true) {
      throw McpToolError('$what 是破坏性操作，带上 confirm: true 再执行');
    }
  }

  bool? _ctBoolOpt(Map<String, Object?> args, String key) {
    final value = args[key];
    if (value == null) return null;
    if (value is! bool) throw McpToolError('$key 只能是 true 或 false');
    return value;
  }

  Object? _ctDeep(Object? value) {
    if (value is Map) {
      return <String, dynamic>{
        for (final entry in value.entries)
          '${entry.key}': _ctDeep(entry.value),
      };
    }
    if (value is List) return [for (final item in value) _ctDeep(item)];
    return value;
  }

  Map<String, dynamic>? _ctAsMap(Object? value, String label) {
    if (value == null) return null;
    if (value is Map) return _ctDeep(value) as Map<String, dynamic>;
    throw McpToolError('$label 必须是对象');
  }

  void _ctApplyIfCurrent(int profileId) {
    if (_container.read(currentProfileIdProvider) == profileId) {
      _container
          .read(setupActionProvider.notifier)
          .applyProfileDebounce(silence: true);
    }
  }

  static const _ctSensitiveKeys = [
    'password',
    'passwd',
    'uuid',
    'private-key',
    'pre-shared-key',
    'psk',
    'auth-key',
    'auth',
    'authentication',
    'secret',
    'token',
    'age-secret-key',
    'authorization',
    'cookie',
    'key',
    'userkey',
    'private-key-passphrase',
    'access-token',
    'refresh-token',
    'client-secret',
    'api-key',
    'apikey',
    'url',
    'obfs-param',
    'protocol-param',
    'short-id',
  ];

  bool _ctSensitiveKey(String key) {
    final normalized = key.toLowerCase().replaceAll('_', '-');
    return _ctSensitiveKeys.contains(normalized) ||
        normalized.endsWith('password') ||
        normalized.endsWith('secret') ||
        normalized.endsWith('token') ||
        normalized.contains('private-key');
  }

  String _ctMaskLine(String line, void Function(int indent) onBlock) {
    final match = RegExp(
      r'^(\s*-?\s*)[\x27\x22]?([A-Za-z0-9_-]+)[\x27\x22]?(\s*:\s*)(.*)$',
    ).firstMatch(line);
    if (match != null && _ctSensitiveKey(match.group(2)!)) {
      final value = match.group(4)!.trim();
      if (value.isEmpty || value.startsWith('|') || value.startsWith('>')) {
        onBlock(match.group(1)!.length);
      }
      return '${match.group(1)}${match.group(2)}${match.group(3)}***';
    }
    final alternatives = [
      for (final key in _ctSensitiveKeys) key.replaceAll('-', '[-_]'),
      r'[A-Za-z0-9_-]*(?:password|secret|token)',
    ].join('|');
    var masked = line.replaceAllMapped(
      RegExp(
        "([{,]\\s*['\"]?(?:$alternatives)['\"]?\\s*:\\s*)([^,}]+)",
        caseSensitive: false,
      ),
      (m) => '${m.group(1)}***',
    );
    masked = masked.replaceAll(RegExp(r'AGE-SECRET-KEY-[A-Z0-9]+'), '***');
    masked = masked.replaceAll(
      RegExp(r'\b(?:ss|ssr|vmess|vless|trojan|hysteria2?|tuic|anytls)://\S+'),
      '***',
    );
    masked = masked.replaceAllMapped(
      RegExp(r'://[^/\s:@]+:[^/\s@]+@'),
      (_) => '://***:***@',
    );
    masked = masked.replaceAllMapped(
      RegExp(
        r'([?&](?:token|key|secret|password|auth|authentication|access[-_]token|api[-_]key|client[-_]secret)=)[^&\s]+',
        caseSensitive: false,
      ),
      (m) => '${m.group(1)}***',
    );
    return masked;
  }

  String _ctMaskYaml(String text) {
    final out = <String>[];
    int? blockIndent;
    for (final line in text.split('\n')) {
      final indent = line.length - line.trimLeft().length;
      final currentBlockIndent = blockIndent;
      if (currentBlockIndent != null) {
        if (line.trim().isEmpty) {
          out.add(line);
          continue;
        }
        if (indent > currentBlockIndent) {
          out.add('${' ' * (currentBlockIndent + 2)}***');
          continue;
        }
        blockIndent = null;
      }
      out.add(_ctMaskLine(line, (value) => blockIndent = value));
    }
    return out.join('\n');
  }

  Map<String, Object?> _ctConfigPayload(
    Profile profile,
    String source,
    String text,
  ) {
    final masked = _ctMaskYaml(text);
    final truncated = masked.length > _ctConfigLimit;
    return {
      'profile': profile.realLabel,
      'type': profile.type.name,
      'source': source,
      'masked': true,
      'lengthChars': text.length,
      'truncated': truncated,
      if (truncated) 'limitChars': _ctConfigLimit,
      'config': truncated ? masked.substring(0, _ctConfigLimit) : masked,
    };
  }

  String _ctRuleField(Map<String, dynamic> item, int index, String key) {
    final value = item[key];
    if (value == null) return '';
    if (value is! String) {
      throw McpToolError('rules[$index] $key 必须是字符串');
    }
    return value.trim();
  }

  Rule _ctParseRule(
    Object? raw,
    int index, {
    required String scope,
    required Profile? profile,
    required Set<String> groupNames,
    required Set<String> nodeNames,
    required bool confirm,
  }) {
    if (raw is! Map) {
      throw McpToolError('rules[$index] 必须是对象，如 {type, value, policy}');
    }
    final item = _ctAsMap(raw, 'rules[$index]')!;
    const ruleKeys = {
      'type',
      'value',
      'policy',
      'ruleProvider',
      'noResolve',
      'src',
    };
    final unknownKeys = item.keys.where((key) => !ruleKeys.contains(key));
    if (unknownKeys.isNotEmpty) {
      throw McpToolError(
        'rules[$index] 未知字段：${unknownKeys.join('、')}'
        '（只认 type/value/policy/ruleProvider/noResolve/src）',
      );
    }
    final type = _ctRuleField(
      item,
      index,
      'type',
    ).toUpperCase().replaceAll('_', '-');
    final action = RuleAction.values
        .where((value) => value.value == type)
        .firstOrNull;
    if (action == null) {
      throw McpToolError(
        'rules[$index] 类型不合法：$type（支持 '
        '${RuleAction.values.where((value) => value != RuleAction.SUB_RULE).map((value) => value.value).join('/')}）',
      );
    }
    if (action == RuleAction.SUB_RULE) {
      throw McpToolError('rules[$index] 不支持 SUB-RULE');
    }
    if ((action == RuleAction.MATCH || action == RuleAction.RULE_SET) &&
        !confirm) {
      throw McpToolError(
        'rules[$index] $type 会截走全部或整组流量，带上 confirm: true 再执行',
      );
    }
    final policy = _ctRuleField(item, index, 'policy');
    if (policy.isEmpty) {
      throw McpToolError('rules[$index] policy 不能为空');
    }
    if (policy.contains(',') || policy.contains(RegExp(r'[\r\n]'))) {
      throw McpToolError('rules[$index] policy 不能带逗号或换行');
    }
    if (!_ctBuiltinTargets.contains(policy) &&
        !groupNames.contains(policy) &&
        !nodeNames.contains(policy)) {
      throw McpToolError('rules[$index] 策略不存在：$policy');
    }
    if (scope == 'global' && nodeNames.contains(policy)) {
      throw McpToolError('rules[$index] 全局规则不能用单节点：$policy');
    }
    final value = _ctRuleField(item, index, 'value');
    final ruleProvider = _ctRuleField(item, index, 'ruleProvider');
    if (value.contains(RegExp(r'[\r\n]')) ||
        ruleProvider.contains(RegExp(r'[\r\n]'))) {
      throw McpToolError('rules[$index] value 不能带换行');
    }
    if (value.contains(',') && !action.hasCommaPayload) {
      throw McpToolError('rules[$index] value 不能带逗号');
    }
    if (action == RuleAction.MATCH && value.isNotEmpty) {
      throw McpToolError('rules[$index] MATCH 规则不要填 value');
    }
    if (action == RuleAction.RULE_SET &&
        value.isEmpty &&
        ruleProvider.isEmpty) {
      throw McpToolError('rules[$index] RULE-SET 要填 value 或 ruleProvider');
    }
    if (action != RuleAction.MATCH &&
        action != RuleAction.RULE_SET &&
        value.isEmpty) {
      throw McpToolError('rules[$index] value 不能为空');
    }
    if (action != RuleAction.RULE_SET && ruleProvider.isNotEmpty) {
      throw McpToolError('rules[$index] 只有 RULE-SET 能填 ruleProvider');
    }
    final noResolve = _ctBoolOpt(item, 'noResolve') ?? false;
    final src = _ctBoolOpt(item, 'src') ?? false;
    if ((noResolve || src) && !action.hasParams) {
      throw McpToolError('rules[$index] $type 不支持 noResolve/src 参数');
    }
    final rule = Rule(
      id: snowflake.id,
      profileId: profile?.id,
      ruleAction: action,
      content: switch (action) {
        RuleAction.MATCH || RuleAction.RULE_SET => null,
        _ => value,
      },
      ruleTarget: policy,
      ruleProvider: action == RuleAction.RULE_SET
          ? (ruleProvider.isEmpty ? value : ruleProvider)
          : null,
      noResolve: noResolve,
      src: src,
    );
    if (rule.payloadError case final error?) {
      throw McpToolError('rules[$index] 内容不合法：${error.name}');
    }
    return rule;
  }

  Future<void> _ctWriteRules(
    String scope,
    Profile? profile,
    List<Rule> fresh,
  ) async {
    if (scope == 'global') {
      final sub = _container.listen(globalRulesProvider, (_, _) {});
      try {
        final current = await _container.read(globalRulesProvider.future);
        final known = {for (final rule in current) rule.rawValue};
        _container.read(globalRulesProvider.notifier).putAll([
          for (final rule in fresh)
            if (!known.contains(rule.rawValue)) rule,
        ]);
      } finally {
        sub.close();
      }
      _container.read(setupActionProvider.notifier).applyIfGlobalRulesUsed();
    } else {
      final provider = profileRulesProvider(profile!.id);
      final sub = _container.listen(provider, (_, _) {});
      try {
        final current = await _container.read(provider.future);
        final known = {for (final rule in current) rule.rawValue};
        _container.read(provider.notifier).putAll([
          for (final rule in fresh)
            if (!known.contains(rule.rawValue)) rule,
        ]);
      } finally {
        sub.close();
      }
      _ctApplyIfCurrent(profile.id);
    }
  }

  Future<McpToolOutcome> _addRules(Map<String, Object?> args) async {
    final scope = _scope(args);
    final rawRules = args['rules'];
    if (rawRules is! List || rawRules.isEmpty) {
      throw const McpToolError('rules 必须是非空数组');
    }
    if (rawRules.length > 1000) {
      throw const McpToolError('一次最多添加 1000 条规则');
    }
    final profile = scope == 'current'
        ? _container.read(currentProfileProvider)
        : null;
    if (scope == 'current' && profile == null) {
      throw const McpToolError('当前没有选中订阅');
    }
    final policies = await _rules.policies();
    final groupNames = {for (final group in policies.groups) group.name};
    final nodeNames = {for (final node in policies.nodes) node.name};
    final parsed = [
      for (final (index, raw) in rawRules.indexed)
        _ctParseRule(
          raw,
          index,
          scope: scope,
          profile: profile,
          groupNames: groupNames,
          nodeNames: nodeNames,
          confirm: args['confirm'] == true,
        ),
    ];
    final existing = scope == 'global'
        ? await _container.read(globalRulesProvider.future)
        : await _container.read(profileRulesProvider(profile!.id).future);
    final seen = {for (final rule in existing) rule.rawValue};
    final fresh = [
      for (final rule in parsed)
        if (seen.add(rule.rawValue)) rule,
    ];
    return McpToolOutcome(
      {
        'ok': true,
        'scope': scope,
        'profile': profile?.realLabel,
        'added': fresh.length,
        'skippedDuplicates': parsed.length - fresh.length,
        'rules': [for (final rule in fresh) rule.rawValue],
      },
      afterResponse: fresh.isEmpty
          ? null
          : () => _deferred(() => _ctWriteRules(scope, profile, fresh)),
    );
  }

  Map<String, Object?> _ctGroupJson(ProxyGroup group) {
    final definition = group.definition;
    return {
      'name': group.name,
      'type': group.type.value,
      'memberCount': (group.proxies?.length ?? 0) + (group.use?.length ?? 0),
      'members': group.proxies ?? const <String>[],
      'use': group.use ?? const <String>[],
      'options': {
        for (final entry in definition.entries)
          if (!const {'name', 'type', 'proxies', 'use'}.contains(entry.key))
            entry.key: entry.value,
      },
    };
  }

  Future<Map<String, Object?>> _listCustomGroups(
    Map<String, Object?> args,
  ) async {
    final profile = _ctProfile(args, customOnly: true);
    final groups = await _container.read(
      proxyGroupsProvider(profile.id).future,
    );
    return {
      'profile': profile.realLabel,
      'count': groups.length,
      'groups': [for (final group in groups) _ctGroupJson(group)],
    };
  }

  String _ctCopiedName(String name, Set<String> taken) {
    var base = name.replaceFirst(RegExp(r'-\d{2,}$'), '');
    if (base.length > 61) base = base.substring(0, 61);
    var index = 1;
    while (!taken.add('$base-${index.toString().padLeft(2, '0')}')) {
      index++;
    }
    return '$base-${index.toString().padLeft(2, '0')}';
  }

  bool _ctLoopsTo(
    String start,
    String target,
    Map<String, List<String>> edges,
  ) {
    final seen = <String>{};
    final stack = [start];
    while (stack.isNotEmpty) {
      final name = stack.removeLast();
      if (name == target) return true;
      if (!seen.add(name)) continue;
      stack.addAll(edges[name] ?? const []);
    }
    return false;
  }

  String _ctStringArg(Map<String, Object?> args, String key) {
    final value = args[key];
    if (value == null) return '';
    if (value is! String) throw McpToolError('$key 必须是字符串');
    return value.trim();
  }

  void _ctCheckGroupName(String name) {
    if (name.isEmpty) throw const McpToolError('组名不能为空');
    if (name.contains(',') || name.contains(RegExp(r'[\r\n]'))) {
      throw McpToolError('组名不能带逗号或换行：$name');
    }
    if (name.length > 64) throw const McpToolError('组名最长 64 字');
    if (_ctReservedNames.contains(name)) {
      throw McpToolError('组名是保留名：$name');
    }
  }

  void _ctAddUnique(List<String> list, String name) {
    if (!list.contains(name)) list.add(name);
  }

  void _ctParseMembers(
    Map<String, dynamic> groupArg,
    Map<String, dynamic> base,
  ) {
    final proxies = <String>[];
    final use = <String>[];
    final filters = <String>[];
    final excludeFilters = <String>[];
    bool? includeAllProxies;
    bool? includeAllProviders;
    final memberOrder = <(String, String)>[];
    void addMember(String kind, String memberName) {
      switch (kind) {
        case 'proxy':
          if (memberName == 'GLOBAL') {
            throw const McpToolError('成员不能是 GLOBAL');
          }
          _ctAddUnique(proxies, memberName);
          memberOrder.add((kind, memberName));
        case 'provider':
          _ctAddUnique(use, memberName);
          memberOrder.add((kind, memberName));
        case 'filter' || 'excludefilter':
          if (memberName.split('`').any((part) => part.length > 1024)) {
            throw const McpToolError('filter 每段最长 1024 字');
          }
          _ctAddUnique(
            kind == 'filter' ? filters : excludeFilters,
            memberName,
          );
        case 'allproxies':
          includeAllProxies = true;
        case 'allproviders':
          includeAllProviders = true;
        default:
          throw McpToolError(
            '成员 kind 不合法：$kind'
            '（proxy/provider/filter/exclude-filter/all-proxies/all-providers）',
          );
      }
    }

    final members = groupArg['members'];
    if (members != null) {
      if (members is! List) {
        throw const McpToolError('group.members 必须是数组');
      }
      for (final member in members) {
        if (member is String) {
          if (member.trim().isEmpty) {
            throw const McpToolError('group.members 里有空成员名');
          }
          addMember('proxy', member.trim());
        } else if (member is Map) {
          final rawKind = member['kind'];
          if (rawKind != null && rawKind is! String) {
            throw const McpToolError('group.members 成员 kind 必须是字符串');
          }
          final kind = (rawKind as String? ?? 'proxy')
              .trim()
              .toLowerCase()
              .replaceAll('-', '')
              .replaceAll('_', '');
          final rawName = member['name'];
          if (rawName != null && rawName is! String) {
            throw const McpToolError('group.members 成员 name 必须是字符串');
          }
          final memberName = (rawName as String? ?? '').trim();
          if (memberName.isEmpty &&
              kind != 'allproxies' &&
              kind != 'allproviders') {
            throw const McpToolError('group.members 对象成员要带 name');
          }
          addMember(kind, memberName);
        } else {
          throw const McpToolError(
            'group.members 成员只能是字符串或 {kind, name} 对象',
          );
        }
      }
    }
    for (final key in const ['proxies', 'use']) {
      final values = groupArg[key];
      if (values == null) continue;
      if (values is! List) throw McpToolError('group.$key 必须是数组');
      for (final value in values) {
        if (value is! String || value.trim().isEmpty) {
          throw McpToolError('group.$key 里每一项都必须是非空字符串');
        }
        addMember(key == 'proxies' ? 'proxy' : 'provider', value.trim());
      }
    }
    var seenProxies = 0;
    final usePosition = <String, int>{};
    for (final (kind, memberName) in memberOrder) {
      if (kind == 'proxy') {
        seenProxies++;
      } else if (seenProxies < proxies.length) {
        usePosition[memberName] = seenProxies;
      }
    }
    base['proxies'] = proxies.isEmpty ? null : proxies;
    base['use'] = use.isEmpty ? null : use;
    base['use-position'] = usePosition.isEmpty ? null : usePosition;
    base['filter'] = filters.isEmpty ? null : filters.join('`');
    base['exclude-filter'] = excludeFilters.isEmpty
        ? null
        : excludeFilters.join('`');
    base['include-all-proxies'] = includeAllProxies;
    base['include-all-providers'] = includeAllProviders;
    base['memberLayout'] = null;
  }

  void _ctValidateGroupOptions(
    Map<String, dynamic> options,
    Map<String, dynamic> base,
  ) {
    const numericKeys = {
      'interval',
      'timeout',
      'max-failed-times',
      'tolerance',
    };
    const boolKeys = {
      'lazy',
      'disable-udp',
      'hidden',
      'include-all-proxies',
      'include-all-providers',
    };
    const stringKeys = {
      'url',
      'filter',
      'exclude-filter',
      'exclude-type',
      'expected-status',
      'empty-fallback',
      'policy-priority',
      'default-selected',
      'strategy',
      'hash-key',
      'icon',
    };
    for (final entry in options.entries) {
      final value = entry.value;
      if (numericKeys.contains(entry.key)) {
        if (value != null &&
            (value is! num ||
                value != value.truncate() ||
                value < 0 ||
                value > 0x7FFFFFFF)) {
          throw McpToolError('group.options.${entry.key} 必须是非负整数');
        }
      } else if (boolKeys.contains(entry.key)) {
        if (value != null && value is! bool) {
          throw McpToolError('group.options.${entry.key} 只能是 true 或 false');
        }
      } else if (stringKeys.contains(entry.key)) {
        if (value != null && value is! String) {
          throw McpToolError('group.options.${entry.key} 必须是字符串');
        }
        if ((entry.key == 'filter' || entry.key == 'exclude-filter') &&
            value is String &&
            value.split('`').any((part) => part.length > 1024)) {
          throw McpToolError('group.options.${entry.key} 每段最长 1024 字');
        }
      } else if (entry.key == 'use-position') {
        if (value != null &&
            (value is! Map ||
                value.values.any(
                  (item) =>
                      item is! num || item != item.truncate() || item < 0,
                ))) {
          throw const McpToolError(
            'group.options.use-position 必须是名字到非负整数的对象',
          );
        }
      } else {
        throw McpToolError(
          'group.options 不支持的键：${entry.key}'
          '（支持 ${[...numericKeys, ...boolKeys, ...stringKeys, 'use-position'].join('/')}，null 表示清除）',
        );
      }
      base[entry.key] = value;
    }
  }

  Future<void> _ctValidateFilters(List<String?> patterns) async {
    final parts = [
      for (final pattern in patterns)
        if (pattern != null)
          for (final part in pattern.split('`'))
            if (part.isNotEmpty) part,
    ];
    if (parts.isEmpty) return;
    for (final part in parts) {
      if (part.length > 1024) {
        throw const McpToolError('filter 最长 1024 字');
      }
    }
    try {
      final issues = await _container
          .read(coreHandlerProvider)
          .validateFilters(parts);
      if (issues.isNotEmpty) {
        final first = issues.entries.first;
        throw McpToolError('filter 正则不合法：${parts[first.key]}（${first.value}）');
      }
    } on McpToolError {
      rethrow;
    } catch (_) {
      for (final part in parts) {
        try {
          RegExp(part);
        } catch (_) {
          throw McpToolError('filter 正则不合法：$part');
        }
      }
    }
  }
}
