part of 'mcp.dart';

extension _McpSystemTools2 on _McpBackend {
  Future<McpToolOutcome> _setMitm(Map<String, Object?> args) async {
    final enabled = _optBool(args, 'enabled');
    final skipServerCertVerify = _optBool(args, 'skipServerCertVerify');
    final autoQuicBlock = _optBool(args, 'autoQuicBlock');
    final h2 = _optBool(args, 'h2');
    final decryptUntrusted = _optBool(args, 'decryptUntrusted');
    final capture = _optBool(args, 'capture');
    final hostnames = _optStringList(args, 'hostnames');
    int? captureEntries;
    var clearCaptureEntries = false;
    if (args.containsKey('captureEntries')) {
      final raw = args['captureEntries'];
      if (raw == null) {
        clearCaptureEntries = true;
      } else if (raw is num &&
          raw % 1 == 0 &&
          mitmCaptureOptions.contains(raw.toInt())) {
        captureEntries = raw.toInt();
      } else {
        throw McpToolError(
          'captureEntries 只能是 ${mitmCaptureOptions.join('/')}，或 null 清除',
        );
      }
    }
    if (enabled == null &&
        skipServerCertVerify == null &&
        autoQuicBlock == null &&
        h2 == null &&
        decryptUntrusted == null &&
        capture == null &&
        hostnames == null &&
        captureEntries == null &&
        !clearCaptureEntries) {
      throw const McpToolError('没有要改的字段');
    }
    final cleanedHosts = hostnames == null
        ? null
        : [for (final host in hostnames) if (host.isNotEmpty) host];
    if (cleanedHosts != null) {
      final invalid = [
        for (final host in cleanedHosts)
          if (!_validMitmHostname(host)) host,
      ];
      if (invalid.isNotEmpty) {
        throw McpToolError('hostnames 里有无效行：${invalid.join('、')}');
      }
      try {
        final check = await _container
            .read(coreHandlerProvider)
            .api
            .checkMitmRules(MitmRules(hostname: cleanedHosts))
            .timeout(const Duration(seconds: 5));
        final issues = check.issues[MitmList.hostname] ?? const {};
        if (issues.isNotEmpty) {
          throw McpToolError(
            'hostnames 被内核拒绝：'
            '${issues.entries.map((e) => '${cleanedHosts[e.key]}（${e.value}）').join('、')}',
          );
        }
      } on McpToolError {
        rethrow;
      } on TimeoutException {
        throw const McpToolError('hostnames 内核校验超时，未写入，稍后再试');
      } catch (_) {}
    }
    final current = _container.read(patchClashConfigProvider).mitm;
    final hostsChanged =
        cleanedHosts != null &&
        (cleanedHosts.length != current.hostname.length ||
            !cleanedHosts.asMap().entries.every(
              (entry) => current.hostname[entry.key] == entry.value,
            ));
    if ((enabled == true && !current.enable) ||
        (skipServerCertVerify == true && !current.skipServerCertVerify) ||
        (decryptUntrusted == true && !current.decryptUntrusted) ||
        (capture == true && !current.capture) ||
        (current.enable && hostsChanged)) {
      _requireConfirm(args, '开启 MITM 解密/抓包、放宽证书校验或改已开启的解密域名');
    }
    if (enabled == true && !current.enable) {
      try {
        await _container.read(mitmCaProvider.notifier).ensure();
      } catch (e) {
        throw McpToolError('MITM 证书生成失败，未开启：${_safeError(e)}');
      }
    }
    Mitm edit(Mitm mitm) => mitm.copyWith(
      enable: enabled ?? mitm.enable,
      skipServerCertVerify: skipServerCertVerify ?? mitm.skipServerCertVerify,
      autoQuicBlock: autoQuicBlock ?? mitm.autoQuicBlock,
      h2: h2 ?? mitm.h2,
      decryptUntrusted: decryptUntrusted ?? mitm.decryptUntrusted,
      capture: capture ?? mitm.capture,
      captureEntries: clearCaptureEntries
          ? null
          : captureEntries ?? mitm.captureEntries,
      hostname: cleanedHosts ?? mitm.hostname,
    );
    return McpToolOutcome(
      {'ok': true, ..._mitmJson(edit(current))},
      afterResponse: () => _deferredLogged('改 MITM 设置', () async {
        final now = _container.read(patchClashConfigProvider).mitm;
        final stale =
            (enabled != null && now.enable != current.enable) ||
            (skipServerCertVerify != null &&
                now.skipServerCertVerify != current.skipServerCertVerify) ||
            (autoQuicBlock != null &&
                now.autoQuicBlock != current.autoQuicBlock) ||
            (h2 != null && now.h2 != current.h2) ||
            (decryptUntrusted != null &&
                now.decryptUntrusted != current.decryptUntrusted) ||
            (capture != null && now.capture != current.capture) ||
            ((captureEntries != null || clearCaptureEntries) &&
                now.captureEntries != current.captureEntries) ||
            (cleanedHosts != null &&
                now.hostname.join('\n') != current.hostname.join('\n'));
        if (stale) {
          throw const McpToolError('MITM 设置已变化，放弃本次修改');
        }
        _container
            .read(patchClashConfigProvider.notifier)
            .update((state) => state.copyWith(mitm: edit(state.mitm)));
      }),
    );
  }

  Future<List<MitmModule>> _modules() => _friendly(
    '读 MITM 模块列表失败',
    () => _container.read(mitmModulesProvider.future),
  );

  Future<MitmModule> _moduleByName(String name) async {
    if (name.isEmpty) throw const McpToolError('name 不能为空');
    final matches = [
      for (final module in await _modules())
        if (module.name == name) module,
    ];
    if (matches.isEmpty) throw McpToolError('没有这个 MITM 模块：$name');
    if (matches.length > 1) {
      throw McpToolError('有 ${matches.length} 个同名 MITM 模块，先在 App 里改名区分');
    }
    return matches.first;
  }

  Map<String, Object?> _moduleJson(MitmModule module) => {
    'name': module.name,
    'enabled': module.enabled,
    'source': module.isRemote ? 'remote' : 'local',
    'urlHost': _maskedUrl(module.url),
    'scripts': module.scripts,
    'asksConsent': module.asksConsent,
    'accepted': module.accepted,
    'awaitsConsent': module.awaitsConsent,
    'lastUpdateTime': module.lastUpdateTime.toIso8601String(),
  };

  Future<Map<String, Object?>> _listMitmModules() async {
    final modules = await _modules();
    return {
      'count': modules.length,
      'modules': [for (final module in modules) _moduleJson(module)],
    };
  }

  Future<Map<String, Object?>> _setMitmModuleEnabled(
    Map<String, Object?> args,
  ) async {
    final module = await _moduleByName(_arg(args, 'name'));
    final enabled = _reqBool(args, 'enabled');
    final action = _container.read(mitmModulesActionProvider.notifier);
    try {
      if (!enabled) {
        await action.turnOff(module);
      } else {
        final hold = _container.listen(
          mitmModuleContentProvider(module.id).future,
          (_, _) {},
        );
        MitmModuleDetails? details;
        try {
          details = await hold.read();
        } catch (_) {
          details = null;
        } finally {
          hold.close();
        }
        final asksConsent = details?.read.asksConsent ?? true;
        final scripts =
            details?.read.declaredScripts.isNotEmpty ?? module.scripts > 0;
        if (!asksConsent && !scripts) {
          if (await action.turnOnWithoutPrompt(module) == null) {
            throw const McpToolError('模块已变化，启用未生效，重新列一下再试');
          }
        } else {
          _requireConfirm(args, '启用带脚本/网络改动的 MITM 模块「${module.name}」');
          if (!await action.recordConsent(module, agreed: true)) {
            throw const McpToolError('模块已变化，启用未生效，重新列一下再试');
          }
        }
      }
    } on McpToolError {
      rethrow;
    } catch (e) {
      throw McpToolError('改模块开关失败：${_safeError(e)}');
    }
    final after = (await _modules())
        .where((item) => item.id == module.id)
        .firstOrNull;
    return {
      'ok': true,
      'name': module.name,
      'enabled': after?.enabled ?? enabled,
    };
  }

  Future<Map<String, Object?>> _updateMitmModule(
    Map<String, Object?> args,
  ) async {
    final module = await _moduleByName(_arg(args, 'name'));
    if (!module.isRemote) {
      throw McpToolError('「${module.name}」是本地模块，没有来源 URL 可更新');
    }
    final MitmModule? updated;
    try {
      updated = await _container
          .read(mitmModulesActionProvider.notifier)
          .updateModule(module);
    } catch (e) {
      throw McpToolError(
        '更新模块失败：${_safeError(e, [module.url ?? ''])}',
      );
    }
    if (updated == null) {
      throw const McpToolError('模块已变化，更新未生效，重新列一下再试');
    }
    return {
      'ok': true,
      ..._moduleJson(updated),
      if (updated.awaitsConsent)
        'note': '新版需要重新同意，已保持关闭；确认后用 set_mitm_module_enabled 带 confirm=true 启用',
    };
  }

  Future<McpToolOutcome> _deleteMitmModule(
    Map<String, Object?> args,
  ) async {
    _requireConfirm(args, '删除 MITM 模块');
    final module = await _moduleByName(_arg(args, 'name'));
    return McpToolOutcome(
      {'ok': true, 'deleted': module.name},
      afterResponse: () => _deferredLogged('删除 MITM 模块', () async {
        final now = (await _modules())
            .where((item) => item.id == module.id)
            .firstOrNull;
        if (now == null ||
            now.name != module.name ||
            now.url != module.url ||
            now.lastUpdateTime != module.lastUpdateTime) {
          throw const McpToolError('模块已变化，放弃删除');
        }
        await _container
            .read(mitmModulesActionProvider.notifier)
            .deleteModule(now);
      }),
    );
  }

  Future<Map<String, Object?>> _runMitmModuleScript(
    Map<String, Object?> args,
  ) async {
    final module = await _moduleByName(_arg(args, 'module'));
    final scriptName = _arg(args, 'script');
    if (!_container.read(patchClashConfigProvider).mitm.enable) {
      throw const McpToolError('MITM 解密未开启，脚本跑不了');
    }
    if (!module.enabled) {
      throw McpToolError('模块「${module.name}」未启用，先启用再跑脚本');
    }
    if (_McpSystemTools._runningMitmModules.contains(module.id)) {
      throw McpToolError('模块「${module.name}」已有脚本在跑，等它结束再试');
    }
    _McpSystemTools._runningMitmModules.add(module.id);
    try {
      return await _runMitmModuleScriptInner(module, scriptName);
    } finally {
      _McpSystemTools._runningMitmModules.remove(module.id);
    }
  }

  Future<Map<String, Object?>> _runMitmModuleScriptInner(
    MitmModule module,
    String scriptName,
  ) async {
    final details = await _friendly(
      '读模块内容失败',
      () => _container.read(mitmModuleContentProvider(module.id).future),
    );
    if (details == null) {
      throw McpToolError('读不到模块「${module.name}」内容（内核未运行？）');
    }
    final runnable = <({String name, String kind})>[
      for (final line in details.lists[MitmList.script] ?? const [])
        if (line.view case MitmScriptView(:final name, :final kind)
            when kind == 'cron' || kind == 'event' || kind == 'generic')
          (name: name, kind: kind),
    ];
    if (runnable.isEmpty) {
      throw McpToolError('模块「${module.name}」没有可手动运行的脚本（cron/event/generic）');
    }
    final target = scriptName.isEmpty
        ? (runnable.length == 1 ? runnable.first : null)
        : runnable.where((item) => item.name == scriptName).firstOrNull;
    if (target == null) {
      throw McpToolError(
        '指明要跑哪个脚本，可选：${runnable.map((item) => item.name).join('、')}',
      );
    }
    final key = 'mitm_script_${target.name}';
    if (_container.read(updatingKeysProvider).contains(key)) {
      throw McpToolError('脚本「${target.name}」已在运行，等它结束再试');
    }
    final operation = _container
        .read(updatingKeysProvider.notifier)
        .start(key, scope: UpdatingScope.core);
    try {
      final output = await _container
          .read(coreHandlerProvider)
          .api
          .runMitmModule(target.name)
          .timeout(const Duration(minutes: 10));
      return {
        'ok': output.error.isEmpty,
        'module': module.name,
        'script': target.name,
        'kind': target.kind,
        'note': '脚本可能长耗时，本次已等它跑完才返回',
        'error': _truncate(_redactText(output.error), 2000),
        'result': _truncate(_redactText(output.result), 4000),
        'logs': [
          for (final log in output.logs.take(100))
            _truncate(_redactText(log), 1000),
        ],
      };
    } catch (e) {
      throw McpToolError('跑脚本失败：${_safeError(e)}');
    } finally {
      _container.read(updatingKeysProvider.notifier).stop(key, operation);
    }
  }

  Future<List<IconSet>> _iconSets() => _friendly(
    '读图标集列表失败',
    () => _container.read(iconSetsProvider.future),
  );

  Future<List<ClashProvider>> _ruleProviders() => _friendly(
    '读规则提供者列表失败',
    () => _container.read(clashProvidersProvider.future),
  );

  Future<List<Script>> _scripts() => _friendly(
    '读脚本列表失败',
    () => _container.read(scriptsProvider.future),
  );

  String _geoFileNameOf(GeoResource type) => switch (type) {
    GeoResource.MMDB => MMDB,
    GeoResource.ASN => ASN,
    GeoResource.GEOSITE => GEOSITE,
  };

  Future<Map<String, Object?>> _listResources() async {
    final home = await _friendly('读资源目录失败', () => appPath.homeDirPath);
    final geoXUrl = _container.read(patchClashConfigProvider).geoXUrl;
    final geo = <Map<String, Object?>>[];
    for (final type in GeoResource.values) {
      final info = await _friendly(
        '读 Geo 文件信息失败',
        () => File('$home/${_geoFileNameOf(type)}').getFileInfo(),
      );
      geo.add({
        'name': type.name,
        'type': 'geo-${type.configKey}',
        'urlHost': _maskedUrl(geoXUrl[type]),
        'size': info?.size,
        'lastUpdateTime': info?.lastModified?.toIso8601String(),
      });
    }
    final (iconSets, providers, scripts, modules) = await (
      _iconSets(),
      _ruleProviders(),
      _scripts(),
      _modules(),
    ).wait;
    final providerTimes = <int, String?>{};
    for (final provider in providers) {
      final info = await _friendly(
        '读规则提供者文件信息失败',
        () => provider.fileInfo,
      );
      providerTimes[provider.id] = info?.lastModified?.toIso8601String();
    }
    return {
      'geo': geo,
      'iconSets': [
        for (final set in iconSets)
          {
            'name': set.name,
            'type': 'icon-set',
            'remote': set.isRemote,
            'urlHost': _maskedUrl(set.url),
            'icons': set.icons.length,
            'lastUpdateTime': set.lastUpdateTime?.toIso8601String(),
          },
      ],
      'ruleProviders': [
        for (final provider in providers)
          {
            'name': provider.label,
            'type': 'rule-provider',
            'remote': provider.isRemote,
            'urlHost': _maskedUrl(provider.url),
            'behavior': provider.behavior.name,
            'format': provider.format.name,
            'lastUpdateTime': providerTimes[provider.id],
          },
      ],
      'scripts': [
        for (final script in scripts)
          {
            'name': script.label,
            'type': 'script',
            'remote': script.url != null,
            'urlHost': _maskedUrl(script.url),
            'lastUpdateTime': script.lastUpdateTime.toIso8601String(),
          },
      ],
      'mitmModules': [
        for (final module in modules)
          {
            'name': module.name,
            'type': 'mitm-module',
            'remote': module.isRemote,
            'urlHost': _maskedUrl(module.url),
            'lastUpdateTime': module.lastUpdateTime.toIso8601String(),
          },
      ],
    };
  }

  Future<List<Map<String, Object?>>> _updateEach(
    List<({String label, String url, Future<bool> Function() run})> jobs,
  ) async {
    final failures = <Map<String, Object?>>[];
    for (final job in jobs) {
      try {
        if (!await job.run()) {
          failures.add({'name': job.label, 'error': '资源已变化，更新未生效'});
        }
      } catch (e) {
        failures.add({
          'name': job.label,
          'error': _safeError(e, [job.url]),
        });
      }
    }
    return failures;
  }

  Future<Map<String, Object?>> _updateResources(
    Map<String, Object?> args,
  ) async {
    final name = _arg(args, 'name');
    final target = _arg(args, 'target').toLowerCase();
    if (name.isNotEmpty && target.isNotEmpty) {
      throw const McpToolError('name 和 target 不能同时传，二选一');
    }
    if (name.isNotEmpty) return _updateNamedResource(name);
    return _updateResourceClass(target);
  }

  Future<Map<String, Object?>> _updateNamedResource(String name) async {
    final resources = _container.read(resourcesActionProvider.notifier);
    final (iconSets, providers, scripts, modules) = await (
      _iconSets(),
      _ruleProviders(),
      _scripts(),
      _modules(),
    ).wait;
    final lower = name.toLowerCase();
    final jobs = <({String kind, String url, Future<bool> Function() run})>[
      for (final type in GeoResource.values)
        if (type.name.toLowerCase() == lower ||
            type.configKey.toLowerCase() == lower)
          (
            kind: 'geo-${type.configKey}',
            url: '',
            run: () async {
              await _container
                  .read(geoResourceActionProvider.notifier)
                  .updateGeoResource(type, announceSuccess: false);
              return true;
            },
          ),
      for (final set in iconSets)
        if (set.name == name && set.isRemote)
          (
            kind: 'icon-set',
            url: set.url,
            run: () async {
                      await resources.updateIconSet(set);
                      return true;
                    },
          ),
      for (final provider in providers)
        if (provider.label == name && provider.isRemote)
          (
            kind: 'rule-provider',
            url: provider.url,
            run: () async {
                      await resources.updateRuleProvider(provider);
                      return true;
                    },
          ),
      for (final script in scripts)
        if (script.label == name && script.url != null)
          (
            kind: 'script',
            url: script.url!,
            run: () => _container
                .read(scriptsActionProvider.notifier)
                .changeUrl(script, script.url!),
          ),
      for (final module in modules)
        if (module.name == name && module.isRemote)
          (
            kind: 'mitm-module',
            url: module.url!,
            run: () async {
              final updated = await _container
                  .read(mitmModulesActionProvider.notifier)
                  .updateModule(module);
              return updated != null;
            },
          ),
    ];
    if (jobs.isEmpty) {
      final local =
          iconSets.any((set) => set.name == name) ||
          providers.any((provider) => provider.label == name) ||
          scripts.any((script) => script.label == name) ||
          modules.any((module) => module.name == name);
      throw McpToolError(
        local ? '「$name」是本地资源，没有来源 URL 可更新' : '没有叫「$name」的资源',
      );
    }
    if (jobs.length > 1) {
      throw McpToolError(
        '「$name」在多类资源里都有（${jobs.map((job) => job.kind).join('、')}），'
        '先改名区分；用 target 会更新该类全部远程资源，不是只更新这一个',
      );
    }
    final job = jobs.first;
    try {
      if (!await job.run()) {
        throw const McpToolError('资源已变化，更新未生效，重新列一下再试');
      }
    } on McpToolError {
      rethrow;
    } catch (e) {
      throw McpToolError('更新失败：${_safeError(e, [job.url])}');
    }
    return {'ok': true, 'name': name, 'type': job.kind};
  }

  Future<Map<String, Object?>> _updateResourceClass(String target) async {
    final resources = _container.read(resourcesActionProvider.notifier);
    switch (target) {
      case '' || 'all':
        final failures = await _friendly(
          '更新全部资源失败',
          () => resources.updateAll(),
        );
        return {
          'ok': failures.isEmpty,
          'target': 'all',
          'failures': [
            for (final failure in failures)
              {'name': failure.label, 'error': _safeError(failure.message)},
          ],
        };
      case 'geo-mmdb' || 'geo-asn' || 'geo-geosite':
        final type = GeoResource.fromJson(target.substring(4));
        try {
          await _container
              .read(geoResourceActionProvider.notifier)
              .updateGeoResource(type, announceSuccess: false);
        } catch (e) {
          throw McpToolError('Geo 更新被内核拒绝：${_safeError(e)}');
        }
        return {
          'ok': true,
          'target': target,
          'note': '已交给内核下载，完成与否看 list_resources 的更新时间',
        };
      case 'icon-sets' || 'rule-providers' || 'scripts' || 'mitm-modules':
        final (iconSets, providers, scripts, modules) = await (
          _iconSets(),
          _ruleProviders(),
          _scripts(),
          _modules(),
        ).wait;
        final jobs =
            <({String label, String url, Future<bool> Function() run})>[
              if (target == 'icon-sets')
                for (final set in iconSets)
                  if (set.isRemote)
                    (
                      label: set.name,
                      url: set.url,
                      run: () async {
                      await resources.updateIconSet(set);
                      return true;
                    },
                    ),
              if (target == 'rule-providers')
                for (final provider in providers)
                  if (provider.isRemote)
                    (
                      label: provider.label,
                      url: provider.url,
                      run: () async {
                      await resources.updateRuleProvider(provider);
                      return true;
                    },
                    ),
              if (target == 'scripts')
                for (final script in scripts)
                  if (script.url != null)
                    (
                      label: script.label,
                      url: script.url!,
                      run: () => _container
                .read(scriptsActionProvider.notifier)
                .changeUrl(script, script.url!),
                    ),
              if (target == 'mitm-modules')
                for (final module in modules)
                  if (module.isRemote)
                    (
                      label: module.name,
                      url: module.url!,
                      run: () async {
                        final updated = await _container
                            .read(mitmModulesActionProvider.notifier)
                            .updateModule(module);
                        return updated != null;
                      },
                    ),
            ];
        final failures = await _updateEach(jobs);
        return {
          'ok': failures.isEmpty,
          'target': target,
          'updated': jobs.length - failures.length,
          'failures': failures,
        };
      default:
        throw const McpToolError(
          'target 只能是 all/geo-mmdb/geo-asn/geo-geosite/'
          'icon-sets/rule-providers/scripts/mitm-modules，或用 name 指定单个',
        );
    }
  }

  void _requireAndroid() {
    if (!system.isAndroid) {
      throw const McpToolError('应用分流只有安卓版有');
    }
  }

  Map<String, Object?> _accessControlJson(AccessControlProps props) => {
    'enabled': props.enable,
    'mode': props.mode == AccessControlMode.acceptSelected
        ? 'whitelist'
        : 'blacklist',
    'packages': props.currentList,
    'acceptList': props.acceptList,
    'rejectList': props.rejectList,
    'sort': props.sort.name,
    'filterSystemApp': props.isFilterSystemApp,
    'filterNonInternetApp': props.isFilterNonInternetApp,
  };

  Map<String, Object?> _getAccessControl() {
    _requireAndroid();
    return _accessControlJson(
      _container.read(vpnSettingProvider).accessControlProps,
    );
  }

  McpToolOutcome _setAccessControl(Map<String, Object?> args) {
    _requireAndroid();
    final enabled = _optBool(args, 'enabled');
    final mode = switch (_arg(args, 'mode').toLowerCase()) {
      '' => null,
      'whitelist' || 'accept' => AccessControlMode.acceptSelected,
      'blacklist' || 'reject' => AccessControlMode.rejectSelected,
      _ => throw const McpToolError('mode 只能是 whitelist 或 blacklist'),
    };
    final rawPackages = _optStringList(args, 'packages');
    if (enabled == null && mode == null && rawPackages == null) {
      throw const McpToolError('没有要改的字段');
    }
    List<String>? packages;
    if (rawPackages != null) {
      final seen = <String>{};
      for (final package in rawPackages) {
        if (package.isEmpty) continue;
        if (!RegExp(r'^[A-Za-z0-9_]+(\.[A-Za-z0-9_]+)*$')
            .hasMatch(package)) {
          throw McpToolError('包名格式不对：$package');
        }
        seen.add(package);
      }
      packages = seen.toList()..sort();
    }
    final current = _container.read(vpnSettingProvider).accessControlProps;
    if (packages != null && packages.isEmpty && current.currentList.isNotEmpty) {
      _requireConfirm(args, '清空当前模式的应用分流列表');
    }
    AccessControlProps edit(AccessControlProps props) {
      var next = props.copyWith(enable: enabled ?? props.enable);
      if (packages != null) next = next.copyWithNewList(packages);
      if (mode != null) next = next.copyWith(mode: mode);
      return next;
    }

    return McpToolOutcome(
      {'ok': true, ..._accessControlJson(edit(current))},
      afterResponse: () => _deferredLogged('改应用分流', () async {
        final now = _container.read(vpnSettingProvider).accessControlProps;
        if ((enabled != null && now.enable != current.enable) ||
            (mode != null && now.mode != current.mode) ||
            (packages != null &&
                now.currentList.join('\n') !=
                    current.currentList.join('\n'))) {
          throw const McpToolError('应用分流设置已变化，放弃本次修改');
        }
        _container
            .read(vpnSettingProvider.notifier)
            .update(
              (state) => state.copyWith(
                accessControlProps: edit(state.accessControlProps),
              ),
            );
      }),
    );
  }

  Future<Map<String, Object?>> _clearDnsCache() async {
    try {
      await _container.read(coreHandlerProvider).api.clearDnsCache();
    } catch (e) {
      throw McpToolError('清 DNS 缓存失败（内核未运行？）：${_safeError(e)}');
    }
    return {'ok': true};
  }
}
