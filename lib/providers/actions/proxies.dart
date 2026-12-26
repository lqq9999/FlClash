part of '../action.dart';

class _DelayTestTarget {
  const _DelayTestTarget({
    required this.proxyName,
    required this.testUrl,
    required this.key,
  });

  final String proxyName;
  final String testUrl;
  final String key;
}

typedef _DelayTestBatch = ({List<Proxy> proxies, String? testUrl});

/// The tests queued or running, shared by every request until all have settled.
class _DelayWindow {
  _DelayWindow(this.delaySnapshot);

  final DelayMap delaySnapshot;
  final TaskPool pool = TaskPool(maxConcurrentDelayTests);
  final Map<String, Future<void>> probes = {};
  final Completer<void> cancelled = Completer<void>();
}

@Riverpod(keepAlive: true)
class ProxiesAction extends _$ProxiesAction {
  CoreController get _core => ref.read(coreHandlerProvider);

  _DelayWindow? _delayWindow;

  final Map<String, String> _pendingSelectedRollback = {};

  Future<void>? _groupBuild;

  Future<void>? _nextGroupBuild;

  /// Outlives a failed watch, so that the next reload reopens it.
  StreamSubscription<ProxyUpdate>? _groupsFeed;

  Completer<void> _groupsSnapshot = Completer<void>()..complete();

  Timer? _continuousTimer;
  int _lastContinuousAt = DateTime.now().millisecondsSinceEpoch;
  final Set<String> _autoTestingGroups = {};
  int? _seededProfileId;
  bool _smartApplying = false;
  final Map<String, int> _smartCooldown = {};

  /// Pins whose kernel fixed report has not landed yet, by profile|group.
  final Map<String, (String, int)> _smartPendingPin = {};

  @override
  void build() {
    ref.onDispose(() => _delayWindow?.cancelled.complete());
    ref.onDispose(closeGroupsFeed);
    ref.listen(coreStatusProvider, (_, next) {
      if (next != CoreStatus.connected) {
        cancelDelayTests();
      }
    });
    ref.listen(currentProfileIdProvider, (_, next) {
      hideTimeoutDebounce.clear();
      ref.read(hideTimeoutDebounceVersionProvider.notifier).bump();
      _seedDelayCache(next);
      // Not 0: that made continuous testing due immediately after every
      // subscription switch, retesting just-tested nodes.
      _lastContinuousAt = DateTime.now().millisecondsSinceEpoch;
    });
    ref.listen(currentPageLabelProvider, (_, next) {
      if (next == PageLabel.proxies) {
        _onEnterProxiesPage();
      }
    });
    _continuousTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => _continuousTick(),
    );
    ref.onDispose(() => _continuousTimer?.cancel());
    unawaited(
      ModStore.ensureLoaded().then((_) async {
        if (!ref.mounted) return;
        await _migrateDelayTestUrl();
        if (ref.mounted) _seedDelayCache(ref.read(currentProfileIdProvider));
      }),
    );
  }

  void cancelDelayTests() {
    final window = _delayWindow;
    _delayWindow = null;
    window?.cancelled.complete();
    ref.read(pendingDelayTestsProvider.notifier).clear();
  }

  void openGroupsFeed() {
    ref.read(proxyWorkerProvider).onFailed = _recoverGroupsFeed;
    _watchGroups();
  }

  void closeGroupsFeed() {
    unawaited(_groupsFeed?.cancel());
    _groupsFeed = null;
    // A cancelled watch reports nothing more.
    _releaseGroupsWaiters();
  }

  /// A new watch lists at once what the open one reports only after a debounce.
  Future<void> reloadGroups() {
    if (_groupsFeed != null) {
      _watchGroups();
    }
    return groupsListed();
  }

  Future<void> groupsListed() async {
    await _groupsSnapshot.future;
    if (ref.mounted) {
      await updateGroups();
    }
  }

  void _watchGroups() {
    final updates = _core.api.watchProxies();
    unawaited(_groupsFeed?.cancel());
    if (_groupsSnapshot.isCompleted) {
      _groupsSnapshot = Completer<void>();
    }
    final worker = ref.read(proxyWorkerProvider);
    _groupsFeed = updates.listen(
      (update) {
        worker.apply(update);
        if (update is ProxiesReset) {
          _releaseGroupsWaiters();
        }
        unawaited(updateGroups());
      },
      onError: (Object error) {
        commonPrint.log(
          'proxies feed: ${compactError(error)}',
          logLevel: coreFailureLogLevel(error),
        );
        _releaseGroupsWaiters();
      },
      onDone: _releaseGroupsWaiters,
    );
  }

  void _releaseGroupsWaiters() {
    if (!_groupsSnapshot.isCompleted) {
      _groupsSnapshot.complete();
    }
  }

  void _recoverGroupsFeed(Object error) {
    if (_groupsFeed == null) {
      return;
    }
    commonPrint.log(
      'proxy worker failed, reopening proxies feed: ${compactError(error)}',
      logLevel: coreFailureLogLevel(error),
    );
    final worker = ref.read(proxyWorkerProvider);
    // Rearmed only by a good build: a snapshot that always fails would loop.
    worker
      ..onFailed = null
      ..onBuilt = () {
        worker
          ..onBuilt = null
          ..onFailed = _recoverGroupsFeed;
      };
    try {
      _watchGroups();
    } catch (reopenError) {
      commonPrint.log(
        'proxies feed reopen failed: ${compactError(reopenError)}',
        logLevel: coreFailureLogLevel(reopenError),
      );
    }
  }

  void updateGroupsDebounce([Duration? duration]) {
    debouncer.call(FunctionTag.updateGroups, updateGroups, duration: duration);
  }

  void changeProxyDebounce(String groupName, String proxyName) {
    _pendingSelectedRollback.putIfAbsent(
      groupName,
      () => _currentSelectedName(groupName),
    );
    ref
        .read(profilesActionProvider.notifier)
        .updateCurrentSelectedMap(groupName, proxyName);
    debouncer.call((FunctionTag.changeProxy, groupName), (
      String groupName,
      String proxyName,
    ) async {
      await changeProxy(groupName: groupName, proxyName: proxyName);
      updateGroupsDebounce();
    }, args: [groupName, proxyName]);
  }

  String _currentSelectedName(String groupName) {
    return ref.read(currentProfileProvider)?.selectedMap[groupName] ?? '';
  }

  /// One build at a time; a call ends with the first build begun after it.
  Future<void> updateGroups() {
    if (_nextGroupBuild case final next?) {
      return next;
    }
    final running = _groupBuild;
    if (running == null) {
      return _startGroupBuild();
    }
    return _nextGroupBuild = running.then((_) {
      _nextGroupBuild = null;
      return _startGroupBuild();
    });
  }

  Future<void> _startGroupBuild() =>
      _groupBuild = _buildGroups().whenComplete(() => _groupBuild = null);

  Future<void> _buildGroups() async {
    try {
      final sortMode = ModStore.resolveSortMode(
        ref.read(proxiesStyleSettingProvider).sortType.name,
      );
      final profileId = ref.read(currentProfileIdProvider);
      final groups = await ref
          .read(proxyWorkerProvider)
          .build(
            sortType: switch (sortMode) {
              ModSortMode.delay => ProxiesSortType.delay,
              ModSortMode.name => ProxiesSortType.name,
              _ => ProxiesSortType.none,
            },
            delayMap:
                _delayWindow?.delaySnapshot ??
                ref.read(delayDataSourceProvider),
            sortMode: sortMode,
            speedMap:
                sortMode == ModSortMode.smart ||
                    sortMode == ModSortMode.pinnedSmart
                ? ModStore.speedMapOf(profileId)
                : const {},
            speedEntries: sortMode == ModSortMode.speed
                ? ModStore.speedEntriesOf(profileId)
                : const {},
            pinnedByGroup: sortMode == ModSortMode.pinnedSmart
                ? ModStore.pinnedByGroupOf(profileId)
                : const {},
            defaultTestUrl: ref.read(
              patchClashConfigProvider.select((state) => state.testUrl),
            ),
            selectedMap: ref.read(
              currentProfileProvider.select(
                (state) => state?.selectedMap ?? {},
              ),
            ),
          );
      if (groups == null || !ref.mounted) {
        return;
      }
      ref.read(groupsProvider.notifier).value = groups;
    } catch (e) {
      commonPrint.log(
        'updateGroups failed: $e',
        logLevel: coreFailureLogLevel(e),
      );
    }
  }

  void updateCurrentGroupName(String groupName) {
    final profile = ref.read(currentProfileProvider);
    if (profile == null || profile.currentGroupName == groupName) return;
    ref
        .read(profilesProvider.notifier)
        .put(profile.copyWith(currentGroupName: groupName));
  }

  void updateCurrentUnfoldSet(Set<String> value) {
    final currentProfile = ref.read(currentProfileProvider);
    if (currentProfile == null) return;
    ref
        .read(profilesProvider.notifier)
        .put(currentProfile.copyWith(unfoldSet: value));
  }

  void setDelays(Iterable<Delay> delays) {
    final list = delays.toList();
    var flipped = false;
    final nowMillis = DateTime.now().millisecondsSinceEpoch;
    for (final delay in list) {
      final value = delay.value;
      if (value == null) continue;
      flipped =
          hideTimeoutDebounce.record(
            testUrl: delay.url,
            proxyName: delay.name,
            value: value,
            nowMillis: nowMillis,
          ) ||
          flipped;
    }
    ref.read(delayDataSourceProvider.notifier).setDelays(list);
    if (flipped) {
      ref.read(hideTimeoutDebounceVersionProvider.notifier).bump();
    }
    final profileId = ref.read(currentProfileIdProvider);
    for (final delay in list) {
      if (delay.value != null) {
        ModStore.recordDelay(profileId, delay.name, delay.value!);
      }
    }
  }

  /// One-time move off the old Google default: a saved test-url still on
  /// it was never picked, so it becomes Cloudflare. Any other saved URL
  /// was set by hand and stays until the menu pick replaces it.
  Future<void> _migrateDelayTestUrl() async {
    if (ModStore.delayTestUrlIdOrNull != null) return;
    final current = ref.read(
      patchClashConfigProvider.select((state) => state.testUrl),
    );
    if (current != 'https://www.gstatic.com/generate_204' &&
        current != defaultTestUrl) {
      return;
    }
    await setDelayTestUrl(delayTestUrlOptions.first);
  }

  Future<void> setDelayTestUrl(DelayTestUrlOption option) async {
    await ModStore.setDelayTestUrlId(option.id);
    ref
        .read(patchClashConfigProvider.notifier)
        .update((state) => state.copyWith(testUrl: option.url));
    _seedDelayCache(ref.read(currentProfileIdProvider), force: true);
    updateGroupsDebounce();
    // A running speed test or exit-geo query restores the config with a
    // forced apply when it ends, which picks the new link up then.
    if (!ModStore.speedTestRunning &&
        ref.read(coreStatusProvider) == CoreStatus.connected) {
      unawaited(
        ref.read(setupActionProvider.notifier).applyProfile(silence: true),
      );
    }
  }

  void seedDelayCacheNow() {
    _seedDelayCache(ref.read(currentProfileIdProvider), force: true);
  }

  void _seedDelayCache(int? profileId, {bool force = false}) {
    if (profileId == null || (!force && _seededProfileId == profileId)) {
      return;
    }
    _seededProfileId = profileId;
    final prefix = '$profileId|';
    final defaultTestUrl = ref.read(
      patchClashConfigProvider.select((state) => state.testUrl),
    );
    // Delays live under each group's own testUrl, so seed the cache into
    // every known url; seeding only the default left other groups blank
    // after switching away and back.
    final testUrls = <String>{
      defaultTestUrl,
      for (final group in ref.read(groupsProvider))
        if (group.testUrl != null && group.testUrl!.isNotEmpty)
          group.testUrl!,
    };
    final delayMap = ref.read(delayDataSourceProvider);
    final seed = <Delay>[
      for (final testUrl in testUrls)
        for (final entry in ModStore.delayCache.entries)
          if (entry.key.startsWith(prefix) &&
              !(delayMap[testUrl] ?? const {})
                  .containsKey(entry.key.substring(prefix.length)))
            Delay(
              name: entry.key.substring(prefix.length),
              url: testUrl,
              value: entry.value[0],
            ),
    ];
    if (seed.isNotEmpty) {
      ref.read(delayDataSourceProvider.notifier).setDelays(seed);
    }
  }

  Future<void> changeProxy({
    required String groupName,
    required String proxyName,
  }) async {
    final profilesAction = ref.read(profilesActionProvider.notifier);
    final rollbackName =
        _pendingSelectedRollback.remove(groupName) ??
        _currentSelectedName(groupName);
    profilesAction.updateCurrentSelectedMap(groupName, proxyName);
    final sync = ref.read(coreStateSyncProvider);
    final bool changed;
    sync.selectStarted(groupName);
    try {
      final result = await _core.api.selectProxy(groupName, proxyName);
      sync.selectEnded(groupName, result.seq);
      changed = result.changed;
    } catch (error) {
      commonPrint.log(
        'changeProxy($groupName -> $proxyName) failed: $error',
        logLevel: coreFailureLogLevel(error),
      );
      profilesAction.updateCurrentSelectedMap(groupName, rollbackName);
      sync.selectEnded(groupName, null);
      dialogs.showBanner(
        currentAppLocalizations.changeProxyFailedTip,
        level: BannerLevel.error,
      );
      return;
    }
    if (!changed) {
      return;
    }
    try {
      if (ref.read(appSettingProvider).closeConnections) {
        await _core.api.closeConnections();
      } else {
        await _core.api.resetNetwork();
      }
    } catch (error) {
      commonPrint.log(
        'changeProxy($groupName -> $proxyName) connection reset failed: $error',
        logLevel: coreFailureLogLevel(error),
      );
    }
    // After the reset, which closes the probes out through the tunnel too.
    ref.read(routeTrackerProvider.notifier).markPicked();
  }

  Future<void> updateProvider(
    ExternalProvider provider, {
    bool showLoading = false,
  }) async {
    final operation = showLoading
        ? ref
              .read(updatingKeysProvider.notifier)
              .start(provider.updatingKey, scope: UpdatingScope.core)
        : null;
    try {
      final clashProvidersAction = ref.read(
        clashProvidersActionProvider.notifier,
      );
      final ruleSet = await clashProvidersAction.remoteProviderOf(provider);
      if (ruleSet != null) {
        await clashProvidersAction.syncRemote(ruleSet);
      }
      await _core.api.updateProvider(provider.name);
      ref
          .read(providersProvider.notifier)
          .setProvider(await _core.api.getExternalProvider(provider.name));
    } finally {
      if (operation != null) {
        ref
            .read(updatingKeysProvider.notifier)
            .stop(provider.updatingKey, operation);
      }
    }
  }

  Future<void> sideLoadExternalProvider(
    ExternalProvider provider,
    String data, {
    bool showLoading = false,
  }) async {
    final operation = showLoading
        ? ref
              .read(updatingKeysProvider.notifier)
              .start(provider.updatingKey, scope: UpdatingScope.core)
        : null;
    try {
      await _core.api.sideLoadProvider(provider.name, data);
      ref
          .read(providersProvider.notifier)
          .setProvider(await _core.api.getExternalProvider(provider.name));
    } finally {
      if (operation != null) {
        ref
            .read(updatingKeysProvider.notifier)
            .stop(provider.updatingKey, operation);
      }
    }
  }

  Future<void> addToLocalProxies(String proxyName) async {
    final appLocalizations = currentAppLocalizations;
    final definition = await _core.api.proxyDefinition(proxyName);
    if (definition == null) {
      throw MessageException(
        appLocalizations.customIssueMissingProxies(proxyName),
      );
    }
    final (proxies, groupNames) = await (
      database.customProxiesDao.query().get(),
      database.proxyGroupsDao.names().get(),
    ).wait;
    final (:name, :added) = importProxy(
      definition,
      existing: [for (final proxy in proxies) proxy.definition],
      groupNames: groupNames.toSet(),
    );
    if (added == null) {
      dialogs.showBanner(appLocalizations.alreadyInLocalProxies(name));
      return;
    }
    final order = indexing.generateKeyBetween(
      proxies.map((proxy) => proxy.order).nonNulls.lastOrNull,
      null,
    );
    await database.customProxies.put(
      CustomProxy.fromDefinition(added).copyWith(order: order).toCompanion(),
    );
    dialogs.showBanner(appLocalizations.addedToLocalProxies(name));
  }

  /// A tap on one node does not wait behind the tests already queued.
  Future<void> proxyDelayTest(Proxy proxy, [String? testUrl]) async {
    await _runDelayTests([
      (proxies: [proxy], testUrl: testUrl),
    ], queued: false);
    await _autoSwitchInvalidSelected();
    await applySmartSelection();
  }

  Future<void> delayTest(List<Proxy> proxies, [String? testUrl]) async {
    await _runDelayTests([(proxies: proxies, testUrl: testUrl)]);
    _lastContinuousAt = DateTime.now().millisecondsSinceEpoch;
    ref.read(sortNumProvider.notifier).add();
    await _autoSwitchInvalidSelected();
    await applySmartSelection();
  }

  Future<void> delayTestGroups(List<Group> groups) async {
    await _runDelayTests([
      for (final group in groups) (proxies: group.all, testUrl: group.testUrl),
    ]);
    _lastContinuousAt = DateTime.now().millisecondsSinceEpoch;
    ref.read(sortNumProvider.notifier).add();
    await _autoSwitchInvalidSelected();
    await applySmartSelection();
  }

  Future<void> delayTestPageGroup(
    String groupName, {
    bool matchSearch = true,
  }) async {
    final group = ref.read(groupsProvider).getGroup(groupName);
    if (group == null) {
      return;
    }
    final testing = ref.read(delayTestingGroupsProvider.notifier);
    if (!testing.start(groupName)) {
      return;
    }
    try {
      final query = SearchQuery(
        matchSearch ? ref.read(queryProvider(QueryTag.proxies)) : '',
      );
      await delayTest(
        group.all.whereMatches(query, (proxy) => proxy.searchFields).toList(),
        group.testUrl,
      );
    } finally {
      testing.stop(groupName);
    }
  }

  List<_DelayTestTarget> _resolveDelayTestTargets(
    List<_DelayTestBatch> batches,
  ) {
    final groups = ref.read(groupsProvider);
    final selectedMap = ref.read(
      currentProfileProvider.select((state) => state?.selectedMap ?? {}),
    );
    final seen = <String>{};
    final targets = <_DelayTestTarget>[];
    for (final batch in batches) {
      final fallbackTestUrl = ref.read(realTestUrlProvider(batch.testUrl));
      for (final proxy in batch.proxies) {
        final state = computeRealSelectedProxyState(
          proxy.name,
          groups: groups,
          selectedMap: selectedMap,
        );
        if (state.proxyName.isEmpty) {
          continue;
        }
        final currentTestUrl = state.testUrl.takeFirstValid([fallbackTestUrl]);
        final key = delayTestKey(currentTestUrl, state.proxyName);
        if (!seen.add(key)) {
          continue;
        }
        targets.add(
          _DelayTestTarget(
            proxyName: state.proxyName,
            testUrl: currentTestUrl,
            key: key,
          ),
        );
      }
    }
    return targets;
  }

  Future<void> _runDelayTests(
    List<_DelayTestBatch> batches, {
    bool queued = true,
  }) async {
    final targets = _resolveDelayTestTargets(batches);
    if (targets.isEmpty) {
      return;
    }
    final window = _delayWindow ??= _DelayWindow({
      for (final entry in ref.read(delayDataSourceProvider).entries)
        entry.key: {...entry.value},
    });
    final pending = ref.read(pendingDelayTestsProvider.notifier);
    final timeout = ref.read(appSettingProvider).delayTestTimeout;
    final added = [
      for (final target in targets)
        if (!window.probes.containsKey(target.key)) target,
    ];
    pending.queue(added.map((target) => target.key));
    for (final target in added) {
      Future<void> probe() => _probeDelay(window, target, timeout);
      final settled = queued ? window.pool.run(probe) : probe();
      window.probes[target.key] = settled.whenComplete(() {
        window.probes.remove(target.key);
        if (window.cancelled.isCompleted) {
          return;
        }
        pending.finish(target.key);
        if (window.probes.isEmpty) {
          _delayWindow = null;
        }
      });
    }
    await Future.wait([
      for (final target in targets) window.probes[target.key]!,
    ]);
  }

  Future<void> _probeDelay(
    _DelayWindow window,
    _DelayTestTarget target,
    int timeout,
  ) async {
    if (window.cancelled.isCompleted) {
      return;
    }
    ref.read(pendingDelayTestsProvider.notifier).start(target.key);
    try {
      final result = await _core.api.testDelay(
        target.proxyName,
        url: target.testUrl,
        timeout: timeout,
        abort: window.cancelled.future,
      );
      if (!window.cancelled.isCompleted) {
        setDelays([delayOf(result)]);
      }
    } catch (error) {
      if (window.cancelled.isCompleted) {
        return;
      }
      commonPrint.log(
        'Delay test failed for ${target.proxyName}: $error',
        logLevel: coreFailureLogLevel(error),
      );
      if (error is CoreMethodException && error.isCoreUnavailable) {
        cancelDelayTests();
      }
    }
  }

  List<Proxy> _expandLeafProxies(Group group, List<Group> groups) {
    final seen = <String>{};
    final result = <Proxy>[];
    void visit(Group current, Set<String> path) {
      if (!path.add(current.name)) return;
      for (final proxy in current.all) {
        final sub = groups.getGroup(proxy.name);
        if (sub != null) {
          visit(sub, path);
        } else if (proxy.name == 'DIRECT' ||
            isRealProxy(proxy, {for (final g in groups) g.name})) {
          if (seen.add(proxy.name)) result.add(proxy);
        }
      }
      path.remove(current.name);
    }

    visit(group, {});
    return result;
  }

  bool _isFresh(String proxyName, int windowMillis) {
    final profileId = ref.read(currentProfileIdProvider);
    if (profileId == null) return false;
    final entry = ModStore.delayCache['$profileId|$proxyName'];
    if (entry == null) return false;
    return DateTime.now().millisecondsSinceEpoch - entry[1] < windowMillis;
  }

  int _freshWindowMillis() {
    final interval = ModStore.autoTestIntervalSeconds(
      ref.read(currentProfileIdProvider),
    );
    final windowSeconds = interval > 300 ? interval : 300;
    return windowSeconds * 1000;
  }

  void _onEnterProxiesPage() {
    _seedDelayCache(ref.read(currentProfileIdProvider), force: true);
    final profile = ref.read(currentProfileProvider);
    final groups = ref.read(groupsProvider);
    final style = ref.read(proxiesStyleSettingProvider);
    if (style.type == ProxiesType.tab) {
      final name = profile?.currentGroupName;
      if (name != null && name.isNotEmpty) {
        unawaited(maybeAutoTestGroup(name));
      }
    } else {
      for (final name in profile?.unfoldSet ?? const <String>{}) {
        if (groups.getGroup(name) != null) {
          unawaited(maybeAutoTestGroup(name));
        }
      }
    }
  }

  /// Enter/switch-group auto test: stale leaves only, skipped when at
  /// least 70% of the group's leaves are fresh.
  Future<void> maybeAutoTestGroup(String groupName) async {
    if (ref.read(currentPageLabelProvider) != PageLabel.proxies ||
        !ref.read(appVisibleProvider) ||
        ref.read(coreStatusProvider) != CoreStatus.connected) {
      return;
    }
    _seedDelayCache(ref.read(currentProfileIdProvider), force: true);
    if (!_autoTestingGroups.add(groupName)) return;
    try {
      final groups = ref.read(groupsProvider);
      final group = groups.getGroup(groupName);
      if (group == null) return;
      final leaves = _expandLeafProxies(group, groups);
      if (leaves.isEmpty) return;
      final window = _freshWindowMillis();
      final stale = [
        for (final proxy in leaves)
          if (!_isFresh(proxy.name, window)) proxy,
      ];
      if (stale.length * 10 <= leaves.length * 3) return;
      await delayTest(stale, group.testUrl);
    } finally {
      _autoTestingGroups.remove(groupName);
    }
  }

  void _continuousTick() {
    final interval = ModStore.autoTestIntervalSeconds(
      ref.read(currentProfileIdProvider),
    );
    if (interval <= 0 ||
        ModStore.speedTestRunning ||
        ref.read(currentPageLabelProvider) != PageLabel.proxies ||
        !ref.read(appVisibleProvider) ||
        ref.read(coreStatusProvider) != CoreStatus.connected) {
      return;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastContinuousAt < interval * 1000) return;
    if (_delayWindow != null && _delayWindow!.probes.isNotEmpty) return;
    final profile = ref.read(currentProfileProvider);
    final groups = ref.read(groupsProvider);
    Group? group;
    final style = ref.read(proxiesStyleSettingProvider);
    if (style.type == ProxiesType.tab) {
      group = groups.getGroup(profile?.currentGroupName ?? '');
    } else {
      for (final name in profile?.unfoldSet ?? const <String>{}) {
        group = groups.getGroup(name);
        if (group != null) break;
      }
    }
    if (group == null) return;
    _lastContinuousAt = now;
    final leaves = _expandLeafProxies(group, groups);
    if (leaves.isEmpty) return;
    unawaited(
      _runDelayTests([(proxies: leaves, testUrl: group.testUrl)]).then(
        (_) async {
          _lastContinuousAt = DateTime.now().millisecondsSinceEpoch;
          await _autoSwitchInvalidSelected();
          await applySmartSelection();
        },
      ),
    );
  }

  /// Selector group whose pick just tested dead (and is hidden) moves to
  /// the fastest live real proxy; subgroups only when no real proxy lives.
  Future<void> _autoSwitchInvalidSelected() async {
    final hide = ref.read(
      proxiesStyleSettingProvider.select((state) => state.hideTimeoutProxies),
    );
    if (!hide) return;
    final groups = ref.read(groupsProvider);
    final selectedMap = ref.read(selectedMapProvider);
    final delayMap = ref.read(delayDataSourceProvider);
    final defaultTestUrl = ref.read(
      patchClashConfigProvider.select((state) => state.testUrl),
    );
    final groupNames = {for (final g in groups) g.name};
    for (final group in groups) {
      if (group.type != GroupType.Selector) continue;
      final selected = group.getCurrentSelectedName(
        selectedMap[group.name] ?? '',
      );
      if (selected.isEmpty || groupNames.contains(selected)) continue;
      final testUrl = group.testUrl.takeFirstValid([defaultTestUrl]);
      final delays = delayMap[testUrl] ?? const <String, int?>{};
      final selectedDelay = delays[selected];
      if (selectedDelay == null || selectedDelay > 0) continue;
      if (!_isFresh(selected, _freshWindowMillis())) continue;
      String? bestName;
      var bestDelay = 1 << 62;
      String? bestGroupName;
      var bestGroupDelay = 1 << 62;
      for (final proxy in group.all) {
        if (proxy.name == selected) continue;
        if (isRealProxy(proxy, groupNames)) {
          final delay = delays[proxy.name];
          if (delay != null && delay > 0 && delay < bestDelay) {
            bestDelay = delay;
            bestName = proxy.name;
          }
        } else if (groupNames.contains(proxy.name)) {
          final state = computeProxyDelayState(
            proxyName: proxy.name,
            testUrl: testUrl,
            groups: groups,
            selectedMap: selectedMap,
            delayMap: delayMap,
          );
          if (state.delay > 0 && state.delay < bestGroupDelay) {
            bestGroupDelay = state.delay;
            bestGroupName = proxy.name;
          }
        }
      }
      var target = bestName ?? bestGroupName;
      if (ModStore.smartSelect && bestName != null) {
        final pick = smartPick(_smartCandidates(group, delays, groupNames));
        if (pick != null) target = pick.name;
      }
      if (target != null) {
        await changeProxy(groupName: group.name, proxyName: target);
      }
    }
  }

  double? _knownSpeed(String proxyName, int nowMillis) {
    final entry = ModStore.speedEntryOf(
      ref.read(currentProfileIdProvider),
      proxyName,
    );
    if (entry == null || entry.$1 <= 0) return null;
    if (nowMillis - entry.$2 > const Duration(days: 7).inMilliseconds) {
      return null;
    }
    return entry.$1;
  }

  List<SmartCandidate> _smartCandidates(
    Group group,
    Map<String, int?> delays,
    Set<String> groupNames,
  ) {
    final now = DateTime.now().millisecondsSinceEpoch;
    return [
      for (final proxy in group.all)
        if (isRealProxy(proxy, groupNames))
          SmartCandidate(
            name: proxy.name,
            delay: delays[proxy.name] ?? 0,
            speed: _knownSpeed(proxy.name, now),
          ),
    ];
  }

  Future<void> setSmartSelect(bool value) async {
    await ModStore.setSmartSelect(value);
    if (value) {
      await applySmartSelection();
    } else {
      await _releaseSmartPins();
    }
  }

  /// Unpins only groups smart selection pinned itself; manual pins stay.
  Future<void> _releaseSmartPins() async {
    final profileId = ref.read(currentProfileIdProvider);
    if (profileId == null ||
        ref.read(coreStatusProvider) != CoreStatus.connected) {
      return;
    }
    final prefix = '$profileId|';
    final recorded = [
      for (final entry in ModStore.smartPins.entries)
        if (entry.key.startsWith(prefix)) entry,
    ];
    if (recorded.isEmpty) return;
    final groups = ref.read(groupsProvider);
    final worker = ref.read(proxyWorkerProvider);
    for (final entry in recorded) {
      final groupName = entry.key.substring(prefix.length);
      final group = groups.getGroup(groupName);
      if (group == null || group.type != GroupType.URLTest) {
        await ModStore.setSmartPin(profileId, groupName, null);
        continue;
      }
      if (worker.fixedOf(groupName) != entry.value) {
        await ModStore.setSmartPin(profileId, groupName, null);
        continue;
      }
      await changeProxy(groupName: groupName, proxyName: '');
      await updateGroups();
      if (worker.fixedOf(groupName) != entry.value) {
        await ModStore.setSmartPin(profileId, groupName, null);
      }
    }
  }

  /// Pins the combined delay+speed winner in each url-test group. The
  /// kernel keeps a live pin and falls back to fastest delay when it dies,
  /// so this only re-pins on fresh data and a clear win.
  Future<void> applySmartSelection() async {
    if (!ModStore.smartSelect) {
      await _releaseSmartPins();
      return;
    }
    if (_smartApplying ||
        ref.read(coreStatusProvider) != CoreStatus.connected) {
      return;
    }
    final profileId = ref.read(currentProfileIdProvider);
    if (profileId == null) return;
    _smartApplying = true;
    try {
      final groups = ref.read(groupsProvider);
      final delayMap = ref.read(delayDataSourceProvider);
      final defaultTestUrl = ref.read(
        patchClashConfigProvider.select((state) => state.testUrl),
      );
      final groupNames = {for (final g in groups) g.name};
      final worker = ref.read(proxyWorkerProvider);
      final window = _freshWindowMillis();
      final now = DateTime.now().millisecondsSinceEpoch;
      for (final group in groups) {
        if (group.type != GroupType.URLTest) continue;
        final testUrl = group.testUrl.takeFirstValid([defaultTestUrl]);
        final delays = delayMap[testUrl] ?? const <String, int?>{};
        final pick = smartPick(_smartCandidates(group, delays, groupNames));
        if (pick == null || pick.allUnknown) continue;
        final fixed = worker.fixedOf(group.name);
        var recorded = ModStore.smartPinOf(profileId, group.name);
        final pending = _smartPendingPin['$profileId|${group.name}'];
        if (pending != null) {
          if (fixed == pending.$1) {
            recorded = pending.$1;
            await ModStore.setSmartPin(profileId, group.name, pending.$1);
            _smartPendingPin.remove('$profileId|${group.name}');
          } else if (now - pending.$2 >
              const Duration(seconds: 30).inMilliseconds) {
            _smartPendingPin.remove('$profileId|${group.name}');
          }
        }
        if (fixed != null &&
            fixed.isNotEmpty &&
            fixed != recorded &&
            fixed != pick.name) {
          continue;
        }
        final current = group.realNow;
        if (current == pick.name) {
          if (recorded != pick.name) {
            await ModStore.setSmartPin(profileId, group.name, pick.name);
          }
          continue;
        }
        if (groupNames.contains(current)) continue;
        if (!_isFresh(pick.name, window)) continue;
        final currentDelay = delays[current];
        final rescue = currentDelay == null || currentDelay <= 0;
        if (!rescue) {
          if (!_isFresh(current, window)) continue;
          final currentSpeed = _knownSpeed(current, now) ?? pick.medianSpeed;
          final clearlyBetter =
              (pick.estimatedSpeed >= currentSpeed * 1.5 &&
                  pick.delay <= currentDelay + 100) ||
              (pick.delay <= currentDelay * 0.6 &&
                  pick.estimatedSpeed >= currentSpeed * 0.8);
          if (!clearlyBetter) continue;
          final last = _smartCooldown['$profileId|${group.name}'] ?? 0;
          if (now - last < const Duration(minutes: 10).inMilliseconds) {
            continue;
          }
        }
        _smartPendingPin['$profileId|${group.name}'] = (pick.name, now);
        await changeProxy(groupName: group.name, proxyName: pick.name);
        await updateGroups();
        if (worker.fixedOf(group.name) == pick.name) {
          await ModStore.setSmartPin(profileId, group.name, pick.name);
          _smartPendingPin.remove('$profileId|${group.name}');
          _smartCooldown['$profileId|${group.name}'] = now;
        }
      }
    } finally {
      _smartApplying = false;
    }
  }
}
