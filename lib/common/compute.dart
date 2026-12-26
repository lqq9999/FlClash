import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/custom_proxy_names.dart';
import 'package:fl_clash/models/models.dart';
import 'package:freezed_annotation/freezed_annotation.dart'
    show EqualUnmodifiableListView;

import 'proxy_index.dart';
import 'string.dart';

List<Group> computeSort({
  required List<Group> groups,
  required ProxiesSortType sortType,
  required DelayMap delayMap,
  required Map<String, String> selectedMap,
  required String defaultTestUrl,
}) {
  return switch (sortType) {
    ProxiesSortType.none => [
      for (final group in groups) group.copyWith(all: group.all),
    ],
    ProxiesSortType.name => [
      for (final group in groups)
        group.copyWith(all: fastSortProxiesByName(group.all)),
    ],
    ProxiesSortType.delay => _sortGroupsByDelay(
      groups: groups,
      delayMap: delayMap,
      selectedMap: selectedMap,
      defaultTestUrl: defaultTestUrl,
    ),
  };
}

/// Smart sort lives outside [ProxiesSortType]: a new enum value would
/// need codegen for the generated JSON map, unavailable locally. It
/// orders by the same delay+speed rule smart selection picks with, so
/// the first proxy is the one automatic selection would choose.
List<Group> sortGroupsSmart({
  required List<Group> groups,
  required DelayMap delayMap,
  required Map<String, double> speedMap,
  required String defaultTestUrl,
  Map<String, List<String>> pinnedByGroup = const {},
}) {
  return [
    for (final group in groups)
      if (group.name.contains('全部节点') || group.name.contains('所有节点'))
        group
      else
        group.copyWith(
          all: sortRealProxiesSmart(
            proxies: group.all,
            delays:
                delayMap[group.testUrl.takeFirstValid([defaultTestUrl])] ??
                const {},
            speedMap: speedMap,
            groupNames: {for (final g in groups) g.name},
            pinnedNames: pinnedByGroup[group.name] ?? const [],
          ),
        ),
  ];
}

/// Live proxies within the delay tier (at most max(300ms, twice the
/// fastest delay)) come first, ordered by estimated speed; unknown
/// speeds (absent from [speedMap]: untested, failed, or stale) count
/// as the tier median. Speeds within 10% of each other form a band
/// ordered by delay, matching the smart pick's close-speed rule
/// without a non-transitive comparator. Live proxies outside the tier
/// follow by delay; dead or untested proxies keep their order last.
/// Only real proxies move, like the delay sort.
List<Proxy> sortRealProxiesSmart({
  required List<Proxy> proxies,
  required Map<String, int?> delays,
  required Map<String, double> speedMap,
  required Set<String> groupNames,
  List<String> pinnedNames = const [],
}) {
  final real = [
    for (final proxy in proxies)
      if (isRealProxy(proxy, groupNames)) proxy,
  ];
  if (real.length <= 1) return proxies;
  final pinned = <Proxy>[];
  final rest = [...real];
  for (final name in pinnedNames) {
    final index = rest.indexWhere((proxy) => proxy.name == name);
    if (index >= 0) pinned.add(rest.removeAt(index));
  }
  final sorted = [...pinned, ..._smartOrder(rest, delays, speedMap)];
  var index = 0;
  return EqualUnmodifiableListView<Proxy>([
    for (final proxy in proxies)
      isRealProxy(proxy, groupNames) ? sorted[index++] : proxy,
  ]);
}

List<Proxy> _smartOrder(
  List<Proxy> real,
  Map<String, int?> delays,
  Map<String, double> speedMap,
) {
  final indexed = real.indexed.toList();
  int delayOf((int, Proxy) entry) => delays[entry.$2.name] ?? 0;
  final live = [
    for (final entry in indexed)
      if (delayOf(entry) > 0) entry,
  ];
  final dead = [
    for (final entry in indexed)
      if (delayOf(entry) <= 0) entry,
  ];
  var fastest = 0;
  for (final entry in live) {
    final delay = delayOf(entry);
    if (fastest == 0 || delay < fastest) fastest = delay;
  }
  final tierLimit = fastest * 2 > 300 ? fastest * 2 : 300;
  final tier = [
    for (final entry in live)
      if (delayOf(entry) <= tierLimit) entry,
  ];
  final outside = [
    for (final entry in live)
      if (delayOf(entry) > tierLimit) entry,
  ]..sort((a, b) {
    final byDelay = delayOf(a).compareTo(delayOf(b));
    return byDelay != 0 ? byDelay : a.$1.compareTo(b.$1);
  });
  final known = [
    for (final entry in tier)
      if ((speedMap[entry.$2.name] ?? 0) > 0) speedMap[entry.$2.name]!,
  ]..sort();
  final median = known.isEmpty
      ? 0.0
      : known.length.isOdd
      ? known[known.length ~/ 2]
      : (known[known.length ~/ 2 - 1] + known[known.length ~/ 2]) / 2;
  double estimated((int, Proxy) entry) {
    final speed = speedMap[entry.$2.name] ?? 0;
    return speed > 0 ? speed : median;
  }

  tier.sort((a, b) {
    final bySpeed = estimated(b).compareTo(estimated(a));
    if (bySpeed != 0) return bySpeed;
    final byDelay = delayOf(a).compareTo(delayOf(b));
    return byDelay != 0 ? byDelay : a.$1.compareTo(b.$1);
  });
  final tierSorted = <(int, Proxy)>[];
  var bandStart = 0;
  while (bandStart < tier.length) {
    final bandTop = estimated(tier[bandStart]);
    var bandEnd = bandStart + 1;
    while (bandEnd < tier.length &&
        estimated(tier[bandEnd]) >= bandTop * 0.9) {
      bandEnd++;
    }
    final band = tier.sublist(bandStart, bandEnd)
      ..sort((a, b) {
        final byDelay = delayOf(a).compareTo(delayOf(b));
        return byDelay != 0 ? byDelay : a.$1.compareTo(b.$1);
      });
    tierSorted.addAll(band);
    bandStart = bandEnd;
  }
  return [
    for (final entry in [...tierSorted, ...outside, ...dead]) entry.$2,
  ];
}

/// By measured download speed, in layers: fresh results (within 7
/// days) first, then stale ones, then never tested by delay, then
/// failed tests last. Equal speeds put the lower delay first.
List<Group> sortGroupsBySpeed({
  required List<Group> groups,
  required DelayMap delayMap,
  required Map<String, (double, int)> speedEntries,
  required String defaultTestUrl,
  int? nowMillis,
}) {
  final now = nowMillis ?? DateTime.now().millisecondsSinceEpoch;
  return [
    for (final group in groups)
      if (group.name.contains('全部节点') || group.name.contains('所有节点'))
        group
      else
        group.copyWith(
          all: sortRealProxiesBySpeed(
            proxies: group.all,
            delays:
                delayMap[group.testUrl.takeFirstValid([defaultTestUrl])] ??
                const {},
            speedEntries: speedEntries,
            groupNames: {for (final g in groups) g.name},
            nowMillis: now,
          ),
        ),
  ];
}

List<Proxy> sortRealProxiesBySpeed({
  required List<Proxy> proxies,
  required Map<String, int?> delays,
  required Map<String, (double, int)> speedEntries,
  required Set<String> groupNames,
  required int nowMillis,
}) {
  final real = [
    for (final proxy in proxies)
      if (isRealProxy(proxy, groupNames)) proxy,
  ];
  if (real.length <= 1) return proxies;
  final freshWindow = const Duration(days: 7).inMilliseconds;
  int layerOf(Proxy proxy) {
    final entry = speedEntries[proxy.name];
    if (entry == null) return 2;
    if (entry.$1 <= 0) return 3;
    return nowMillis - entry.$2 <= freshWindow ? 0 : 1;
  }

  int delayRank(Proxy proxy) {
    final delay = delays[proxy.name] ?? 0;
    return delay > 0 ? delay : 1 << 30;
  }

  final indexed = real.indexed.toList()
    ..sort((a, b) {
      final byLayer = layerOf(a.$2).compareTo(layerOf(b.$2));
      if (byLayer != 0) return byLayer;
      if (layerOf(a.$2) <= 1) {
        final bySpeed = speedEntries[b.$2.name]!.$1.compareTo(
          speedEntries[a.$2.name]!.$1,
        );
        if (bySpeed != 0) return bySpeed;
      }
      final byDelay = delayRank(a.$2).compareTo(delayRank(b.$2));
      return byDelay != 0 ? byDelay : a.$1.compareTo(b.$1);
    });
  final sorted = [for (final entry in indexed) entry.$2];
  var index = 0;
  return EqualUnmodifiableListView<Proxy>([
    for (final proxy in proxies)
      isRealProxy(proxy, groupNames) ? sorted[index++] : proxy,
  ]);
}

List<Group> _sortGroupsByDelay({
  required List<Group> groups,
  required DelayMap delayMap,
  required Map<String, String> selectedMap,
  required String defaultTestUrl,
}) {
  final ranksByUrl = <String, Map<String, int>>{};
  final result = <Group>[];
  for (final group in groups) {
    final testUrl = group.testUrl.takeFirstValid([defaultTestUrl]);
    final groupRanks = ranksByUrl[testUrl] ??= groupDelayRanks(
      groups: groups,
      testUrl: testUrl,
      selectedMap: selectedMap,
      delayMap: delayMap,
    );
    if (group.name.contains('全部节点') || group.name.contains('所有节点')) {
      result.add(group);
      continue;
    }
    result.add(
      group.copyWith(
        all: sortRealProxiesByDelay(
          proxies: group.all,
          delayMap: delayMap,
          testUrl: testUrl,
          groupRanks: groupRanks,
        ),
      ),
    );
  }
  return result;
}

bool isRealProxy(Proxy proxy, Set<String> groupNames) {
  return !groupNames.contains(proxy.name) &&
      !reservedProxyNames.contains(proxy.name) &&
      !_unprobeableProxyTypes.contains(proxy.type) &&
      proxy.type != 'Direct';
}

/// Only real proxies move; subgroups and built-ins keep their slots.
List<Proxy> sortRealProxiesByDelay({
  required List<Proxy> proxies,
  required DelayMap delayMap,
  required String testUrl,
  required Map<String, int> groupRanks,
}) {
  final groupNames = groupRanks.keys.toSet();
  final real = [
    for (final proxy in proxies)
      if (isRealProxy(proxy, groupNames)) proxy,
  ];
  if (real.length <= 1) return proxies;
  final sorted = fastSortProxiesByDelay(
    proxies: real,
    delayMap: delayMap,
    testUrl: testUrl,
    groupRanks: groupRanks,
  );
  var index = 0;
  return EqualUnmodifiableListView<Proxy>([
    for (final proxy in proxies)
      isRealProxy(proxy, groupNames) ? sorted[index++] : proxy,
  ]);
}

/// Built-in adapters whose delay probe always fails, so a timeout says nothing.
const _unprobeableProxyTypes = {
  'Reject',
  'RejectDrop',
  'Pass',
  'PassRule',
  'Rematch',
  'Compatible',
  'Dns',
};

List<Group> computeHideTimeout({
  required List<Group> groups,
  required List<Group> allGroups,
  required DelayMap delayMap,
  required Map<String, String> selectedMap,
  required String defaultTestUrl,
  Map<String, List<String>> pinnedByGroup = const {},
  Map<(String, String), bool> hideDebounce = const {},
}) {
  if (delayMap.isEmpty && hideDebounce.isEmpty) {
    return groups;
  }
  List<Group>? updated;
  for (var g = 0; g < groups.length; g++) {
    final group = groups[g];
    final testUrl = group.testUrl.takeFirstValid([defaultTestUrl]);
    final delays = delayMap[testUrl] ?? const <String, int?>{};
    final proxies = group.all;
    List<Proxy>? visible;
    for (var i = 0; i < proxies.length; i++) {
      final proxy = proxies[i];
      final delay = delays[proxy.name];
      final debounced = hideDebounce[(testUrl, proxy.name)];
      if (!(debounced ?? (delay != null && delay <= 0))) {
        visible?.add(proxy);
        continue;
      }
      // Subgroups stay: hiding one takes away the only way to choose it
      // where the mode does not show it on its own. The selected real proxy
      // hides like any other. A manually pinned proxy stays too: the
      // user put it in front on purpose.
      if (allGroups.getGroup(proxy.name) != null ||
          _unprobeableProxyTypes.contains(proxy.type) ||
          (pinnedByGroup[group.name]?.contains(proxy.name) ?? false)) {
        visible?.add(proxy);
        continue;
      }
      visible ??= proxies.sublist(0, i);
    }
    if (visible == null || visible.isEmpty) {
      updated?.add(group);
      continue;
    }
    updated ??= groups.sublist(0, g);
    updated.add(group.copyWith(all: EqualUnmodifiableListView<Proxy>(visible)));
  }
  return updated == null ? groups : EqualUnmodifiableListView<Group>(updated);
}

SelectedProxyState getRealSelectedProxyState(
  SelectedProxyState state, {
  required List<Group> groups,
  required Map<String, String> selectedMap,
}) {
  if (state.proxyName.isEmpty) return state;
  final group = groups.getGroup(state.proxyName);
  final newState = state.copyWith(group: true);
  if (group == null) return newState;
  final currentSelectedName = group.getCurrentSelectedName(
    selectedMap[newState.proxyName] ?? '',
  );
  if (currentSelectedName.isEmpty) {
    return newState;
  }
  return getRealSelectedProxyState(
    newState.copyWith(proxyName: currentSelectedName, testUrl: group.testUrl),
    groups: groups,
    selectedMap: selectedMap,
  );
}

SelectedProxyState computeRealSelectedProxyState(
  String proxyName, {
  required List<Group> groups,
  required Map<String, String> selectedMap,
}) {
  return getRealSelectedProxyState(
    SelectedProxyState(proxyName: proxyName),
    groups: groups,
    selectedMap: selectedMap,
  );
}

String delayTestKey(String testUrl, String proxyName) {
  return '$testUrl\u0000$proxyName';
}

DelayState computeProxyDelayState({
  required String proxyName,
  required String testUrl,
  required List<Group> groups,
  required Map<String, String> selectedMap,
  required DelayMap delayMap,
}) {
  final state = computeRealSelectedProxyState(
    proxyName,
    groups: groups,
    selectedMap: selectedMap,
  );
  final currentDelayMap =
      delayMap[state.testUrl.takeFirstValid([testUrl])] ?? {};
  final delay = currentDelayMap[state.proxyName];
  return DelayState(delay: delay ?? 0, group: state.group);
}
