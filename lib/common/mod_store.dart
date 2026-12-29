import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'exit_geo.dart';
import 'local_node_sort.dart';
import 'proxy_flag.dart';
import 'speed_test.dart';

/// How proxies order inside every group; one global pick. [none] and
/// [name] are the upstream default (config order) and by-name orders.
enum ModSortMode { smart, pinnedSmart, delay, speed, none, name }

/// Mod-only settings kept in SharedPreferences under `mod_` keys, apart from
/// the freezed config models so no codegen is needed. The whole preferences
/// file rides along in the app backup, so these survive backup/restore.
class ModStore {
  ModStore._();

  static SharedPreferences? _prefs;
  static Future<void>? _loading;

  static Future<void> ensureLoaded() {
    return _loading ??= SharedPreferences.getInstance().then((prefs) {
      _prefs = prefs;
    });
  }

  static bool get isLoaded => _prefs != null;

  // --- Animation speed: 0 standard, 1 fast, 2 extreme, 3 off. ---
  static int get animationSpeed => _prefs?.getInt('mod_animation_speed') ?? 1;

  static Future<void> setAnimationSpeed(int value) async {
    await ensureLoaded();
    await _prefs?.setInt('mod_animation_speed', value);
  }

  static double get animationTimeDilation => switch (animationSpeed) {
    0 => 1.0,
    2 => 0.3,
    3 => 0.3, // not lower: timeDilation also scales scroll fling physics
    _ => 0.5,
  };

  static bool get animationsDisabled => animationSpeed == 3;

  // --- Delay cache: "profileId|proxyName" -> [delayMs, testedAtMillis]. ---
  static Map<String, List<int>>? _delayCache;

  static Map<String, List<int>> get delayCache {
    final cached = _delayCache;
    if (cached != null) return cached;
    final raw = _prefs?.getString('mod_delay_cache');
    final result = <String, List<int>>{};
    if (raw != null) {
      try {
        final decoded = json.decode(raw) as Map<String, dynamic>;
        for (final entry in decoded.entries) {
          final value = entry.value;
          if (value is List && value.length == 2) {
            result[entry.key] = [
              (value[0] as num).toInt(),
              (value[1] as num).toInt(),
            ];
          }
        }
      } catch (_) {}
    }
    return _delayCache = result;
  }

  static Timer? _delaySaveTimer;

  static void recordDelay(int? profileId, String proxyName, int delay) {
    if (profileId == null) return;
    final cache = delayCache;
    cache['$profileId|$proxyName'] = [
      delay,
      DateTime.now().millisecondsSinceEpoch,
    ];
    if (cache.length > 3000) {
      final keys = cache.keys.toList()
        ..sort((a, b) => cache[a]![1].compareTo(cache[b]![1]));
      for (final key in keys.take(cache.length - 3000)) {
        cache.remove(key);
      }
    }
    _delaySaveTimer?.cancel();
    _delaySaveTimer = Timer(const Duration(seconds: 2), () {
      unawaited(_saveDelayCache());
    });
  }

  static Future<void> _saveDelayCache() async {
    await ensureLoaded();
    await _prefs?.setString('mod_delay_cache', json.encode(delayCache));
  }

  static Future<void> flushDelayCache() async {
    _delaySaveTimer?.cancel();
    await _saveDelayCache();
  }

  // --- Download speed cache: "profileId|proxyName" -> [mbps, testedAt]. ---
  static Map<String, List<dynamic>>? _speedCache;

  static Map<String, List<dynamic>> get speedCache {
    final cached = _speedCache;
    if (cached != null) return cached;
    final raw = _prefs?.getString('mod_speed_cache');
    final result = <String, List<dynamic>>{};
    if (raw != null) {
      try {
        final decoded = json.decode(raw) as Map<String, dynamic>;
        for (final entry in decoded.entries) {
          final value = entry.value;
          if (value is List && value.length == 2) {
            result[entry.key] = [
              (value[0] as num).toDouble(),
              (value[1] as num).toInt(),
            ];
          }
        }
      } catch (_) {}
    }
    return _speedCache = result;
  }

  static double? speedOf(int? profileId, String proxyName) {
    if (profileId == null) return null;
    return speedCache['$profileId|$proxyName']?[0] as double?;
  }

  /// Speed entry with its test time, for freshness checks.
  static (double, int)? speedEntryOf(int? profileId, String proxyName) {
    if (profileId == null) return null;
    final entry = speedCache['$profileId|$proxyName'];
    if (entry == null) return null;
    return (entry[0] as double, entry[1] as int);
  }

  /// Known speeds by proxy name for one profile, for smart sorting:
  /// positive and measured within 7 days, matching smart selection's
  /// freshness rule. Anything else counts as unknown there.
  static Map<String, double> speedMapOf(int? profileId) {
    if (profileId == null) return const {};
    final prefix = '$profileId|';
    final now = DateTime.now().millisecondsSinceEpoch;
    final freshWindow = const Duration(days: 7).inMilliseconds;
    return {
      for (final entry in speedCache.entries)
        if (entry.key.startsWith(prefix) &&
            (entry.value[0] as double) > 0 &&
            now - (entry.value[1] as int) <= freshWindow)
          entry.key.substring(prefix.length): entry.value[0] as double,
    };
  }

  /// Node being speed-tested right now and its latest sample, shown live
  /// on its card; null outside a test.
  static (int?, String, double)? liveSpeed;

  /// Global proxy sort mode. Before it existed the smart-sort switch
  /// and the upstream sort pick decided, so a missing mode migrates
  /// from those: switch on becomes smart; switch off keeps the
  /// upstream pick ([legacySortType] is its stored name), so an old
  /// default or by-name order survives the upgrade.
  static ModSortMode? _sortMode;

  static ModSortMode get sortMode => resolveSortMode(null);

  static ModSortMode resolveSortMode(String? legacySortType) {
    final cached = _sortMode;
    if (cached != null) return cached;
    final migrated = migrateSortMode(
      stored: _prefs?.getString('mod_sort_mode'),
      smartSwitch: _prefs?.getBool('mod_sort_by_speed') ?? false,
      legacySortType: legacySortType,
    );
    // Without the legacy pick the migration is undecided; answer delay
    // for now but do not cache it over a later informed call.
    if (migrated == null) return ModSortMode.delay;
    return _sortMode = migrated;
  }

  /// The migration above as a pure decision; null while undecided.
  static ModSortMode? migrateSortMode({
    required String? stored,
    required bool smartSwitch,
    required String? legacySortType,
  }) {
    final mode = ModSortMode.values.where((mode) => mode.name == stored);
    if (mode.isNotEmpty) return mode.first;
    if (smartSwitch) return ModSortMode.smart;
    if (legacySortType == null) return null;
    return switch (legacySortType) {
      'none' => ModSortMode.none,
      'name' => ModSortMode.name,
      _ => ModSortMode.delay,
    };
  }

  static Future<void> setSortMode(ModSortMode mode) async {
    _sortMode = mode;
    await ensureLoaded();
    await _prefs?.setString('mod_sort_mode', mode.name);
    await _prefs?.setBool(
      'mod_sort_by_speed',
      mode == ModSortMode.smart || mode == ModSortMode.pinnedSmart,
    );
  }

  /// Manually pinned proxies per profile and group, in pin order:
  /// "profileId|groupName" -> [proxyName]. Names that left the group
  /// are ignored when sorting and dropped on the next editor save.
  static Map<String, List<String>> get pinnedProxies {
    final raw = _prefs?.getString('mod_pinned_proxies');
    if (raw == null) return {};
    try {
      final decoded = json.decode(raw) as Map<String, dynamic>;
      return {
        for (final entry in decoded.entries)
          entry.key: [
            for (final value in entry.value as List) value.toString(),
          ],
      };
    } catch (_) {
      return {};
    }
  }

  static List<String> pinnedOf(int? profileId, String groupName) {
    if (profileId == null) return const [];
    return pinnedProxies['$profileId|$groupName'] ?? const [];
  }

  static Map<String, List<String>> pinnedByGroupOf(int? profileId) {
    if (profileId == null) return const {};
    final prefix = '$profileId|';
    return {
      for (final entry in pinnedProxies.entries)
        if (entry.key.startsWith(prefix) && entry.value.isNotEmpty)
          entry.key.substring(prefix.length): entry.value,
    };
  }

  static Future<void> setPinned(
    int profileId,
    String groupName,
    List<String> proxyNames,
  ) async {
    final map = pinnedProxies;
    if (proxyNames.isEmpty) {
      map.remove('$profileId|$groupName');
    } else {
      map['$profileId|$groupName'] = proxyNames;
    }
    await ensureLoaded();
    await _prefs?.setString('mod_pinned_proxies', json.encode(map));
  }

  /// Every speed entry of one profile by proxy name, stale and failed
  /// included, for the by-speed sort layers.
  static Map<String, (double, int)> speedEntriesOf(int? profileId) {
    if (profileId == null) return const {};
    final prefix = '$profileId|';
    return {
      for (final entry in speedCache.entries)
        if (entry.key.startsWith(prefix))
          entry.key.substring(prefix.length): (
            entry.value[0] as double,
            entry.value[1] as int,
          ),
    };
  }

  // --- Display flags: "profileId|proxyName" -> region code. Manual
  // picks ('' = no flag) always win over the exit-IP results kept
  // apart in the auto map, so a lookup can never overwrite a pick.
  // Both are mod_ keys, so WebDAV backup carries them unasked. ---
  static Map<String, String> _flagMap(String key) {
    final raw = _prefs?.getString(key);
    if (raw == null) return {};
    try {
      final decoded = json.decode(raw) as Map<String, dynamic>;
      return {
        for (final entry in decoded.entries)
          entry.key: entry.value.toString(),
      };
    } catch (_) {
      return {};
    }
  }

  /// Automatic flags are off unless turned on for that profile;
  /// manual picks show either way. Stored per profile in a mod_
  /// key, so WebDAV backup carries the switches unasked.
  static bool autoFlagEnabled(int? profileId) {
    if (profileId == null) return false;
    return _flagMap('mod_proxy_flags_enabled')['$profileId'] == '1';
  }

  static Future<void> setAutoFlagEnabled(int profileId, bool value) async {
    await ensureLoaded();
    final map = _flagMap('mod_proxy_flags_enabled');
    if (value) {
      map['$profileId'] = '1';
    } else {
      map.remove('$profileId');
    }
    await _prefs?.setString('mod_proxy_flags_enabled', json.encode(map));
  }

  static String? manualFlagOf(int? profileId, String proxyName) {
    if (profileId == null) return null;
    return _flagMap('mod_proxy_flags')['$profileId|$proxyName'];
  }

  static String? autoFlagOf(int? profileId, String proxyName) {
    if (profileId == null) return null;
    return _flagMap('mod_proxy_flags_auto')['$profileId|$proxyName'];
  }

  /// Null [code] restores automatic recognition, which also drops
  /// the cached exit-IP answer so it is looked up afresh.
  static Future<void> setManualFlag(
    int profileId,
    String proxyName,
    String? code,
  ) async {
    await ensureLoaded();
    final map = _flagMap('mod_proxy_flags');
    if (code == null) {
      map.remove('$profileId|$proxyName');
      final auto = _flagMap('mod_proxy_flags_auto')
        ..remove('$profileId|$proxyName');
      await _prefs?.setString('mod_proxy_flags_auto', json.encode(auto));
    } else {
      map['$profileId|$proxyName'] = code;
    }
    await _prefs?.setString('mod_proxy_flags', json.encode(map));
  }

  static Future<void> setAutoFlag(
    int profileId,
    String proxyName,
    String code,
  ) async {
    await ensureLoaded();
    final map = _flagMap('mod_proxy_flags_auto');
    map['$profileId|$proxyName'] = code;
    await _prefs?.setString('mod_proxy_flags_auto', json.encode(map));
  }

  /// Flagged display name; the real name is untouched everywhere else.
  static String displayNameOf(int? profileId, String proxyName) {
    return proxyDisplayName(
      proxyName,
      manualCode: manualFlagOf(profileId, proxyName),
      autoCode: autoFlagOf(profileId, proxyName),
      autoEnabled: autoFlagEnabled(profileId),
    );
  }

  static bool needsFlagLookup(int? profileId, String proxyName) {
    return profileId != null &&
        needsExitFlagLookup(
          proxyName,
          manualCode: manualFlagOf(profileId, proxyName),
          autoCode: autoFlagOf(profileId, proxyName),
          autoEnabled: autoFlagEnabled(profileId),
        );
  }

  // --- Last exit region per node, from the six-source lookup. ---
  static ExitGeo? exitGeoOf(int? profileId, String proxyName) {
    if (profileId == null) return null;
    final raw = _prefs?.getString('mod_exit_geo');
    if (raw == null) return null;
    try {
      final decoded = json.decode(raw) as Map<String, dynamic>;
      return ExitGeo.fromJson(decoded['$profileId|$proxyName']);
    } catch (_) {
      return null;
    }
  }

  /// Keeps the lookup result and refreshes the automatic flag from
  /// it; a manual pick is never overwritten.
  static Future<void> recordExitGeo(
    int profileId,
    String proxyName,
    ExitGeo geo,
  ) async {
    await ensureLoaded();
    Map<String, dynamic> map;
    try {
      map =
          json.decode(_prefs?.getString('mod_exit_geo') ?? '{}')
              as Map<String, dynamic>;
    } catch (_) {
      map = {};
    }
    map['$profileId|$proxyName'] = geo.toJson();
    await _prefs?.setString('mod_exit_geo', json.encode(map));
    final code = geo.countryCode?.trim().toUpperCase();
    if (code != null &&
        code.length == 2 &&
        manualFlagOf(profileId, proxyName) == null) {
      await setAutoFlag(profileId, proxyName, code);
    }
  }

  // --- Smart selection (delay + speed), off unless the user enables it. ---
  static bool? _smartSelect;

  static bool get smartSelect =>
      _smartSelect ?? _prefs?.getBool('mod_smart_select') ?? false;

  static Future<void> setSmartSelect(bool value) async {
    _smartSelect = value;
    await ensureLoaded();
    await _prefs?.setBool('mod_smart_select', value);
  }

  /// Groups smart selection pinned itself: "profileId|group" -> proxy name.
  /// A kernel fixed value that differs from this record is a manual pin.
  static Map<String, String> get smartPins {
    final raw = _prefs?.getString('mod_smart_pin');
    if (raw == null) return {};
    try {
      final decoded = json.decode(raw) as Map<String, dynamic>;
      return {
        for (final entry in decoded.entries)
          entry.key: entry.value.toString(),
      };
    } catch (_) {
      return {};
    }
  }

  static String? smartPinOf(int? profileId, String groupName) {
    if (profileId == null) return null;
    return smartPins['$profileId|$groupName'];
  }

  static Future<void> setSmartPin(
    int profileId,
    String groupName,
    String? proxyName,
  ) async {
    final map = smartPins;
    if (proxyName == null || proxyName.isEmpty) {
      map.remove('$profileId|$groupName');
    } else {
      map['$profileId|$groupName'] = proxyName;
    }
    await ensureLoaded();
    await _prefs?.setString('mod_smart_pin', json.encode(map));
  }

  static Future<void> recordSpeed(
    int? profileId,
    String proxyName,
    double mbps,
  ) async {
    if (profileId == null) return;
    final cache = speedCache;
    cache['$profileId|$proxyName'] = [
      mbps,
      DateTime.now().millisecondsSinceEpoch,
    ];
    if (cache.length > 3000) {
      final keys = cache.keys.toList()
        ..sort(
          (a, b) => (cache[a]![1] as int).compareTo(cache[b]![1] as int),
        );
      for (final key in keys.take(cache.length - 3000)) {
        cache.remove(key);
      }
    }
    await ensureLoaded();
    await _prefs?.setString('mod_speed_cache', json.encode(speedCache));
  }

  // --- Delay test URL option id; null until picked or migrated, which
  // defaults to Cloudflare. The URL itself lives in the patch config's
  // test-url, so every existing reader follows the pick. ---
  static String? get delayTestUrlIdOrNull =>
      _prefs?.getString('mod_delay_test_url');

  static String get delayTestUrlId => delayTestUrlIdOrNull ?? 'cloudflare';

  static Future<void> setDelayTestUrlId(String id) async {
    await ensureLoaded();
    await _prefs?.setString('mod_delay_test_url', id);
  }

  // --- Profile holding the manually added single nodes. ---
  static int? get localNodesProfileId =>
      _prefs?.getInt('mod_local_nodes_profile_id');

  static Future<void> setLocalNodesProfileId(int? id) async {
    await ensureLoaded();
    if (id == null) {
      await _prefs?.remove('mod_local_nodes_profile_id');
    } else {
      await _prefs?.setInt('mod_local_nodes_profile_id', id);
    }
  }

  static bool isLocalNodesProfileId(int? id) =>
      id != null &&
      (id == localNodesProfileId || localNodeSources.containsKey('$id'));

  // --- Source URL of a node subscription profile, by profile id. ---
  static Map<String, String> get localNodeSources {
    final raw = _prefs?.getString('mod_local_node_sources');
    if (raw == null) return {};
    try {
      return Map<String, String>.from(json.decode(raw) as Map);
    } catch (_) {
      return {};
    }
  }

  static Future<void> setLocalNodeSource(int profileId, String? url) async {
    await ensureLoaded();
    final sources = localNodeSources;
    if (url == null) {
      sources.remove('$profileId');
    } else {
      sources['$profileId'] = url;
    }
    await _prefs?.setString('mod_local_node_sources', json.encode(sources));
  }

  // --- Local nodes a profile includes: profile id -> ["sourceId|name"]. ---
  static Map<String, List<String>> get includedLocalNodes {
    final raw = _prefs?.getString('mod_included_local_nodes');
    if (raw == null) return {};
    try {
      final decoded = json.decode(raw) as Map<String, dynamic>;
      return {
        for (final entry in decoded.entries)
          entry.key: [
            for (final value in entry.value as List) value.toString(),
          ],
      };
    } catch (_) {
      return {};
    }
  }

  static Set<String> includedLocalNodesOf(int? profileId) {
    if (profileId == null) return {};
    return {...?includedLocalNodes['$profileId']};
  }

  static Future<void> setIncludedLocalNodes(
    int profileId,
    Set<String> keys,
  ) async {
    await ensureLoaded();
    final map = includedLocalNodes;
    if (keys.isEmpty) {
      map.remove('$profileId');
    } else {
      map['$profileId'] = keys.toList()..sort();
    }
    await _prefs?.setString('mod_included_local_nodes', json.encode(map));
  }

  /// Follows a renamed node in every profile's picks.
  static Future<void> renameIncludedLocalNode(
    int sourceId,
    String oldName,
    String newName,
  ) async {
    await ensureLoaded();
    final map = includedLocalNodes;
    var changed = false;
    for (final keys in map.values) {
      final index = keys.indexOf('$sourceId|$oldName');
      if (index >= 0) {
        keys[index] = '$sourceId|$newName';
        changed = true;
      }
    }
    if (changed) {
      await _prefs?.setString('mod_included_local_nodes', json.encode(map));
    }
  }

  // --- Where the 额外节点 group sits, per profile: null = last (the
  // default), 'first', or 'after:<group name>'. ---
  static String? includedGroupPositionOf(int? profileId) {
    if (profileId == null) return null;
    final raw = _prefs?.getString('mod_included_group_position');
    if (raw == null) return null;
    try {
      final decoded = json.decode(raw) as Map<String, dynamic>;
      final value = decoded['$profileId'];
      return value is String && value.isNotEmpty ? value : null;
    } catch (_) {
      return null;
    }
  }

  static Future<void> setIncludedGroupPosition(
    int profileId,
    String? position,
  ) async {
    await ensureLoaded();
    final raw = _prefs?.getString('mod_included_group_position');
    final map = <String, String>{};
    if (raw != null) {
      try {
        map.addAll(Map<String, String>.from(json.decode(raw) as Map));
      } catch (_) {}
    }
    if (position == null || position.isEmpty) {
      map.remove('$profileId');
    } else {
      map['$profileId'] = position;
    }
    await _prefs?.setString(
      'mod_included_group_position',
      json.encode(map),
    );
  }

  // --- Speed test source id; defaults to Google, which CF nodes reach. ---
  static String get speedTestSourceId =>
      _prefs?.getString('mod_speed_test_source') ?? 'google152';

  static Future<void> setSpeedTestSourceId(String id) async {
    await ensureLoaded();
    await _prefs?.setString('mod_speed_test_source', id);
  }

  /// Per-profile speed test duration, like the auto delay-test interval:
  /// slow-starting nodes in one subscription should not slow the rest.
  static int speedTestSeconds(int? profileId) {
    if (profileId == null) return defaultSpeedTestSeconds;
    final seconds = _intMap('mod_speed_test_seconds')['$profileId'];
    return speedTestDurationOptions.contains(seconds)
        ? seconds!
        : defaultSpeedTestSeconds;
  }

  static Future<void> setSpeedTestSeconds(int profileId, int seconds) async {
    await ensureLoaded();
    final map = _intMap('mod_speed_test_seconds');
    if (seconds == defaultSpeedTestSeconds) {
      map.remove('$profileId');
    } else {
      map['$profileId'] = seconds;
    }
    await _prefs?.setString('mod_speed_test_seconds', json.encode(map));
  }

  /// Whether opening an add form may read the clipboard once to prefill
  /// it; null until the user has been asked.
  static bool? get clipboardAutofillConsent =>
      _prefs?.getBool('mod_clipboard_autofill');

  static Future<void> setClipboardAutofillConsent(bool value) async {
    await ensureLoaded();
    await _prefs?.setBool('mod_clipboard_autofill', value);
  }

  /// Extra-node manage page row order, shared by the local-node and
  /// node-subscription pages; display only.
  static LocalNodeSortMode get localNodeSortMode {
    final stored = _prefs?.getString('mod_local_node_sort');
    return LocalNodeSortMode.values.firstWhere(
      (mode) => mode.name == stored,
      orElse: () => LocalNodeSortMode.none,
    );
  }

  static Future<void> setLocalNodeSortMode(LocalNodeSortMode mode) async {
    await ensureLoaded();
    await _prefs?.setString('mod_local_node_sort', mode.name);
  }

  /// Temporary per-proxy listeners for a running speed test, read by the
  /// recipe builder; empty outside a test.
  static List<Map<String, Object?>> speedTestListeners = const [];

  /// True while a speed test runs; continuous delay testing pauses so it
  /// does not steal bandwidth from the download.
  static bool speedTestRunning = false;

  /// Nodes temporarily injected into the running config so their delay
  /// can be probed from the include picker; empty outside a probe. Names
  /// carry a unique prefix the caller maps results back through.
  static List<Map<String, dynamic>> probeNodes = const [];

  // --- Continuous delay-test interval per profile, in seconds (0 = off). ---
  static Map<String, int> _intMap(String key) {
    final raw = _prefs?.getString(key);
    if (raw == null) return {};
    try {
      final decoded = json.decode(raw) as Map<String, dynamic>;
      return {
        for (final entry in decoded.entries)
          entry.key: (entry.value as num).toInt(),
      };
    } catch (_) {
      return {};
    }
  }

  static Future<void> _saveIntMap(String key, Map<String, int> value) async {
    await ensureLoaded();
    await _prefs?.setString(key, json.encode(value));
  }

  static int autoTestIntervalSeconds(int? profileId) {
    if (profileId == null) return 0;
    return _intMap('mod_auto_test_interval')['$profileId'] ?? 0;
  }

  static Future<void> setAutoTestIntervalSeconds(
    int profileId,
    int seconds,
  ) async {
    final map = _intMap('mod_auto_test_interval');
    if (seconds <= 0) {
      map.remove('$profileId');
    } else {
      map['$profileId'] = seconds;
    }
    await _saveIntMap('mod_auto_test_interval', map);
  }

  // --- Chain dialers: "profileId|proxyName" -> front group/proxy name. ---
  static Map<String, String> get chainDialers {
    final raw = _prefs?.getString('mod_chain_dialers');
    if (raw == null) return {};
    try {
      final decoded = json.decode(raw) as Map<String, dynamic>;
      return {
        for (final entry in decoded.entries)
          entry.key: entry.value.toString(),
      };
    } catch (_) {
      return {};
    }
  }

  static String? chainDialerOf(int? profileId, String proxyName) {
    if (profileId == null) return null;
    return chainDialers['$profileId|$proxyName'];
  }

  // Config-bundled dialers by profile, read from the profile file at
  // apply time for display only; a manual chain dialer wins over these.
  static final Map<int, Map<String, String>> _configDialers = {};

  static String? configDialerOf(int? profileId, String proxyName) {
    if (profileId == null) return null;
    return _configDialers[profileId]?[proxyName];
  }

  static bool hasConfigDialers(int profileId) =>
      _configDialers.containsKey(profileId);

  /// Whether the stored map changed, so callers bump the card version.
  static bool setConfigDialers(int profileId, Map<String, String> dialers) {
    final previous = _configDialers[profileId];
    if (previous != null &&
        previous.length == dialers.length &&
        dialers.entries.every(
          (entry) => previous[entry.key] == entry.value,
        )) {
      return false;
    }
    _configDialers[profileId] = dialers;
    return true;
  }

  static Map<String, String> chainDialersOfProfile(int? profileId) {
    if (profileId == null) return {};
    final prefix = '$profileId|';
    return {
      for (final entry in chainDialers.entries)
        if (entry.key.startsWith(prefix))
          entry.key.substring(prefix.length): entry.value,
    };
  }

  static Future<void> setChainDialer(
    int profileId,
    String proxyName,
    String? target,
  ) async {
    final map = chainDialers;
    if (target == null || target.isEmpty) {
      map.remove('$profileId|$proxyName');
    } else {
      map['$profileId|$proxyName'] = target;
    }
    await ensureLoaded();
    await _prefs?.setString('mod_chain_dialers', json.encode(map));
  }

  /// Follows a renamed node in [profileIds]' chain dialers.
  static Future<void> renameChainDialerNode(
    Set<int> profileIds,
    String oldName,
    String newName,
  ) async {
    await ensureLoaded();
    final map = chainDialers;
    final next = <String, String>{};
    var changed = false;
    for (final entry in map.entries) {
      final split = entry.key.indexOf('|');
      final inScope =
          split > 0 &&
          profileIds.contains(int.tryParse(entry.key.substring(0, split)));
      var key = entry.key;
      var value = entry.value;
      if (inScope && entry.key.substring(split + 1) == oldName) {
        key = '${entry.key.substring(0, split)}|$newName';
        changed = true;
      }
      if (inScope && value == oldName) {
        value = newName;
        changed = true;
      }
      next[key] = value;
    }
    if (changed) {
      await _prefs?.setString('mod_chain_dialers', json.encode(next));
    }
  }

  // --- Temporary edits of profile-file proxies: "profileId|proxyName"
  // -> full definition. A mod_ key, so WebDAV backup carries them;
  // the wrapper script swaps them in by name on every apply, so a
  // subscription refresh pulling the same name keeps the edit. ---
  static Map<String, Map<String, dynamic>> get _proxyOverrides {
    final raw = _prefs?.getString('mod_proxy_overrides');
    if (raw == null) return {};
    try {
      final decoded = json.decode(raw) as Map<String, dynamic>;
      return {
        for (final entry in decoded.entries)
          if (entry.value is Map)
            entry.key: Map<String, dynamic>.from(entry.value as Map),
      };
    } catch (_) {
      return {};
    }
  }

  static Map<String, dynamic>? proxyOverrideOf(
    int? profileId,
    String proxyName,
  ) {
    if (profileId == null) return null;
    return _proxyOverrides['$profileId|$proxyName'];
  }

  static Map<String, Map<String, dynamic>> proxyOverridesOfProfile(
    int? profileId,
  ) {
    if (profileId == null) return {};
    final prefix = '$profileId|';
    return {
      for (final entry in _proxyOverrides.entries)
        if (entry.key.startsWith(prefix))
          entry.key.substring(prefix.length): entry.value,
    };
  }

  /// Null [definition] restores the pulled proxy as-is.
  static Future<void> setProxyOverride(
    int profileId,
    String proxyName,
    Map<String, dynamic>? definition,
  ) async {
    final map = _proxyOverrides;
    if (definition == null) {
      map.remove('$profileId|$proxyName');
    } else {
      map['$profileId|$proxyName'] = {...definition, 'name': proxyName};
    }
    await ensureLoaded();
    await _prefs?.setString('mod_proxy_overrides', json.encode(map));
  }

  // --- Temporary edits of provider proxies, same idea keyed
  // "profileId|providerName|proxyName" -> {original, edited}. The
  // wrapper turns them into override-expr lines; the original is kept
  // so fields the edit dropped can be deleted again. ---
  static Map<
    String,
    ({Map<String, dynamic> original, Map<String, dynamic> edited})
  >
  get _providerProxyOverrides {
    final raw = _prefs?.getString('mod_provider_proxy_overrides');
    if (raw == null) return {};
    try {
      final decoded = json.decode(raw) as Map<String, dynamic>;
      return {
        for (final entry in decoded.entries)
          if (entry.value is Map &&
              (entry.value as Map)['original'] is Map &&
              (entry.value as Map)['edited'] is Map)
            entry.key: (
              original: Map<String, dynamic>.from(
                (entry.value as Map)['original'] as Map,
              ),
              edited: Map<String, dynamic>.from(
                (entry.value as Map)['edited'] as Map,
              ),
            ),
      };
    } catch (_) {
      return {};
    }
  }

  static ({Map<String, dynamic> original, Map<String, dynamic> edited})?
  providerProxyOverrideOf(
    int? profileId,
    String? providerName,
    String proxyName,
  ) {
    if (profileId == null || providerName == null) return null;
    return _providerProxyOverrides['$profileId|$providerName|$proxyName'];
  }

  /// Provider name -> its edited proxies, for the wrapper script.
  static Map<
    String,
    List<
      ({
        String name,
        Map<String, dynamic> original,
        Map<String, dynamic> edited,
      })
    >
  >
  providerProxyOverridesOfProfile(int? profileId) {
    if (profileId == null) return {};
    final prefix = '$profileId|';
    final result =
        <
          String,
          List<
            ({
              String name,
              Map<String, dynamic> original,
              Map<String, dynamic> edited,
            })
          >
        >{};
    for (final entry in _providerProxyOverrides.entries) {
      if (!entry.key.startsWith(prefix)) continue;
      final rest = entry.key.substring(prefix.length);
      final split = rest.indexOf('|');
      if (split < 0) continue;
      result.putIfAbsent(rest.substring(0, split), () => []).add((
        name: rest.substring(split + 1),
        original: entry.value.original,
        edited: entry.value.edited,
      ));
    }
    return result;
  }

  /// Null [override] restores the pulled proxy as-is.
  static Future<void> setProviderProxyOverride(
    int profileId,
    String providerName,
    String proxyName,
    ({Map<String, dynamic> original, Map<String, dynamic> edited})? override,
  ) async {
    final map = _providerProxyOverrides;
    final key = '$profileId|$providerName|$proxyName';
    if (override == null) {
      map.remove(key);
    } else {
      map[key] = (
        original: {...override.original, 'name': proxyName},
        edited: {...override.edited, 'name': proxyName},
      );
    }
    await ensureLoaded();
    await _prefs?.setString(
      'mod_provider_proxy_overrides',
      json.encode({
        for (final entry in map.entries)
          entry.key: {
            'original': entry.value.original,
            'edited': entry.value.edited,
          },
      }),
    );
  }

  // The temporary-edit notice, permanently dismissed once the user
  // picks that in the dialog; a mod_ key so backup carries it.
  static bool get tempEditNoticeDismissed =>
      _prefs?.getBool('mod_temp_edit_notice_dismissed') ?? false;

  static Future<void> setTempEditNoticeDismissed() async {
    await ensureLoaded();
    await _prefs?.setBool('mod_temp_edit_notice_dismissed', true);
  }

  // Proxy names the profile file itself declares, by profile, read at
  // apply time like the config dialers. Only these plus provider
  // proxies can be temporarily edited; extra nodes edit in place.
  static final Map<int, Set<String>> _configProxyNames = {};

  static bool isConfigProxy(int? profileId, String proxyName) =>
      profileId != null &&
      (_configProxyNames[profileId]?.contains(proxyName) ?? false);

  /// Whether the stored set changed, so callers bump the card version.
  static bool setConfigProxyNames(int profileId, Set<String> names) {
    final previous = _configProxyNames[profileId];
    if (previous != null &&
        previous.length == names.length &&
        previous.containsAll(names)) {
      return false;
    }
    _configProxyNames[profileId] = names;
    return true;
  }

  // --- WebDAV auto backup: interval in days (0 = off) + last run millis. ---
  static int get webDavAutoBackupDays =>
      _prefs?.getInt('mod_webdav_auto_days') ?? 0;

  static Future<void> setWebDavAutoBackupDays(int days) async {
    await ensureLoaded();
    await _prefs?.setInt('mod_webdav_auto_days', days);
  }

  static int get webDavLastBackupAt =>
      _prefs?.getInt('mod_webdav_last_backup_at') ?? 0;

  static Future<void> setWebDavLastBackupAt(int millis) async {
    await ensureLoaded();
    await _prefs?.setInt('mod_webdav_last_backup_at', millis);
  }

  // --- RuleKit local API: switch + bearer token, this device only. ---
  static bool get ruleKitEnabled =>
      _prefs?.getBool('mod_rulekit_enabled') ?? false;

  static Future<void> setRuleKitEnabled(bool value) async {
    await ensureLoaded();
    await _prefs?.setBool('mod_rulekit_enabled', value);
  }

  static String get ruleKitToken => _prefs?.getString('mod_rulekit_token') ?? '';

  static Future<void> setRuleKitToken(String value) async {
    await ensureLoaded();
    await _prefs?.setString('mod_rulekit_token', value);
  }

  // --- MCP service: switch + token + bind scope, this device only. ---
  static bool get mcpEnabled => _prefs?.getBool('mod_mcp_enabled') ?? false;

  static Future<void> setMcpEnabled(bool value) async {
    await ensureLoaded();
    await _prefs?.setBool('mod_mcp_enabled', value);
  }

  static String get mcpToken => _prefs?.getString('mod_mcp_token') ?? '';

  static Future<void> setMcpToken(String value) async {
    await ensureLoaded();
    await _prefs?.setString('mod_mcp_token', value);
  }

  static bool get mcpLan => _prefs?.getBool('mod_mcp_lan') ?? false;

  static Future<void> setMcpLan(bool value) async {
    await ensureLoaded();
    await _prefs?.setBool('mod_mcp_lan', value);
  }

  static bool get mcpHttps => _prefs?.getBool('mod_mcp_https') ?? false;

  static Future<void> setMcpHttps(bool value) async {
    await ensureLoaded();
    await _prefs?.setBool('mod_mcp_https', value);
  }

  /// Raw mod entries, for explicitly embedding in a backup archive.
  static Map<String, Object?> exportEntries() {
    final prefs = _prefs;
    if (prefs == null) return {};
    return {
      for (final key in prefs.getKeys())
        // Auto-backup state belongs to this device; it never rides
        // along in a backup, and importEntries ignores it in old ones.
        if (key.startsWith('mod_') &&
            key != 'mod_webdav_auto_days' &&
            key != 'mod_webdav_last_backup_at' &&
            key != 'mod_rulekit_enabled' &&
            key != 'mod_rulekit_token' &&
            key != 'mod_mcp_enabled' &&
            key != 'mod_mcp_token' &&
            key != 'mod_mcp_lan' &&
            key != 'mod_mcp_https')
          key: prefs.get(key),
    };
  }

  static Future<void> importEntries(Map<String, dynamic> entries) async {
    await ensureLoaded();
    final prefs = _prefs;
    if (prefs == null) return;
    for (final entry in entries.entries) {
      if (!entry.key.startsWith('mod_')) continue;
      // Auto-backup state belongs to this device; a restore keeps it.
      if (entry.key == 'mod_webdav_auto_days' ||
          entry.key == 'mod_webdav_last_backup_at' ||
          entry.key == 'mod_rulekit_enabled' ||
          entry.key == 'mod_rulekit_token' ||
          entry.key == 'mod_mcp_enabled' ||
          entry.key == 'mod_mcp_token' ||
          entry.key == 'mod_mcp_lan' ||
          entry.key == 'mod_mcp_https') {
        continue;
      }
      final value = entry.value;
      if (value is int) {
        await prefs.setInt(entry.key, value);
      } else if (value is String) {
        await prefs.setString(entry.key, value);
      } else if (value is bool) {
        await prefs.setBool(entry.key, value);
      } else if (value is double) {
        await prefs.setDouble(entry.key, value);
      }
    }
    _delayCache = null;
    _speedCache = null;
    _smartSelect = null;
    _sortMode = null;
  }
}
