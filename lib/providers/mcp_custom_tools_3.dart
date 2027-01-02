part of 'mcp.dart';

extension _McpCustomTools3 on _McpBackend {
  Future<McpToolOutcome> _setCustomDialer(
    Map<String, Object?> args,
  ) async {
    final profile = _ctProfile(args, customOnly: true);
    final proxyName = _arg(args, 'proxy');
    if (proxyName.isEmpty) throw const McpToolError('proxy 不能为空');
    final target = _arg(args, 'target');
    final library = await _container.read(customProxiesProvider.future);
    final proxy = library.where((item) => item.name == proxyName).firstOrNull;
    if (proxy == null) throw McpToolError('节点库里没有这个节点：$proxyName');
    if (target.isNotEmpty) {
      if (target == 'GLOBAL') {
        throw const McpToolError('前置目标不能是 GLOBAL');
      }
      if (target == proxyName) {
        throw const McpToolError('前置代理不能是节点自己');
      }
      final groups = await _container.read(
        proxyGroupsProvider(profile.id).future,
      );
      final groupNames = {for (final group in groups) group.name};
      if (!groupNames.contains(target) &&
          !library.any((item) => item.name == target)) {
        throw McpToolError('前置目标不存在（要是本配置的策略组或节点库节点）：$target');
      }
      final dialers = await _container.read(
        proxyDialersProvider(profile.id).future,
      );
      final nameById = {for (final item in library) item.id: item.name};
      final dialerByName = <String, String>{
        for (final entry in dialers.entries)
          if (entry.key != proxy.id && nameById[entry.key] != null)
            nameById[entry.key]!: entry.value,
        proxyName: target,
      };
      final edges = _ctEdges(groups, library, dialerByName);
      if (_ctLoopsTo(target, proxyName, edges)) {
        throw McpToolError('把 $target 设为 $proxyName 的前置会形成环');
      }
    }
    final provider = proxyDialersProvider(profile.id);
    return McpToolOutcome(
      {
        'ok': true,
        'profile': profile.realLabel,
        'proxy': proxyName,
        'target': target.isEmpty ? null : target,
      },
      afterResponse: () => _deferred(() async {
        final sub = _container.listen(provider, (_, _) {});
        try {
          await _container.read(provider.future);
          _container
              .read(provider.notifier)
              .set(proxy.id, target.isEmpty ? null : target);
        } finally {
          sub.close();
        }
        _ctApplyIfCurrent(profile.id);
      }),
    );
  }

  Future<Map<String, Object?>> _getRuntimeConfig(
    Map<String, Object?> args,
  ) async {
    final profile = _ctProfile(args);
    final text = await _container
        .read(setupActionProvider.notifier)
        .getProfileWithId(profile.id);
    if (text.isEmpty) {
      throw const McpToolError('生成运行时配置失败，详情看 App 内提示');
    }
    return _ctConfigPayload(profile, 'runtime', text);
  }

  Future<Map<String, Object?>> _exportProfile(
    Map<String, Object?> args,
  ) async {
    final profile = _ctProfile(args);
    if (profile.type == ProfileType.custom) {
      final text = await _container
          .read(setupActionProvider.notifier)
          .getProfileWithId(profile.id);
      if (text.isEmpty) {
        throw const McpToolError('生成自定义配置内容失败，详情看 App 内提示');
      }
      return {
        ..._ctConfigPayload(profile, 'runtime-generated', text),
        'exportFileName': profile.exportFileName,
        'hasUrl': false,
        'lastUpdate': profile.lastUpdateDate?.toIso8601String(),
      };
    }
    final file = await profile.file;
    if (!await file.exists()) {
      throw McpToolError('「${profile.realLabel}」的配置文件不存在（还没下载成功？）');
    }
    final String text;
    try {
      text = await file.readAsString();
    } catch (_) {
      throw const McpToolError('配置文件不是可读文本（可能已加密）');
    }
    return {
      ..._ctConfigPayload(profile, 'file', text),
      'exportFileName': profile.exportFileName,
      'hasUrl': profile.url.isNotEmpty,
      'lastUpdate': profile.lastUpdateDate?.toIso8601String(),
    };
  }

  Map<String, Object?> _createCustomProfile(Map<String, Object?> args) {
    final name = _ctStringArg(args, 'name');
    if (name.isEmpty) throw const McpToolError('name 不能为空');
    if (name.length > 64) throw const McpToolError('配置名最长 64 字');
    if (_container
        .read(profilesProvider)
        .any((profile) => profile.realLabel == name)) {
      throw McpToolError('已有同名订阅：$name');
    }
    final id = _container
        .read(profilesActionProvider.notifier)
        .addCustomProfile(name);
    final created = _container
        .read(profilesProvider)
        .where((profile) => profile.id == id)
        .firstOrNull;
    return {
      'ok': true,
      'id': '$id',
      'name': created?.realLabel ?? name,
      'type': ProfileType.custom.name,
    };
  }

  Future<McpToolOutcome> _importCustomProfile(
    Map<String, Object?> args,
  ) async {
    final profile = _ctProfile(args, customOnly: true);
    final url = _arg(args, 'url');
    if (url.isEmpty) throw const McpToolError('url 不能为空');
    if (!url.isUrl) throw const McpToolError('url 不是有效的链接');
    final groups = await _container.read(
      proxyGroupsProvider(profile.id).future,
    );
    final rules = await _container.read(
      profileRulesProvider(profile.id).future,
    );
    final dialers = await _container.read(
      proxyDialersProvider(profile.id).future,
    );
    final nonEmpty =
        groups.isNotEmpty ||
        rules.isNotEmpty ||
        dialers.isNotEmpty ||
        profile.overrides != const ProfileOverrides();
    if (nonEmpty && args['confirm'] != true) {
      throw McpToolError(
        '「${profile.realLabel}」已有内容（${groups.length} 个策略组、'
        '${rules.length} 条规则），导入会整体覆盖，带上 confirm: true 再执行',
      );
    }
    final action = _container.read(profilesActionProvider.notifier);
    final config = await () async {
      try {
        final response = await request.getFileResponseForUrl(url);
        final data = response.data;
        if (data == null || data.isEmpty) {
          throw const McpToolError('链接下载到的内容是空的');
        }
        return await action.readCustomImport(
          profile.id,
          decompressUnlabeled(data),
        );
      } on McpToolError {
        rethrow;
      } on MessageException catch (e) {
        throw McpToolError(_ctScrub(e.message, [url]));
      } catch (_) {
        throw const McpToolError('下载或解析导入配置失败，检查链接是否可达且是完整配置');
      }
    }();
    final groupsNow = await _container.read(
      proxyGroupsProvider(profile.id).future,
    );
    final rulesNow = await _container.read(
      profileRulesProvider(profile.id).future,
    );
    final dialersNow = await _container.read(
      proxyDialersProvider(profile.id).future,
    );
    final profileNow = _container
        .read(profilesProvider)
        .where((item) => item.id == profile.id)
        .firstOrNull;
    final nonEmptyNow =
        groupsNow.isNotEmpty ||
        rulesNow.isNotEmpty ||
        dialersNow.isNotEmpty ||
        (profileNow?.overrides ?? const ProfileOverrides()) !=
            const ProfileOverrides();
    if (nonEmptyNow && !nonEmpty && args['confirm'] != true) {
      throw McpToolError(
        '「${profile.realLabel}」在下载期间已有内容，导入会整体覆盖，'
        '带上 confirm: true 再执行',
      );
    }
    return McpToolOutcome(
      {
        'ok': true,
        'profile': profile.realLabel,
        'overwrote': nonEmptyNow,
        'imported': {
          'proxies': config.proxies.length,
          'groups': config.proxyGroups.length,
          'rules': config.rules.length,
          'proxyProviders': config.proxyProviders.length,
          'ruleProviders': config.ruleProviders.length,
          'skipped': config.skipped,
        },
      },
      afterResponse: () => _deferred(() async {
        await action.importCustomProfile(profile.id, config);
        _ctApplyIfCurrent(profile.id);
      }),
    );
  }
}
