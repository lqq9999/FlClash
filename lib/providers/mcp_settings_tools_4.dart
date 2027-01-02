part of 'mcp.dart';

extension _McpSettingsTools4 on _McpBackend {
  McpToolOutcome _writeOverride<M>(
    String scope,
    String section,
    _OverrideAccess<M> access,
    Map<String, _OverrideField<M>> fields,
    List<String> available,
    Map<String, String> aliases,
    M defaults,
    String key,
    Object? value,
  ) {
    final path = _resolveOverrideKey(section, aliases, available, key);
    final field = fields[path]!;
    final effective = value ?? field.read(defaults);
    final validated = field.write(access.readModel(), effective);
    return McpToolOutcome(
      {
        'ok': true,
        'scope': scope,
        'section': section,
        'key': path,
        'overridden': value != null,
        'value': field.read(validated),
        'appliedAfterResponse': true,
      },
      afterResponse: () => _deferred(() async {
        access.update(
          (model) => field.write(model, effective),
          (keys) => value == null
              ? keys.difference({path})
              : {...keys, path},
        );
      }),
    );
  }

  List<String> get _visibleUserAgents {
    final saved = _container.read(appSettingProvider).userAgents;
    final selected = _container.read(patchClashConfigProvider).globalUa;
    return {...saved, ?selected}.toList();
  }

  McpToolOutcome _manageUserAgents(Map<String, Object?> args) {
    final action = _arg(args, 'action').toLowerCase();
    final entries = _visibleUserAgents;
    final selected = _container.read(patchClashConfigProvider).globalUa;
    Map<String, Object?> listing(List<String> userAgents, String? current) => {
      'ok': true,
      'userAgents': userAgents,
      'selected': current,
    };
    void save(List<String> userAgents) {
      _container
          .read(appSettingProvider.notifier)
          .update((state) => state.copyWith(userAgents: userAgents));
    }

    void select(String? userAgent) {
      _container
          .read(patchClashConfigProvider.notifier)
          .update((state) => state.copyWith(globalUa: userAgent));
    }

    switch (action) {
      case '' || 'list':
        return McpToolOutcome(listing(entries, selected));
      case 'add':
        final userAgent = _arg(args, 'ua');
        if (userAgent.isEmpty) throw const McpToolError('ua 不能为空');
        if (userAgent.length > 512 ||
            userAgent.contains(RegExp(r'[\r\n]'))) {
          throw const McpToolError('ua 最长 512 字且只能单行');
        }
        if (entries.contains(userAgent)) {
          throw McpToolError('这个 UA 已经有了：$userAgent');
        }
        final next = [...entries, userAgent];
        save(next);
        return McpToolOutcome(listing(next, selected));
      case 'delete':
        final userAgent = _arg(args, 'ua');
        if (!entries.contains(userAgent)) {
          throw McpToolError('没有这个 UA：$userAgent');
        }
        final next = [...entries]..remove(userAgent);
        final wasSelected = selected == userAgent;
        return McpToolOutcome(
          listing(next, wasSelected ? null : selected),
          afterResponse: () => _deferred(() async {
            save(next);
            if (wasSelected) select(null);
          }),
        );
      case 'select':
        final raw = args['ua'];
        final userAgent = raw == null ? '' : _arg(args, 'ua');
        if (userAgent.isEmpty || userAgent == 'default') {
          return McpToolOutcome(
            listing(entries, null),
            afterResponse: () => _deferred(() async => select(null)),
          );
        }
        if (!entries.contains(userAgent)) {
          throw McpToolError('没有这个 UA，先用 action=add 添加：$userAgent');
        }
        return McpToolOutcome(
          listing(entries, userAgent),
          afterResponse: () => _deferred(() async => select(userAgent)),
        );
      default:
        throw const McpToolError('action 只能是 list / add / delete / select');
    }
  }

  Future<Map<String, Object?>> _manageFilters(
    Map<String, Object?> args,
  ) async {
    final action = _arg(args, 'action').toLowerCase();
    final filters = _container.read(appSettingProvider).filters;
    Map<String, Object?> listing(List<Filter> next) => {
      'ok': true,
      'filters': [
        for (final filter in next)
          {'label': filter.label, 'regex': filter.regex},
      ],
    };
    void save(List<Filter> next) {
      _container
          .read(appSettingProvider.notifier)
          .update((state) => state.copyWith(filters: next));
    }

    switch (action) {
      case '' || 'list':
        return listing(filters);
      case 'add':
        final label = _arg(args, 'label');
        final regex = _arg(args, 'regex');
        if (label.isEmpty) throw const McpToolError('label 不能为空');
        if (regex.isEmpty) throw const McpToolError('regex 不能为空');
        if (label.length > 1024 || regex.length > 1024) {
          throw const McpToolError('label 和 regex 最长 1024 字');
        }
        if (filters.any((filter) => filter.label == label)) {
          throw McpToolError('已经有叫「$label」的过滤器了');
        }
        try {
          final issues = await _container
              .read(coreHandlerProvider)
              .validateFilters([regex]);
          final issue = issues[0];
          if (issue != null) throw McpToolError('正则不合法：$issue');
        } on McpToolError {
          rethrow;
        } catch (_) {}
        final next = [...filters, Filter(label: label, regex: regex)];
        save(next);
        return listing(next);
      case 'delete':
        final label = _arg(args, 'label');
        if (!filters.any((filter) => filter.label == label)) {
          throw McpToolError('没有叫「$label」的过滤器');
        }
        final next = [
          for (final filter in filters)
            if (filter.label != label) filter,
        ];
        save(next);
        return listing(next);
      default:
        throw const McpToolError('action 只能是 list / add / delete');
    }
  }
}
