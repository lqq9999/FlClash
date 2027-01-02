part of 'mcp.dart';

extension _McpSystemTools3 on _McpBackend {
  Map<String, Object?> _listDnsQueries(Map<String, Object?> args) {
    final limit = _limitArg(args, 100, 500);
    final query = _arg(args, 'query').toLowerCase();
    final all = _container.read(dnsQueriesProvider).list;
    final matched = [
      for (final item in all.reversed)
        if (query.isEmpty ||
            item.domain.toLowerCase().contains(query) ||
            item.upstream.toLowerCase().contains(query) ||
            item.error.toLowerCase().contains(query) ||
            item.answers.any(
              (answer) => answer.toLowerCase().contains(query),
            ))
          item,
    ];
    return {
      'count': matched.length,
      'queries': [
        for (final item in matched.take(limit))
          {
            'time': item.time.toIso8601String(),
            'domain': item.domain,
            'type': item.type,
            'initiator': item.initiator?.name,
            'upstream': item.upstream.contains('://')
                ? _maskedUrl(item.upstream)
                : _redactText(item.upstream),
            'cached': item.cached,
            'answers': item.answers,
            'rcode': item.rcode,
            'error': _truncate(_redactText(item.error), 500),
            'delayMs': item.delay,
          },
      ],
    };
  }

  Future<Map<String, Object?>> _listHttpExchanges(
    Map<String, Object?> args,
  ) async {
    final limit = _limitArg(args, 50, 200);
    final MitmQueryPage page;
    try {
      page = await _container
          .read(coreHandlerProvider)
          .api
          .queryMitmExchanges(limit: limit);
    } catch (e) {
      throw McpToolError('读 HTTP 抓包列表失败（内核未运行？）：${_safeError(e)}');
    }
    return {
      'capturing': page.capturing,
      'held': page.held,
      'matched': page.matched,
      'exchanges': [
        for (final item in page.exchanges)
          {
            'id': item.id,
            'time': item.start.toIso8601String(),
            'pending': item.pending,
            'durationMs': item.duration,
            'method': item.method,
            'url': _urlNoQuery(item.url),
            'host': item.host,
            'status': item.status,
            'contentType': item.contentType,
            'kind': item.kind,
            'requestSize': item.requestSize,
            'responseSize': item.responseSize,
            'error': _truncate(_redactText(item.error), 500),
            'rewritten': item.rewritten,
            'actionKinds': item.actionKinds,
            'answer': item.answer,
            'app': item.app?.process,
          },
      ],
    };
  }

  Map<String, Object?> _searchLogs(Map<String, Object?> args) {
    final query = _arg(args, 'query');
    if (query.isEmpty) throw const McpToolError('query 不能为空');
    final limit = _limitArg(args, 100, 500);
    final level = _arg(args, 'level').toLowerCase();
    final needle = query.toLowerCase();
    final matched = [
      for (final log in _container.read(logsProvider).list)
        if ((level.isEmpty || log.logLevel.name == level) &&
            log.payload.toLowerCase().contains(needle))
          log,
    ];
    final tail = matched.length <= limit
        ? matched
        : matched.sublist(matched.length - limit);
    return {
      'count': matched.length,
      'logs': [
        for (final log in tail)
          {
            'time': log.dateTime,
            'level': log.logLevel.name,
            'payload': _truncate(_redactText(log.payload), 4000),
          },
      ],
    };
  }

  Future<Map<String, Object?>> _checkUpdate() async {
    final channel = _container.read(appSettingProvider).updateChannel;
    final state = _container.read(appUpdateStateProvider);
    final base = {'current': version, 'channel': channel.name};
    switch (state) {
      case UpdateReady(:final tag):
        return {...base, 'hasUpdate': true, 'latest': tag, 'downloaded': true};
      case UpdateDownloading(:final tag, :final received, :final total):
        return {
          ...base,
          'hasUpdate': true,
          'latest': tag,
          'downloading': true,
          'received': received,
          'total': total,
        };
      case UpdateChecking() || UpdatePrompted():
        return {...base, 'checking': true, 'hasUpdate': null};
      case UpdateIdle():
        break;
    }
    if (_McpSystemTools._checkingUpdate) {
      return {...base, 'checking': true, 'hasUpdate': null};
    }
    _McpSystemTools._checkingUpdate = true;
    try {
      final release = await request
          .checkForUpdate(channel, installedVersion: version)
          .timeout(const Duration(seconds: 30));
      return {
        ...base,
        'hasUpdate': release != null,
        'latest': release?['tag_name'],
        'name': release?['name'],
        'publishedAt': release?['published_at'],
        'downloaded': false,
      };
    } on TimeoutException {
      throw const McpToolError('检查更新超时（30 秒）');
    } catch (e) {
      throw McpToolError('检查更新失败：${_safeError(e)}');
    } finally {
      _McpSystemTools._checkingUpdate = false;
    }
  }

  McpToolOutcome _installUpdate(Map<String, Object?> args) {
    _requireConfirm(args, '安装已下载的更新');
    final state = _container.read(appUpdateStateProvider);
    if (state is! UpdateReady) {
      throw const McpToolError('没有已下载好的更新，先在 App 里检查并下载');
    }
    final tag = state.tag;
    return McpToolOutcome(
      {'ok': true, 'installing': tag},
      afterResponse: () => _deferredLogged('安装更新', () async {
        final now = _container.read(appUpdateStateProvider);
        if (now is! UpdateReady || now.tag != tag) {
          throw const McpToolError('待安装更新已变化，放弃安装');
        }
        await _container.read(updateActionProvider.notifier).install();
      }),
    );
  }

  Future<Map<String, Object?>> _releaseMemory() async {
    try {
      await _container.read(coreHandlerProvider).api.releaseMemory();
    } catch (e) {
      throw McpToolError('释放内存失败（内核未运行？）：${_safeError(e)}');
    }
    return {'ok': true};
  }

  Map<String, Object?> _usageSumJson(UsageSum sum) => {
    'up': sum.up,
    'down': sum.down,
    'total': sum.total,
    'proxyUp': sum.proxyUp,
    'proxyDown': sum.proxyDown,
    'directUp': sum.directUp,
    'directDown': sum.directDown,
  };

  Future<Map<String, Object?>> _getUsage(Map<String, Object?> args) async {
    final period = switch (_arg(args, 'period').toLowerCase()) {
      '' || 'day' => UsagePeriod.day,
      'week' => UsagePeriod.week,
      'month' => UsagePeriod.month,
      _ => throw const McpToolError('period 只能是 day/week/month'),
    };
    final rawOffset = args['offset'];
    final offset = rawOffset == null ? 0 : _intValue(rawOffset, 'offset');
    final maxOffset = switch (period) {
      UsagePeriod.day => 3660,
      UsagePeriod.week => 520,
      UsagePeriod.month => 120,
    };
    if (offset < 0 || offset > maxOffset) {
      throw McpToolError('offset 必须在 0-$maxOffset 之间（0=当前周期）');
    }
    try {
      await _container.read(usageActionProvider.notifier).collect();
    } catch (_) {}
    final range = UsageRange(period, offset, DateTime.now());
    final List<Map<String, Object?>> bars;
    final UsageSum total;
    if (period == UsagePeriod.day) {
      final hours = await _friendly(
        '读用量失败',
        () => usageDatabase.hours(range.from),
      );
      bars = [
        for (var hour = 0; hour < range.barCount; hour++)
          {'hour': hour, ..._usageSumJson(hours[hour] ?? const UsageSum())},
      ];
      total = hours.values.fold(const UsageSum(), (sum, item) => sum + item);
    } else {
      final days = await _friendly(
        '读用量失败',
        () => usageDatabase.days(range.from, range.to),
      );
      bars = [
        for (var index = 0; index < range.barCount; index++)
          {
            'date': range.dateOfBar(index).toIso8601String().substring(0, 10),
            ..._usageSumJson(
              days[usageDay(range.dateOfBar(index))] ?? const UsageSum(),
            ),
          },
      ];
      total = days.values.fold(const UsageSum(), (sum, item) => sum + item);
    }
    Future<List<Map<String, Object?>>> top(UsageDimension dimension) async {
      final rows = await _friendly(
        '读用量排行失败',
        () => usageDatabase.ranking(
          dimension,
          range.from,
          range.to,
          limit: 5,
        ),
      );
      return [
        for (final row in rows)
          {'name': row.name, 'up': row.up, 'down': row.down},
      ];
    }

    final (topApps, topDomains, topNodes) = await (
      top(UsageDimension.app),
      top(UsageDimension.domain),
      top(UsageDimension.node),
    ).wait;
    return {
      'period': period.name,
      'offset': offset,
      'from': range.first.toIso8601String().substring(0, 10),
      'to': range.last.toIso8601String().substring(0, 10),
      'statisticsEnabled': _container
          .read(appSettingProvider)
          .trafficStatistics,
      'total': _usageSumJson(total),
      'bars': bars,
      'topApps': topApps,
      'topDomains': topDomains,
      'topNodes': topNodes,
    };
  }

  Future<Map<String, Object?>> _getServiceStatus(
    Map<String, Object?> args,
  ) async {
    final refresh = _optBool(args, 'refresh') ?? false;
    final targets = _container.read(enabledServiceTargetsProvider);
    String? note;
    if (refresh && targets.isNotEmpty) {
      final before = _container.read(serviceStatusProvider);
      final seenProbing = <Object>{
        for (final target in targets)
          if (before.entryOf(target).phase.name == 'probing') target,
      };
      final beforeChecked = <Object, DateTime?>{
        for (final target in targets)
          target: before.entryOf(target).value?.checkedAt,
      };
      _container.read(serviceStatusProvider.notifier).refresh(targets);
      final live = _container.read(routeTrackerProvider).live;
      final visible = _container.read(appVisibleProvider);
      if (!live || !visible) {
        note = !visible
            ? 'App 不在前台，检测已排队，回前台后自动跑'
            : '当前路由未就绪，检测已排队，就绪后自动跑';
      } else {
        final deadline = DateTime.now().add(const Duration(seconds: 25));
        while (DateTime.now().isBefore(deadline)) {
          final state = _container.read(serviceStatusProvider);
          var settled = true;
          for (final target in targets) {
            final entry = state.entryOf(target);
            if (entry.phase.name == 'probing') seenProbing.add(target);
            final done =
                (entry.phase.name == 'fresh' ||
                    entry.phase.name == 'failed') &&
                (seenProbing.contains(target) ||
                    entry.value?.checkedAt != beforeChecked[target]);
            if (!done) settled = false;
          }
          if (settled) break;
          await Future<void>.delayed(const Duration(milliseconds: 200));
        }
      }
    }
    final state = _container.read(serviceStatusProvider);
    var pending = note != null;
    final services = <Map<String, Object?>>[];
    for (final target in targets) {
      final entry = state.entryOf(target);
      final check = entry.value;
      if (entry.phase.name != 'fresh' && entry.phase.name != 'failed') {
        pending = true;
      }
      services.add({
        'id': target.id,
        'label': target.label,
        'phase': entry.phase.name,
        'status': check?.status.id,
        'delayMs': check?.delay,
        'region': check?.region,
        'ip': check?.ip,
        'node': check?.node,
        'checkedAt': check?.checkedAt?.toIso8601String(),
      });
    }
    return {
      'refreshing': pending,
      if (note != null) 'note': note,
      'services': services,
    };
  }

  String _manageAction(Map<String, Object?> args) {
    final action = _arg(args, 'action').toLowerCase();
    if (!const {'list', 'add', 'delete', 'refresh'}.contains(action)) {
      throw const McpToolError('action 只能是 list/add/delete/refresh');
    }
    return action;
  }

  String _manageUrl(Map<String, Object?> args) {
    final url = _arg(args, 'url');
    if (url.isEmpty) throw const McpToolError('url 不能为空');
    if (url.length > TextInputLimits.url) {
      throw McpToolError('url 不能超过 ${TextInputLimits.url} 个字符');
    }
    if (!url.isUrl) {
      throw const McpToolError('url 不是有效的 http/https/ftp 链接');
    }
    return url;
  }

  Map<String, Object?> _ruleProviderJson(ClashProvider provider) => {
    'name': provider.label,
    'remote': provider.isRemote,
    'urlHost': _maskedUrl(provider.url),
    'behavior': provider.behavior.name,
    'format': provider.format.name,
  };

  Future<Object?> _manageRuleProviders(Map<String, Object?> args) async {
    final action = _manageAction(args);
    final providers = await _ruleProviders();
    switch (action) {
      case 'list':
        return {
          'count': providers.length,
          'ruleProviders': [
            for (final provider in providers) _ruleProviderJson(provider),
          ],
        };
      case 'add':
        final url = _manageUrl(args);
        var name = _arg(args, 'name');
        _checkManageName(name);
        if (providers.any((item) => item.url == url)) {
          throw const McpToolError('这个 URL 已经添加过了');
        }
        if (name.isEmpty) {
          name = uniqueLabelFor(
            _autoStem(url.urlFileName.fileStem, '规则提供者'),
            fallback: '规则提供者',
            taken: (label) => providers.any((item) => item.label == label),
          );
        } else if (providers.any((item) => item.label == name)) {
          throw McpToolError('已有同名规则提供者：$name');
        }
        final label = name;
        return McpToolOutcome(
          {
            'ok': true,
            'name': label,
            'urlHost': _maskedUrl(url),
            'note': '已排队添加，失败看 App 提示或日志',
          },
          afterResponse: () => _deferredLogged('添加规则提供者', () async {
            final now = await _ruleProviders();
            if (now.any((item) => item.url == url || item.label == label)) {
              throw const McpToolError('同名或同 URL 规则提供者已存在，放弃添加');
            }
            await _container
                .read(clashProvidersActionProvider.notifier)
                .putProvider(ClashProvider.create(label: label, url: url));
          }),
        );
      case 'delete':
        _requireConfirm(args, '删除规则提供者');
        final name = _arg(args, 'name');
        final provider = providers
            .where((item) => item.label == name)
            .firstOrNull;
        if (provider == null) throw McpToolError('没有这个规则提供者：$name');
        return McpToolOutcome(
          {'ok': true, 'deleted': name},
          afterResponse: () => _deferredLogged('删除规则提供者', () async {
            final now = (await _ruleProviders())
                .where((item) => item.id == provider.id)
                .firstOrNull;
            if (now == null ||
                now.label != provider.label ||
                now.url != provider.url) {
              throw const McpToolError('规则提供者已变化，放弃删除');
            }
            _container
                .read(clashProvidersActionProvider.notifier)
                .delProvider(now);
          }),
        );
      default:
        final name = _arg(args, 'name');
        final provider = providers
            .where((item) => item.label == name)
            .firstOrNull;
        if (provider == null) throw McpToolError('没有这个规则提供者：$name');
        if (!provider.isRemote) {
          throw McpToolError('「$name」是本地规则提供者，没有来源 URL 可刷新');
        }
        try {
          await _container
              .read(resourcesActionProvider.notifier)
              .updateRuleProvider(provider);
        } catch (e) {
          throw McpToolError(
            '刷新规则提供者失败：${_safeError(e, [provider.url])}',
          );
        }
        return {'ok': true, 'refreshed': name};
    }
  }

  Map<String, Object?> _scriptJson(Script script) => {
    'name': script.label,
    'remote': script.url != null,
    'urlHost': _maskedUrl(script.url),
    'lastUpdateTime': script.lastUpdateTime.toIso8601String(),
  };

  Future<Object?> _manageScripts(Map<String, Object?> args) async {
    final action = _manageAction(args);
    final scripts = await _scripts();
    switch (action) {
      case 'list':
        return {
          'count': scripts.length,
          'scripts': [for (final script in scripts) _scriptJson(script)],
        };
      case 'add':
        final url = _manageUrl(args);
        var name = _arg(args, 'name');
        _checkManageName(name);
        if (name.isEmpty) {
          name = scripts.uniqueLabel(
            _autoStem(url.urlFileName.fileStem, '脚本'),
            fallback: '脚本',
          );
        } else if (scripts.hasLabel(name)) {
          throw McpToolError('已有同名脚本：$name');
        }
        final String text;
        try {
          final response = await request.getTextResponseForUrl(url);
          text = response.data ?? '';
        } catch (e) {
          throw McpToolError('下载脚本失败：${_safeError(e, [url])}');
        }
        final label = name;
        return McpToolOutcome(
          {
            'ok': true,
            'name': label,
            'urlHost': _maskedUrl(url),
            'note': '已排队保存，失败看 App 提示或日志',
          },
          afterResponse: () => _deferredLogged('添加脚本', () async {
            if ((await _scripts()).hasLabel(label)) {
              throw const McpToolError('同名脚本已存在，放弃添加');
            }
            final saved = await _container
                .read(scriptsActionProvider.notifier)
                .save(label, text, url: url);
            if (!saved) throw const McpToolError('脚本保存失败');
          }),
        );
      case 'delete':
        _requireConfirm(args, '删除脚本');
        final name = _arg(args, 'name');
        final script = scripts.where((item) => item.label == name).firstOrNull;
        if (script == null) throw McpToolError('没有这个脚本：$name');
        return McpToolOutcome(
          {'ok': true, 'deleted': name},
          afterResponse: () => _deferredLogged('删除脚本', () async {
            final now = (await _scripts())
                .where((item) => item.id == script.id)
                .firstOrNull;
            if (now == null ||
                now.label != script.label ||
                now.url != script.url ||
                now.lastUpdateTime != script.lastUpdateTime) {
              throw const McpToolError('脚本已变化，放弃删除');
            }
            await _container
                .read(scriptsActionProvider.notifier)
                .deleteScript(now.id);
          }),
        );
      default:
        final name = _arg(args, 'name');
        final script = scripts.where((item) => item.label == name).firstOrNull;
        if (script == null) throw McpToolError('没有这个脚本：$name');
        if (script.url == null) {
          throw McpToolError('「$name」是本地脚本，没有来源 URL 可刷新');
        }
        try {
          final saved = await _container
              .read(scriptsActionProvider.notifier)
              .changeUrl(script, script.url!);
          if (!saved) {
            throw const McpToolError('脚本已变化，刷新未生效，重新列一下再试');
          }
        } on McpToolError {
          rethrow;
        } catch (e) {
          throw McpToolError(
            '刷新脚本失败：${_safeError(e, [script.url!])}',
          );
        }
        return {'ok': true, 'refreshed': name};
    }
  }

  Map<String, Object?> _iconSetJson(IconSet set) => {
    'name': set.name,
    'remote': set.isRemote,
    'urlHost': _maskedUrl(set.url),
    'icons': set.icons.length,
    'lastUpdateTime': set.lastUpdateTime?.toIso8601String(),
  };

  Future<Object?> _manageIconSets(Map<String, Object?> args) async {
    final action = _manageAction(args);
    final sets = await _iconSets();
    switch (action) {
      case 'list':
        return {
          'count': sets.length,
          'iconSets': [for (final set in sets) _iconSetJson(set)],
        };
      case 'add':
        final url = _manageUrl(args);
        var name = _arg(args, 'name');
        _checkManageName(name);
        if (name.isNotEmpty && sets.any((item) => item.name == name)) {
          throw McpToolError('已有同名图标集：$name');
        }
        if (name.isEmpty && _isTokenLike(url.urlFileName.fileStem)) {
          name = uniqueLabelFor(
            '图标集',
            fallback: '图标集',
            taken: (label) => sets.any((item) => item.name == label),
          );
        }
        final label = name;
        return McpToolOutcome(
          {
            'ok': true,
            'name': label.isEmpty ? null : label,
            'urlHost': _maskedUrl(url),
            'note': '已排队添加，失败看 App 提示或日志',
          },
          afterResponse: () => _deferredLogged('添加图标集', () async {
            if (label.isNotEmpty &&
                (await _iconSets()).any((item) => item.name == label)) {
              throw const McpToolError('同名图标集已存在，放弃添加');
            }
            final saved = await _container
                .read(iconSetsActionProvider.notifier)
                .importUrl(url, name: label);
            if (saved == null) throw const McpToolError('图标集保存失败');
          }),
        );
      case 'delete':
        _requireConfirm(args, '删除图标集');
        final name = _arg(args, 'name');
        final set = sets.where((item) => item.name == name).firstOrNull;
        if (set == null) throw McpToolError('没有这个图标集：$name');
        return McpToolOutcome(
          {'ok': true, 'deleted': name},
          afterResponse: () => _deferredLogged('删除图标集', () async {
            final now = (await _iconSets())
                .where((item) => item.id == set.id)
                .firstOrNull;
            if (now == null || now.name != set.name || now.url != set.url) {
              throw const McpToolError('图标集已变化，放弃删除');
            }
            _container.read(iconSetsProvider.notifier).del(now.id);
          }),
        );
      default:
        final name = _arg(args, 'name');
        final set = sets.where((item) => item.name == name).firstOrNull;
        if (set == null) throw McpToolError('没有这个图标集：$name');
        if (!set.isRemote) {
          throw McpToolError('「$name」是本地图标集，没有来源 URL 可刷新');
        }
        try {
          await _container
              .read(resourcesActionProvider.notifier)
              .updateIconSet(set);
        } catch (e) {
          throw McpToolError('刷新图标集失败：${_safeError(e, [set.url])}');
        }
        return {'ok': true, 'refreshed': name};
    }
  }
}
