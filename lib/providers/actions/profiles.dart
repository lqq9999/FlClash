part of '../action.dart';

@Riverpod(keepAlive: true)
class ProfilesAction extends _$ProfilesAction {
  CoreController get _core => ref.read(coreHandlerProvider);

  Future<String?> _validateProfile(String path, String key) =>
      _core.validateProfile(path, key);

  @override
  void build() {}

  void updateCurrentSelectedMap(String groupName, String proxyName) {
    final currentProfile = ref.read(currentProfileProvider);
    if (currentProfile != null &&
        currentProfile.selectedMap[groupName] != proxyName) {
      final selectedMap = Map<String, String>.from(currentProfile.selectedMap)
        ..[groupName] = proxyName;
      ref
          .read(profilesProvider.notifier)
          .put(currentProfile.copyWith(selectedMap: selectedMap));
    }
  }

  /// An empty [proxyName] forgets the group's pick.
  void setSelection(int profileId, String groupName, String proxyName) {
    final profile = ref.read(profilesProvider).getProfile(profileId);
    if (profile == null ||
        (profile.selectedMap[groupName] ?? '') == proxyName) {
      return;
    }
    final selectedMap = Map<String, String>.from(profile.selectedMap);
    if (proxyName.isEmpty) {
      selectedMap.remove(groupName);
    } else {
      selectedMap[groupName] = proxyName;
    }
    ref
        .read(profilesProvider.notifier)
        .put(profile.copyWith(selectedMap: selectedMap));
  }

  Future<void> deleteProfile(int id) async {
    await ref.read(profilesProvider.notifier).del(id);
    await ModStore.setLocalNodeSource(id, null);
    await ModStore.setIncludedLocalNodes(id, const {});
    await ModStore.setIncludedGroupPosition(id, null);
    if (ModStore.localNodesProfileId == id) {
      await ModStore.setLocalNodesProfileId(null);
    }
    await clearEffect(id);
    final currentProfileId = ref.read(currentProfileIdProvider);
    if (currentProfileId == id) {
      ref.read(currentProfileIdProvider.notifier).value = ref
          .read(profilesProvider)
          .where((profile) => !ModStore.isLocalNodesProfileId(profile.id))
          .firstOrNull
          ?.id;
    }
  }

  Future<String?> validateConfigWithData(List<int> data) async {
    return _core.validateConfigWithData(data);
  }

  void putProfile(Profile profile, {bool selectIfMissing = true}) {
    ref.read(profilesProvider.notifier).put(profile);
    if (!selectIfMissing) return;
    if (ref.read(currentProfileIdProvider) != null) return;
    if (ModStore.isLocalNodesProfileId(profile.id)) return;
    ref.read(currentProfileIdProvider.notifier).value = profile.id;
  }

  Future<List<Profile>> providerUsers(Profile profile) async {
    if (profile.type == ProfileType.custom) {
      return const [];
    }
    final users = await ref
        .read(clashProvidersActionProvider.notifier)
        .profilesReferencing(ProviderKind.proxy, profile.realLabel);
    return [
      for (final user in users)
        if (user.id != profile.id) user,
    ];
  }

  /// Where a profile's own group takes a name, the name stands for that group.
  Future<List<Profile>> proxyUsers(Set<String> names) async {
    final (ruleTargets, dialerTargets) = await (
      database.rulesDao.targetsNaming(names),
      database.proxyDialersDao.targetsNaming(names),
    ).wait;
    final users = <Profile>[];
    for (final profile in ref.read(profilesProvider)) {
      if (profile.type != ProfileType.custom) {
        continue;
      }
      final groups = await database.proxyGroupsDao.query(profile.id).get();
      final inUse = proxyNamesInUse(
        names.difference({for (final group in groups) group.name}),
        groups: groups,
        ruleTargets: ruleTargets[profile.id] ?? const {},
        dialerTargets: dialerTargets[profile.id] ?? const {},
        overrides: profile.overrides,
      );
      if (inUse.isNotEmpty) {
        users.add(profile);
      }
    }
    return users;
  }

  Future<Set<String>> groupsInUse(int profileId, Set<int> groupIds) async {
    final groups = await database.proxyGroupsDao.query(profileId).get();
    final names = {
      for (final group in groups)
        if (groupIds.contains(group.id)) group.name,
    };
    final (ruleTargets, dialerTargets) = await (
      database.rulesDao.targetsNaming(names),
      database.proxyDialersDao.targetsNaming(names),
    ).wait;
    return proxyNamesInUse(
      names,
      groups: groups.where((group) => !groupIds.contains(group.id)),
      ruleTargets: ruleTargets[profileId] ?? const {},
      dialerTargets: dialerTargets[profileId] ?? const {},
      overrides:
          ref.read(profilesProvider).getProfile(profileId)?.overrides ??
          const ProfileOverrides(),
    );
  }

  bool _updatingAll = false;

  /// All start at once, so a save can end any one while the rest download.
  Future<void> updateProfiles() async {
    if (_updatingAll) return;
    _updatingAll = true;
    final loading = loadingProvider(LoadingTag.profilesRefresh);
    ref.read(loading.notifier).start();
    final failures = <UpdatingMessage>[];
    try {
      await Future.wait([
        for (final profile in ref.read(profilesProvider))
          if (profile.type == ProfileType.url)
            updateProfile(profile).catchError((Object e) {
              failures.add(
                UpdatingMessage(
                  label: profile.realLabel,
                  message: userFacingErrorMessage(e, currentAppLocalizations),
                ),
              );
            }),
      ]);
    } finally {
      _updatingAll = false;
      unawaited(ref.read(loading.notifier).stop());
    }
    dialogs.showFailures(failures);
  }

  Future<void> saveProfile(Profile profile) {
    ref.read(profilesProvider.notifier).put(profile);
    return updateProfile(profile);
  }

  /// A download under way for [profile] no longer lands on the saved config.
  Future<void> saveContent(Profile profile, Uint8List bytes) async {
    final keys = ref.read(updatingKeysProvider.notifier);
    final saved = await profile.saveFile(
      bytes,
      validate: _validateProfile,
      onWrite: () => keys.stopKeys([profile.updatingKey]),
    );
    putProfile(saved);
  }

  Future<void> restoreFile(Profile profile) async {
    if (profile.type == ProfileType.url) {
      await _refresh(profile, ifMissing: true);
    }
  }

  /// Null, nothing written, once [profile] is gone or reads from another URL.
  Future<Profile?> _refresh(Profile profile, {bool ifMissing = false}) async {
    final keys = ref.read(updatingKeysProvider.notifier);
    final operation = keys.start(profile.updatingKey);
    bool isCurrent() =>
        ref.read(profilesProvider).getProfile(profile.id)?.url == profile.url &&
        keys.isActive(profile.updatingKey, operation);
    try {
      if (ifMissing && await (await profile.file).exists()) return null;
      if (!isCurrent()) return null;
      final updated = await profile.refresh(
        validate: _validateProfile,
        accept: isCurrent,
      );
      final latest = ref.read(profilesProvider).getProfile(profile.id);
      if (latest == null) {
        await clearEffect(profile.id);
        return null;
      }
      if (updated == null) return null;
      final saved = latest.copyWith(
        label: latest.label.takeFirstValid([updated.label]),
        subscriptionInfo: updated.subscriptionInfo,
        lastUpdateDate: updated.lastUpdateDate,
      );
      ref.read(profilesProvider.notifier).put(saved);
      return saved;
    } finally {
      keys.stop(profile.updatingKey, operation);
    }
  }

  /// [ifMissing] leaves a profile alone that has its config by now.
  Future<void> updateProfile(Profile profile, {bool ifMissing = false}) async {
    final newProfile = await _refresh(profile, ifMissing: ifMissing);
    if (newProfile == null) return;
    if (profile.id == ref.read(currentProfileIdProvider)) {
      ref
          .read(setupActionProvider.notifier)
          .applyProfileDebounce(silence: true);
    } else {
      final label = ref
          .read(profilesProvider.notifier)
          .labeled(newProfile)
          .realLabel;
      unawaited(
        ref.read(clashProvidersActionProvider.notifier).applyIfReferenced(
          ProviderKind.proxy,
          {label},
          force: true,
        ),
      );
    }
  }

  Future<void> addProfileFormFile() async {
    final platformFile = await globalState.safeRun(picker.pickerFile);
    if (platformFile == null) return;
    final bytes = await platformFile.readBytes();
    globalState.navigatorKey.currentState?.popUntil((route) => route.isFirst);
    ref.read(currentPageLabelProvider.notifier).toProfiles();
    final profile = await globalState.loadingRun(
      tag: LoadingTag.profiles,
      () => _withAgeSecretKey(
        Profile.normal(label: platformFile.name),
        (profile) => profile.saveFile(bytes, validate: _validateProfile),
      ),
      title: currentAppLocalizations.addProfile,
    );
    if (profile != null) {
      putProfile(profile);
    }
  }

  /// Adds the built-in fallback config as a new file profile and returns
  /// the label it landed under; a taken label gets a numeric suffix.
  Future<String> addBuiltinProfile() async {
    final profile = await Profile.normal(label: builtinProfileLabel).saveFile(
      utf8.encode(builtinProfileYaml),
      validate: _validateProfile,
    );
    putProfile(profile);
    return ref.read(profilesProvider.notifier).labeled(profile).realLabel;
  }

  int addCustomProfile(String label) {
    final profile = Profile.custom(label: label);
    putProfile(profile);
    return profile.id;
  }

  void touchProfile(int id) {
    final profile = ref.read(profilesProvider).getProfile(id);
    if (profile == null) return;
    ref
        .read(profilesProvider.notifier)
        .put(profile.copyWith(lastUpdateDate: DateTime.now()));
  }

  Future<CustomProfileImport> readCustomImport(
    int profileId,
    Uint8List bytes,
  ) async {
    final profiles = ref.read(profilesProvider);
    final (ruleProviders, proxies, groupNames) = await (
      database.clashProvidersDao.query().get(),
      database.customProxiesDao.query().get(),
      database.proxyGroupsDao.names(except: profileId).get(),
    ).wait;
    final CustomImportApp app = (
      capabilities: ref.read(coreCapabilitiesStateProvider),
      ruleBaseTargets: ref.read(ruleBaseTargetsProvider),
      providerNames: ref.read(appProviderNamesProvider(.proxy)),
      profileLabels: {
        for (final profile in profiles) ...[profile.label, profile.realLabel],
      },
      profileSources: {
        for (final profile in profiles)
          if (profile.type == ProfileType.url)
            (url: profile.url, ageSecretKey: profile.ageSecretKey):
                profile.realLabel,
      },
      ruleProviderLabels: {
        for (final provider in ruleProviders) provider.label,
      },
      ruleProviderSources: {
        for (final provider in ruleProviders)
          if (provider.isRemote)
            (url: provider.url, ageSecretKey: ''): provider.label,
      },
      proxies: [for (final proxy in proxies) proxy.definition],
      groupNames: groupNames.toSet(),
    );
    final l = currentAppLocalizations;
    try {
      final config = await compute(readCustomProfileImport, (
        bytes: bytes,
        app: app,
      ));
      if (config.proxyGroups.isEmpty &&
          config.rules.isEmpty &&
          config.proxies.isEmpty &&
          config.proxyProviders.isEmpty &&
          config.ruleProviders.isEmpty) {
        final n = config.skipped;
        throw MessageException(
          n == 0 ? l.importConfigInvalid : l.customImportSkipped(n),
        );
      }
      return config;
    } on CustomImportException catch (error) {
      final item = error.item;
      throw MessageException(switch (error.issue) {
        CustomImportIssue.unreadable => l.importConfigInvalid,
        CustomImportIssue.ruleType => l.failedItem(item, l.ruleTextInvalid),
        CustomImportIssue.entry => l.failedItem(item, error.detail),
        CustomImportIssue.proxy => l.invalidProxy(item),
        CustomImportIssue.provider => l.invalidProxyProvider(item),
      });
    }
  }

  /// [config] replaces what [profileId] holds. A provider with a URL shows at
  /// once and downloads in turn; the future completes once all have loaded.
  Future<void> importCustomProfile(int profileId, CustomProfileImport config) {
    final profiles = ref.read(profilesProvider.notifier);
    final clashProviders = ref.read(clashProvidersProvider.notifier);
    final creating = TaskPool(maxConcurrentImports);
    final loads = <Future<void> Function()>[];
    // Made now, not behind the downloads; [loads] only reports how it went.
    void create(Future<void> Function() work) {
      final created = creating.run(work)..ignore();
      loads.add(() => created);
    }

    for (final (:label, :url, :ageSecretKey, :content)
        in config.proxyProviders) {
      final profile = Profile.normal(
        label: label,
        url: url,
      ).copyWith(ageSecretKey: ageSecretKey);
      if (url.isEmpty) {
        create(
          () async => profiles.put(
            await profile.saveFile(
              utf8.encode(content),
              validate: _validateProfile,
            ),
          ),
        );
      } else {
        profiles.put(profile);
        loads.add(() => updateProfile(profile, ifMissing: true));
      }
    }
    for (final (:label, :url, ageSecretKey: _, :content)
        in config.ruleProviders) {
      final provider = ClashProvider.create(label: label, url: url);
      if (url.isEmpty) {
        create(
          () => ref
              .read(clashProvidersActionProvider.notifier)
              .putProvider(provider, content: utf8.encode(content)),
        );
      } else {
        clashProviders.put(provider);
        loads.add(
          () => ref
              .read(resourcesActionProvider.notifier)
              .updateRuleProvider(provider),
        );
      }
    }
    final customProxies = ref.read(customProxiesProvider.notifier);
    customProxies.putAll([
      for (final definition in config.proxies)
        CustomProxy.fromDefinition(definition),
    ]);
    ref.read(proxyGroupsProvider(profileId).notifier).setAll([
      for (final group in config.proxyGroups) group.copyWith(id: snowflake.id),
    ]);
    ref.read(profileRulesProvider(profileId).notifier).setAll([
      for (final rule in config.rules) rule.copyWith(id: snowflake.id),
    ]);
    ref.read(proxyDialersProvider(profileId).notifier).setAll(const {});
    profiles.updateProfile(
      profileId,
      (profile) => profile.copyWith(
        overrides: config.overrides.copyWith(
          tailscaleDialerProxy: profile.overrides.tailscaleDialerProxy,
        ),
      ),
    );
    return globalState.batchRun(
      loads,
      (load) => load(),
      concurrency: maxConcurrentImports,
      tag: null,
    );
  }

  void _showProfiles() {
    if (globalState.navigatorKey.currentState?.canPop() ?? false) {
      globalState.navigatorKey.currentState?.popUntil((route) => route.isFirst);
    }
    ref.read(currentPageLabelProvider.notifier).value = PageLabel.profiles;
  }

  Future<void> addProfileFromLink(
    String link, {
    String? label,
    String ageSecretKey = '',
  }) async {
    _showProfiles();
    final profile = await globalState.loadingRun(
      tag: LoadingTag.profiles,
      () => link.isShareLink
          ? _fromShareLinks(Profile.normal(label: label), [link])
          : _withAgeSecretKey(
              Profile.normal(
                label: label,
                url: link,
              ).copyWith(ageSecretKey: ageSecretKey),
              _download,
            ),
      title: currentAppLocalizations.addProfile,
    );
    if (profile != null) {
      putProfile(profile);
    }
  }

  /// Ids are taken up front so the list keeps the order of [links]; the share
  /// links among them make up one profile, in the place of the first.
  Future<void> addProfilesFromLinks(List<String> links) async {
    _showProfiles();
    final shareLinks = [
      for (final link in links)
        if (link.isShareLink) link,
    ];
    await globalState.batchRun(
      [
        for (final link in links)
          if (!link.isShareLink)
            (profile: Profile.normal(url: link), shareLinks: const <String>[])
          else if (link == shareLinks.first)
            (profile: Profile.normal(), shareLinks: shareLinks),
      ],
      (item) async => putProfile(
        await (item.shareLinks.isEmpty
            ? _download(item.profile)
            : _fromShareLinks(item.profile, item.shareLinks)),
      ),
      concurrency: maxConcurrentImports,
      tag: LoadingTag.profiles,
    );
  }

  Future<Profile> _download(Profile profile) =>
      profile.update(validate: _validateProfile);

  Future<Profile> _withAgeSecretKey(
    Profile profile,
    Future<Profile> Function(Profile profile) save,
  ) async {
    try {
      return await save(profile);
    } on AgeSecretKeyRequiredException {
      final key = (await dialogs.showAgeSecretKeyInput())?.trim();
      if (key == null || key.isEmpty) {
        rethrow;
      }
      return save(profile.copyWith(ageSecretKey: key));
    }
  }

  Future<Profile> _fromShareLinks(Profile profile, List<String> links) async {
    final appLocalizations = currentAppLocalizations;
    final decoded = await _core.decodeShareLinks(links);
    final taken = {...reservedCustomProxyNames};
    final proxies = <Map<String, dynamic>>[];
    for (final (index, definitions) in decoded.indexed) {
      if (definitions.isEmpty) {
        throw MessageException(
          links.length == 1
              ? appLocalizations.shareLinksInvalid
              : appLocalizations.shareLinkUnreadable(links[index]),
        );
      }
      for (final definition in definitions) {
        final name = freeProxyName(linkProxyName(definition), taken);
        proxies.add({...definition, 'name': name});
      }
    }
    final first = proxies.first['name'] as String;
    final label = proxies.length == 1
        ? first
        : appLocalizations.proxiesProfileLabel(first, proxies.length);
    final config = await encodeYamlTask({'proxies': proxies});
    return profile
        .copyWith(label: profile.label.takeFirstValid([label]))
        .saveFile(
          utf8.encode(config),
          validate: (path, _) => _core.validateConfig(path),
        );
  }

  static const localNodesLabel = '本地节点';

  bool isLocalNodesProfile(Profile profile) =>
      ModStore.isLocalNodesProfileId(profile.id);

  /// Null for a source imported from a local file, which has no URL
  /// to refresh from; its entry in the sources map is an empty string.
  String? localNodeSourceUrl(Profile profile) {
    final url = ModStore.localNodeSources['${profile.id}'];
    return url == null || url.isEmpty ? null : url;
  }

  Profile? get _localNodesProfile =>
      ref.read(profilesProvider).getProfile(ModStore.localNodesProfileId);

  Future<List<Map<String, dynamic>>> _readLocalNodes(Profile? profile) async {
    if (profile == null) return const [];
    final file = await profile.file;
    if (!await file.exists()) return const [];
    final config = loadPlainYaml(await file.readAsString());
    if (config is! Map) return const [];
    final proxies = config['proxies'];
    if (proxies is! List) return const [];
    return [
      for (final proxy in proxies)
        if (proxy is Map)
          normalizeWireGuardProxy(Map<String, dynamic>.from(proxy)),
    ];
  }

  Future<List<Map<String, dynamic>>> localNodes([int? profileId]) =>
      _readLocalNodes(
        profileId == null
            ? _localNodesProfile
            : ref.read(profilesProvider).getProfile(profileId),
      );

  Future<Profile> _saveLocalNodes(
    Profile profile,
    List<Map<String, dynamic>> proxies, {
    bool markLocal = false,
  }) async {
    final group = profile.label.isEmpty ? localNodesLabel : profile.label;
    final normalized = [
      for (final proxy in proxies) normalizeWireGuardProxy(proxy),
    ];
    final names = [for (final proxy in normalized) proxy['name'].toString()];
    final config = await encodeYamlTask({
      'proxies': normalized,
      'proxy-groups': [
        {
          'name': group,
          'type': 'select',
          'proxies': names.isEmpty ? ['DIRECT'] : names,
        },
      ],
      'rules': ['MATCH,$group'],
    });
    final saved = await profile.saveFile(
      utf8.encode(config),
      validate: (path, _) => _core.validateConfig(path),
    );
    putProfile(saved, selectIfMissing: false);
    if (markLocal) {
      await ModStore.setLocalNodesProfileId(saved.id);
    }
    final currentProfileId = ref.read(currentProfileIdProvider);
    final includedHere =
        currentProfileId != null &&
        ModStore.includedLocalNodesOf(
          currentProfileId,
        ).any((key) => key.startsWith('${saved.id}|'));
    if (!ModStore.speedTestRunning &&
        (saved.id == currentProfileId || includedHere)) {
      ref
          .read(setupActionProvider.notifier)
          .applyProfileDebounce(silence: true);
    }
    return saved;
  }

  Future<({List<Map<String, dynamic>> proxies, int skipped})> _decodeNodes(
    List<String> links,
    Set<String> taken,
  ) async {
    final decoded = await _core.decodeShareLinks(links);
    final proxies = <Map<String, dynamic>>[];
    var skipped = 0;
    for (final definitions in decoded) {
      if (definitions.isEmpty) {
        skipped++;
        continue;
      }
      for (final definition in definitions) {
        proxies.add({
          ...definition,
          'name': freeProxyName(linkProxyName(definition), taken),
        });
      }
    }
    return (proxies: proxies, skipped: skipped);
  }

  /// Adds the nodes [links] carry to the local nodes, creating their
  /// profile on first use. Unreadable links are skipped and counted.
  Future<({List<String> names, int skipped})> addLocalNodes(
    List<String> links,
  ) async {
    final existing = await localNodes();
    final taken = {
      ...reservedCustomProxyNames,
      localNodesLabel,
      if (_localNodesProfile?.label.isNotEmpty == true)
        _localNodesProfile!.label,
      for (final proxy in existing) proxy['name'].toString(),
    };
    final surgeProxies = <Map<String, dynamic>>[
      for (final proxy in parseSurgeWireGuardSections(links.join('\n')))
        {...proxy, 'name': freeProxyName(proxy['name'].toString(), taken)},
    ];
    final shareLinks = <String>[];
    var inWireGuardSection = false;
    for (final link in links) {
      if (RegExp(r'^\[WireGuard\s+.+\]$', caseSensitive: false)
          .hasMatch(link.trim())) {
        inWireGuardSection = true;
        continue;
      }
      if (link.trim().startsWith('[')) inWireGuardSection = false;
      if (inWireGuardSection) continue;
      final surge = parseClientNodeLine(link);
      if (surge != null) {
        surgeProxies.add({
          ...surge,
          'name': freeProxyName(surge['name'].toString(), taken),
        });
      } else {
        shareLinks.add(link);
      }
    }
    final decoded = shareLinks.isEmpty
        ? (proxies: <Map<String, dynamic>>[], skipped: 0)
        : await _decodeNodes(shareLinks, taken);
    final added = [...surgeProxies, ...decoded.proxies];
    if (added.isEmpty) {
      throw const MessageException('这些链接读不出节点，检查一下是不是完整的节点链接');
    }
    final profile =
        _localNodesProfile ?? Profile.normal(label: localNodesLabel);
    await _saveLocalNodes(profile, [
      ...existing,
      ...added,
    ], markLocal: true);
    return (
      names: [for (final proxy in added) proxy['name'].toString()],
      skipped: decoded.skipped,
    );
  }

  Future<({NodeExtraction nodes, String? label})> _fetchNodes(
    String url,
  ) async {
    final response = await request.getFileResponseForUrl(url);
    final text = utf8.decode(
      decompressUnlabeled(response.data ?? Uint8List(0)),
      allowMalformed: true,
    );
    final nodes = extractNodes(text);
    if (nodes.onlyProviders) {
      throw const MessageException(
        '这个订阅只有 proxy-providers，暂不支持抽里面的节点',
      );
    }
    if (nodes.links.isEmpty && nodes.proxies.isEmpty) {
      throw const MessageException('这个链接里读不出节点');
    }
    final fileName = getFileNameForDisposition(
      response.headers.firstValue('content-disposition'),
    );
    return (
      nodes: nodes,
      label: fileName?.replaceFirst(RegExp(r'\.(ya?ml|txt)$'), ''),
    );
  }

  Future<({List<Map<String, dynamic>> proxies, int skipped})> _nodesOf(
    NodeExtraction nodes,
    Set<String> taken,
  ) async {
    final decoded = nodes.links.isEmpty
        ? (proxies: <Map<String, dynamic>>[], skipped: 0)
        : await _decodeNodes(nodes.links, taken);
    final proxies = [...decoded.proxies];
    for (final proxy in nodes.proxies) {
      final base = proxy['name']?.toString().trim().isNotEmpty == true
          ? proxy['name'].toString()
          : proxy['server']?.toString() ?? '节点';
      proxies.add({...proxy, 'name': freeProxyName(base, taken)});
    }
    return (proxies: proxies, skipped: decoded.skipped + nodes.skipped);
  }

  /// A node subscription: whatever [url] answers with, only its nodes are
  /// kept, as a node-only profile refreshable from the same URL.
  Future<({int count, int skipped, String label})> addNodeSubscription(
    String url,
  ) async {
    final existingId = ModStore.localNodeSources.entries
        .where((entry) => entry.value == url)
        .map((entry) => int.tryParse(entry.key))
        .firstOrNull;
    final existing = ref.read(profilesProvider).getProfile(existingId);
    if (existing != null) {
      final refreshed = await refreshNodeSubscription(existing);
      return (
        count: refreshed.count,
        skipped: refreshed.skipped,
        label: existing.realLabel,
      );
    }
    final fetched = await _fetchNodes(url);
    final label = fetched.label ?? url.webUri?.host ?? '节点订阅';
    final nodes = await _nodesOf(fetched.nodes, {
      ...reservedCustomProxyNames,
      label,
    });
    if (nodes.proxies.isEmpty) {
      throw const MessageException('订阅里读不出可用节点');
    }
    final saved = await _saveLocalNodes(
      Profile.normal(label: label),
      nodes.proxies,
    );
    await ModStore.setLocalNodeSource(saved.id, url);
    return (count: nodes.proxies.length, skipped: nodes.skipped, label: label);
  }

  /// Nodes extracted from a local file's [text]: a Clash config, a link
  /// list or base64, same extraction as a node subscription. Only the
  /// nodes are kept, under the file's name; no groups or rules, and no
  /// source URL, so there is nothing to refresh.
  Future<({int count, int skipped, String label})> addNodesFromFile(
    String text,
    String fileName,
  ) async {
    final extracted = extractNodes(text);
    if (extracted.onlyProviders) {
      throw const MessageException(
        '这个文件只有 proxy-providers，暂不支持抽里面的节点',
      );
    }
    if (extracted.links.isEmpty && extracted.proxies.isEmpty) {
      throw const MessageException('这个文件里读不出节点');
    }
    final label = fileName
        .replaceFirst(RegExp(r'\.(ya?ml|txt|json)$', caseSensitive: false), '')
        .trim();
    final name = label.isEmpty ? '本地文件' : label;
    final nodes = await _nodesOf(extracted, {
      ...reservedCustomProxyNames,
      name,
    });
    if (nodes.proxies.isEmpty) {
      throw const MessageException('这个文件里读不出可用节点');
    }
    final saved = await _saveLocalNodes(
      Profile.normal(label: name),
      nodes.proxies,
    );
    await ModStore.setLocalNodeSource(saved.id, '');
    return (count: nodes.proxies.length, skipped: nodes.skipped, label: name);
  }

  /// Re-fetches a node subscription; on failure the old nodes stay.
  Future<({int count, int skipped})> refreshNodeSubscription(
    Profile profile,
  ) async {
    final url = localNodeSourceUrl(profile);
    if (url == null) {
      throw const MessageException('这个不是节点订阅，没有来源链接可刷新');
    }
    final fetched = await _fetchNodes(url);
    final nodes = await _nodesOf(fetched.nodes, {
      ...reservedCustomProxyNames,
      profile.realLabel,
      if (profile.label.isNotEmpty) profile.label,
    });
    if (nodes.proxies.isEmpty) {
      throw const MessageException('订阅里读不出可用节点，已保留原来的节点');
    }
    await _saveLocalNodes(profile, nodes.proxies);
    return (count: nodes.proxies.length, skipped: nodes.skipped);
  }

  Future<void> deleteLocalNode(String name, [int? profileId]) =>
      deleteLocalNodes({name}, profileId);

  Future<void> deleteLocalNodes(Set<String> names, [int? profileId]) async {
    final profile = profileId == null
        ? _localNodesProfile
        : ref.read(profilesProvider).getProfile(profileId);
    if (profile == null || names.isEmpty) return;
    final existing = await localNodes(profile.id);
    await _saveLocalNodes(
      profile,
      [
        for (final proxy in existing)
          if (!names.contains(proxy['name'].toString())) proxy,
      ],
      markLocal: profile.id == ModStore.localNodesProfileId,
    );
  }

  static const _requiredLabels = {
    'server': '服务器',
    'port': '端口',
    'password': '密码',
    'uuid': 'UUID',
    'cipher': '加密方式',
    'obfs': '混淆方式',
    'protocol': '协议',
    'psk': 'PSK',
    'username': '用户名',
    'private-key': '私钥',
    'public-key': '公钥',
    'up': '上行带宽',
    'down': '下行带宽',
    'transport': '传输方式',
    'key': '密钥',
    'ca': 'CA 证书',
    'network': '网络名',
    'network-name': '网络名',
    'peers': '节点列表',
  };

  /// Replaces one separately added node with its edited definition,
  /// which carries every field the form did not show unchanged. A rename
  /// carries the include picks and chain dialers over; delay and speed
  /// caches stay under the old name and simply stop matching.
  Future<void> updateLocalNode(
    String oldName,
    Map<String, dynamic> edited, [
    int? profileId,
  ]) async {
    final profile = profileId == null
        ? _localNodesProfile
        : ref.read(profilesProvider).getProfile(profileId);
    if (profile == null) {
      throw const MessageException('节点不存在，可能已被删除');
    }
    final existing = await localNodes(profile.id);
    final index = existing.indexWhere(
      (proxy) => proxy['name'].toString() == oldName,
    );
    if (index < 0) {
      throw const MessageException('节点不存在，可能已被删除或刷新掉了');
    }
    final name = edited['name']?.toString().trim() ?? '';
    if (name.isEmpty) {
      throw const MessageException('节点名字不能为空');
    }
    final taken = {
      ...reservedCustomProxyNames,
      localNodesLabel,
      if (profile.label.isNotEmpty) profile.label,
      for (var i = 0; i < existing.length; i++)
        if (i != index) existing[i]['name'].toString(),
    };
    if (taken.contains(name)) {
      throw MessageException('已经有叫「$name」的节点或策略组了，换个名字');
    }
    final next = {...edited, 'name': name};
    final port = next['port'];
    if (port != null) {
      final parsed = port is int ? port : int.tryParse(port.toString());
      if (parsed == null || parsed < 1 || parsed > 65535) {
        throw const MessageException('端口要在 1-65535 之间');
      }
      next['port'] = parsed;
    }
    for (final key in CustomProxy.fromDefinition(next).requiredKeys) {
      final value = next[key];
      if (value == null || value.toString().trim().isEmpty) {
        throw MessageException('「${_requiredLabels[key] ?? key}」不能为空');
      }
    }
    final proxies = [...existing];
    proxies[index] = next;
    Future<void> save() => _saveLocalNodes(
      profile,
      proxies,
      markLocal: profile.id == ModStore.localNodesProfileId,
    );
    if (name == oldName) {
      await save();
      return;
    }
    final affected = {
      profile.id,
      for (final entry in ModStore.includedLocalNodes.entries)
        if (entry.value.contains(includedNodeKey(profile.id, oldName)))
          ?int.tryParse(entry.key),
    };
    Future<void> rename(String from, String to) async {
      await ModStore.renameIncludedLocalNode(profile.id, from, to);
      await ModStore.renameChainDialerNode(affected, from, to);
    }

    await rename(oldName, name);
    try {
      await save();
    } catch (_) {
      await rename(name, oldName);
      rethrow;
    }
  }

  /// Every separately added node, grouped by where it came from: the
  /// local nodes first, then each node subscription.
  Future<
    List<
      ({Profile profile, String label, List<Map<String, dynamic>> nodes})
    >
  >
  localNodeGroups() async {
    final groups =
        <({Profile profile, String label, List<Map<String, dynamic>> nodes})>[];
    for (final profile in ref.read(profilesProvider)) {
      if (!isLocalNodesProfile(profile)) continue;
      groups.add((
        profile: profile,
        label: profile.id == ModStore.localNodesProfileId
            ? localNodesLabel
            : profile.realLabel,
        nodes: await _readLocalNodes(profile),
      ));
    }
    groups.sort((a, b) {
      final aLocal = a.profile.id == ModStore.localNodesProfileId;
      final bLocal = b.profile.id == ModStore.localNodesProfileId;
      return aLocal == bLocal ? 0 : (aLocal ? -1 : 1);
    });
    return groups;
  }

  static String includedNodeKey(int sourceProfileId, String name) =>
      '$sourceProfileId|$name';

  /// The nodes [profileId] picked to include, as proxy definitions.
  /// Picks whose node was deleted or refreshed away drop out silently.
  Future<List<Map<String, dynamic>>> includedLocalNodes(int profileId) async {
    final picked = ModStore.includedLocalNodesOf(profileId);
    if (picked.isEmpty) return const [];
    return [
      for (final group in await localNodeGroups())
        for (final node in group.nodes)
          if (picked.contains(
            includedNodeKey(group.profile.id, node['name'].toString()),
          ))
            node,
    ];
  }

  /// The profile's own proxy group names, in order, for picking where
  /// the 额外节点 group sits among them.
  Future<List<String>> profileGroupNames(Profile profile) async {
    if (profile.type == ProfileType.custom) {
      final groups = await ref.read(proxyGroupsProvider(profile.id).future);
      return [for (final group in groups) group.name];
    }
    try {
      final preview = await ref.read(
        sourcePreviewProvider(profile.id).future,
      );
      if (preview != null && preview.proxyGroups.isNotEmpty) {
        return [for (final group in preview.proxyGroups) group.name];
      }
    } catch (_) {}
    final file = await profile.file;
    if (!await file.exists()) return const [];
    try {
      final config = loadPlainYaml(await file.readAsString());
      if (config is! Map) return const [];
      final groups = config['proxy-groups'];
      if (groups is! List) return const [];
      return [
        for (final group in groups)
          if (group is Map && group['name'] != null)
            group['name'].toString(),
      ];
    } catch (_) {
      return const [];
    }
  }

  Future<void> setIncludedLocalNodes(
    Profile profile,
    Set<String> keys, [
    String? groupPosition,
  ]) async {
    await ModStore.setIncludedLocalNodes(profile.id, keys);
    await ModStore.setIncludedGroupPosition(profile.id, groupPosition);
    // A running speed test or exit-geo query restores the config with a
    // forced apply when it ends, which picks the change up then.
    if (profile.id == ref.read(currentProfileIdProvider) &&
        !ModStore.speedTestRunning &&
        ref.read(coreStatusProvider) == CoreStatus.connected) {
      unawaited(
        ref.read(setupActionProvider.notifier).applyProfile(silence: true),
      );
    }
  }

  Future<void> addProfileFormQrCode() async {
    final url = await globalState.safeRun(picker.pickerConfigQRCode);
    if (url == null) return;
    unawaited(addProfileFromLink(url));
  }

  Future<void> clearEffect(int profileId) async {
    for (final path in [
      await appPath.getProfilePath('$profileId'),
      await appPath.getProfileSourcePath('$profileId'),
    ]) {
      final file = File(path);
      if (await file.exists()) {
        await file.safeDelete(recursive: true);
      }
    }
    try {
      await _core.api.clearEffect(profileId);
    } catch (error) {
      commonPrint.log(
        'clearEffect($profileId) failed: $error',
        logLevel: coreFailureLogLevel(error),
      );
    }
  }
}
