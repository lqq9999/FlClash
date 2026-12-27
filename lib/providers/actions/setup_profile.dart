import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/core.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/custom_profile_issues.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

/// A recipe and what the Core read it to make; [digest] is null when the
/// preview was refused, which the apply then reports.
typedef BuiltProfile = ({Recipe recipe, String? digest, ConfigCounts counts});

/// A config filter regex, with Go-style inline flags such as `(?i)`
/// folded into constructor options; null when absent or invalid.
RegExp? _configRegex(Object? pattern) {
  if (pattern is! String || pattern.isEmpty) return null;
  var caseSensitive = true;
  var multiLine = false;
  var dotAll = false;
  final source = pattern.replaceAllMapped(
    RegExp(r'\(\?([ims]+)([:)])'),
    (match) {
      for (final flag in match.group(1)!.split('')) {
        if (flag == 'i') caseSensitive = false;
        if (flag == 'm') multiLine = true;
        if (flag == 's') dotAll = true;
      }
      return match.group(2) == ':' ? '(?:' : '';
    },
  );
  try {
    return RegExp(
      source,
      caseSensitive: caseSensitive,
      multiLine: multiLine,
      dotAll: dotAll,
      unicode: source.contains(r'\p{'),
    );
  } on FormatException {
    return null;
  }
}

class SetupProfileBuilder {
  SetupProfileBuilder(this._readRef, this._core);

  final Ref Function() _readRef;
  final CoreController Function() _core;
  Future<void> _sourceWrite = Future.value();

  Ref get _ref => _readRef();

  Future<BuiltProfile> build({
    required SetupState setupState,
    required ConfigInputs inputs,
  }) async {
    final recipe = await recipeOf(setupState: setupState, inputs: inputs);
    final ProfilePreview preview;
    try {
      preview = await _core().previewProfile(recipe);
    } on CoreMethodException catch (error) {
      if (error.kind != 'rejected') rethrow;
      return (recipe: recipe, digest: null, counts: noConfigCounts);
    }
    return (
      recipe: recipe,
      digest: preview.digest,
      counts: (
        groups: preview.proxyGroups.length,
        proxies: preview.proxies.length,
        rules: preview.rules,
      ),
    );
  }

  Future<Recipe> recipeOf({
    required SetupState setupState,
    required ConfigInputs inputs,
  }) async {
    await ModStore.ensureLoaded();
    final profileId = setupState.profileId;
    final type = setupState.profileType;
    final included =
        profileId == null ||
            profileId == ModStore.localNodesProfileId ||
            ModStore.localNodeSources.containsKey('$profileId')
        ? const <Map<String, dynamic>>[]
        : await _ref
              .read(profilesActionProvider.notifier)
              .includedLocalNodes(profileId);
    final source = profileId != null && type != ProfileType.custom
        ? await sourceRecipeOf(
            profileId: profileId,
            type: type,
            trustInbounds: setupState.trustInbounds,
            scriptId:
                setupState.script?.id ??
                _ref.read(profileProvider(profileId))?.scriptId,
          )
        : Recipe(source: await _writeSource(setupState, included));
    final effectiveSource = profileId != null && type != ProfileType.custom
        ? await _withModWrapper(source, profileId, included)
        : source;
    if (profileId != null) {
      unawaited(_refreshConfigDialers(profileId, source.source));
    }
    return effectiveSource.withPatch(
      recipePatchOf(
        PatchInputs(
          patchConfig: inputs.patchConfig,
          overrides: setupState.overrides,
          bypassPrivateRoute: inputs.bypassPrivateRoute,
          appendSystemDns: inputs.appendSystemDns,
          addedRules: setupState.addedRules,
          defaultUA: globalState.packageInfo.ua,
          authentication: inputs.authentication.credentials,
          exitTargets: setupState.exitTargets,
          mitmModules: setupState.mitmModules,
          tailscale: await inputs.tailscale.withDefaultHostname(
            () => _ref.read(tailnetDefaultHostnameProvider.future),
          ),
          speedTestListeners: ModStore.speedTestListeners,
        ),
      ),
      hostEffects: !_ref.read(isDeveloperBuildProvider),
    );
  }

  /// The Core's node info carries no dialer, so the profile file's own
  /// `dialer-proxy` entries are read back for the card chain line.
  Future<void> _refreshConfigDialers(int profileId, String path) async {
    final declared = await configProxiesTask(path);
    final dialersChanged = ModStore.setConfigDialers(
      profileId,
      declared.dialers,
    );
    final namesChanged = ModStore.setConfigProxyNames(
      profileId,
      declared.names,
    );
    if (dialersChanged || namesChanged) {
      _ref.read(chainDialersVersionProvider.notifier).bump();
    }
  }

  Future<void> refreshConfigDialers(int profileId, ProfileType type) async {
    final path = type == ProfileType.custom
        ? await appPath.getProfileSourcePath('$profileId')
        : await appPath.getProfilePath('$profileId');
    await _refreshConfigDialers(profileId, path);
  }

  /// Mod rewrites ride a generated wrapper script: the user's own script
  /// runs first, then the local nodes this profile picked are injected
  /// under a select group of their own (and appended to any group whose
  /// filter regex matches the node's original name), chain dialers are
  /// set by proxy name and url-test/fallback groups get the picked
  /// delay test URL as url.
  Future<Recipe> _withModWrapper(
    Recipe source,
    int profileId,
    List<Map<String, dynamic>> included,
  ) async {
    final dialers = ModStore.chainDialersOfProfile(profileId);
    final overrides = ModStore.proxyOverridesOfProfile(profileId);
    final providerOverrides = {
      for (final entry
          in ModStore.providerProxyOverridesOfProfile(profileId).entries)
        entry.key: [
          for (final item in entry.value)
            ...providerOverrideExprs(
              name: item.name,
              original: item.original,
              edited: item.edited,
            ),
        ],
    };
    final healthUrl = delayTestUrlOptionById(ModStore.delayTestUrlId).url;
    final userScript = source.script == null
        ? ''
        : await readTextFileTask(source.script!) ?? '';
    final buffer = StringBuffer()
      ..writeln('function __modWrapperMain(config) {')
      ..writeln(
        '  if (__modUserMain) { var __r = __modUserMain(config); '
        'if (__r) config = __r; }',
      )
      ..writeln('  var __overrides = ${json.encode(overrides)};')
      ..writeln(
        '  if (config && Array.isArray(config.proxies)) {'
        ' for (var i = 0; i < config.proxies.length; i++) {'
        ' var p = config.proxies[i];'
        ' if (p && __overrides[p.name]) {'
        ' var __o = {};'
        ' for (var k in __overrides[p.name]) __o[k] = __overrides[p.name][k];'
        ' __o.name = p.name;'
        ' config.proxies[i] = __o; }'
        ' } }',
      )
      ..writeln(
        '  var __providerOverrides = ${json.encode(providerOverrides)};',
      )
      ..writeln(
        '  if (config && config["proxy-providers"]) {'
        ' for (var __pn in __providerOverrides) {'
        ' var __pp = config["proxy-providers"][__pn];'
        ' if (!__pp || typeof __pp !== "object") continue;'
        ' if (!__pp.override || typeof __pp.override !== "object")'
        ' __pp.override = {};'
        ' if (!Array.isArray(__pp.override["override-expr"]))'
        ' __pp.override["override-expr"] = [];'
        ' __pp.override["override-expr"] ='
        ' __pp.override["override-expr"].concat('
        '__providerOverrides[__pn]);'
        ' } }',
      )
      ..writeln('  var __included = ${json.encode(included)};')
      ..writeln(
        '  var __position = '
        '${json.encode(ModStore.includedGroupPositionOf(profileId))};',
      )
      ..writeln(
        '  if (__included.length && config) {'
        ' if (!Array.isArray(config.proxies)) config.proxies = [];'
        ' if (!Array.isArray(config["proxy-groups"]))'
        ' config["proxy-groups"] = [];'
        ' var __taken = Object.assign(Object.create(null),'
        ' {DIRECT: 1, REJECT: 1, "REJECT-DROP": 1, COMPATIBLE: 1,'
        ' PASS: 1, "PASS-RULE": 1, GLOBAL: 1});'
        ' config.proxies.forEach(function (p) {'
        ' if (p && p.name) __taken[p.name] = 1; });'
        ' config["proxy-groups"].forEach(function (g) {'
        ' if (!g) return;'
        ' if (g.name) __taken[g.name] = 1;'
        ' if (Array.isArray(g.proxies)) g.proxies.forEach('
        ' function (m) { __taken[m] = 1; }); });'
        ' var __free = function (base) {'
        ' if (!__taken[base]) { __taken[base] = 1; return base; }'
        ' var name = base + "（额外）";'
        ' for (var n = 2; __taken[name]; n++)'
        ' name = base + "（额外" + n + "）";'
        ' __taken[name] = 1; return name; };'
        ' var __names = [];'
        ' var __pairs = [];'
        ' __included.forEach(function (node) {'
        ' var p = {};'
        ' for (var k in node) p[k] = node[k];'
        ' delete p["dialer-proxy"];'
        ' var __orig = String(p.name);'
        ' p.name = __free(__orig);'
        ' __names.push(p.name);'
        ' __pairs.push({orig: __orig, name: p.name,'
        ' type: String(p.type || "")});'
        ' config.proxies.push(p); });'
        ' var __regex = function (pattern) {'
        ' if (typeof pattern !== "string" || !pattern) return null;'
        ' var flags = "";'
        ' var src = pattern.replace(/\\(\\?([ims]+)([:)])/g,'
        ' function (m, f, end) {'
        ' for (var i = 0; i < f.length; i++)'
        ' if (flags.indexOf(f[i]) < 0) flags += f[i];'
        ' return end === ":" ? "(?:" : ""; });'
        ' if (src.indexOf("\\\\p{") >= 0 && flags.indexOf("u") < 0)'
        ' flags += "u";'
        ' try { return new RegExp(src, flags); }'
        ' catch (e) { return null; } };'
        ' config["proxy-groups"].forEach(function (g) {'
        ' if (!g) return;'
        ' if (Array.isArray(g.proxies)) { var __seen = Object.create(null);'
        ' g.proxies = g.proxies.filter(function (m) {'
        ' if (__seen[m]) return false; __seen[m] = 1; return true; }); }'
        ' if (!g.filter) return;'
        ' var filter = __regex(g.filter);'
        ' if (!filter) return;'
        ' var exclude = __regex(g["exclude-filter"]);'
        ' var excludeType = __regex(g["exclude-type"]);'
        ' if (!Array.isArray(g.proxies)) g.proxies = [];'
        ' var __auto = g["include-all"] || g["include-all-proxies"];'
        ' __pairs.forEach(function (pair) {'
        ' try {'
        ' if (!filter.test(pair.orig)) return;'
        ' if (exclude && exclude.test(pair.orig)) return;'
        ' if (excludeType && excludeType.test(pair.type)) return;'
        ' if (__auto && filter.test(pair.name) &&'
        ' !(exclude && exclude.test(pair.name))) return;'
        ' } catch (e) { return; }'
        ' if (g.proxies.indexOf(pair.name) < 0 &&'
        ' g.proxies.indexOf(pair.orig) < 0)'
        ' g.proxies.push(pair.name);'
        ' });'
        ' });'
        ' var __group = __free("额外节点");'
        ' var __extra = {name: __group, type: "select",'
        ' proxies: __names};'
        ' var __at = -1;'
        ' if (__position === "first") __at = 0;'
        ' else if (typeof __position === "string" &&'
        ' __position.indexOf("after:") === 0) {'
        ' var __anchor = __position.slice(6);'
        ' for (var i = 0; i < config["proxy-groups"].length; i++)'
        ' if (config["proxy-groups"][i] &&'
        ' config["proxy-groups"][i].name === __anchor) {'
        ' __at = i + 1; break; } }'
        ' if (__at >= 0) config["proxy-groups"].splice(__at, 0, __extra);'
        ' else config["proxy-groups"].push(__extra);'
        ' }',
      )
      ..writeln('  var __probe = ${json.encode(ModStore.probeNodes)};')
      ..writeln(
        '  if (__probe.length && config) {'
        ' if (!Array.isArray(config.proxies)) config.proxies = [];'
        ' __probe.forEach(function (node) {'
        ' var p = {};'
        ' for (var k in node) p[k] = node[k];'
        ' delete p["dialer-proxy"];'
        ' config.proxies.push(p); });'
        ' }',
      )
      ..writeln(
        '  if (config && __included.concat(__probe).some(function (node) {'
        ' return node && node.type === "wireguard" &&'
        ' ((typeof node.ipv6 === "string" && node.ipv6.indexOf(":") >= 0) ||'
        ' (typeof node.ip === "string" && node.ip.indexOf(":") >= 0)); }))'
        ' config.ipv6 = true;',
      )
      ..writeln('  var __dialers = ${json.encode(dialers)};')
      ..writeln(
        '  if (config && Array.isArray(config.proxies)) {'
        ' for (var i = 0; i < config.proxies.length; i++) {'
        ' var p = config.proxies[i];'
        ' if (p && __dialers[p.name]) p["dialer-proxy"] = __dialers[p.name];'
        ' } }',
      )
      ..writeln('  var __healthUrl = ${json.encode(healthUrl)};')
      ..writeln(
        '  if (config && Array.isArray(config["proxy-groups"])) {'
        ' for (var j = 0; j < config["proxy-groups"].length; j++) {'
        ' var g = config["proxy-groups"][j];'
        ' if (g && (g.type === "url-test" || g.type === "fallback"))'
        ' g.url = __healthUrl;'
        ' } }',
      )
      ..writeln(
        '  if (config && Array.isArray(config.proxies)) {'
        ' config.proxies.forEach(function (p) {'
        ' if (!p || p.type !== "wireguard") return;'
        ' var __addr = function (v) {'
        ' if (typeof v === "string")'
        ' return v.split(/[,\\s]+/).filter(function (e) { return e; });'
        ' if (Array.isArray(v)) { var out = [];'
        ' v.forEach(function (e) { out = out.concat(__addr(e)); });'
        ' return out; } return []; };'
        ' var __alias = [];'
        ' ["address", "addresses", "local-address",'
        ' "interface-address", "ipv4"].forEach(function (k) {'
        ' __alias = __alias.concat(__addr(p[k])); delete p[k]; });'
        ' var ip = typeof p.ip === "string" ? p.ip.trim() :'
        ' (__addr(p.ip)[0] || "");'
        ' var ipv6 = typeof p.ipv6 === "string" ? p.ipv6.trim() :'
        ' (__addr(p.ipv6)[0] || "");'
        ' if (!ip) ip = __alias.filter(function (e) {'
        ' return e.indexOf(":") < 0; })[0] || "";'
        ' if (!ipv6) ipv6 = __alias.filter(function (e) {'
        ' return e.indexOf(":") >= 0; })[0] || "";'
        ' var ipIsV6 = ip.indexOf(":") >= 0;'
        ' var ipv6IsV4 = ipv6.indexOf(".") >= 0 &&'
        ' ipv6.indexOf(":") < 0;'
        ' if (ipIsV6 && ipv6IsV4) { p.ip = ipv6; p.ipv6 = ip; }'
        ' else if (ipIsV6) { if (!ipv6) p.ipv6 = ip; delete p.ip; }'
        ' else if (ipv6IsV4) { if (!ip) p.ip = ipv6; delete p.ipv6; }'
        ' else { if (ip) p.ip = ip; if (ipv6) p.ipv6 = ipv6; }'
        ' }); }',
      )
      ..writeln('  return config;')
      ..writeln('}')
      ..writeln(
        'var __modUserMain = (function () {\n$userScript\n'
        'return (typeof main === "function" && main !== __modWrapperMain)'
        ' ? main : null;\n})();',
      )
      ..writeln('var main = __modWrapperMain;');
    final path = await appPath.getScriptPath('mod-dialer-$profileId');
    final file = File(path);
    await file.parent.create(recursive: true);
    final text = buffer.toString();
    if (!await file.exists() || await file.readAsString() != text) {
      await file.writeAsStringAtomically(text);
    }
    return Recipe(
      source: source.source,
      inbounds: source.inbounds,
      system: source.system,
      script: path,
      providers: source.providers,
      hostEffects: source.hostEffects,
      patch: source.patch,
    );
  }

  /// A custom profile's proxies, groups and rules, or nothing without a
  /// profile, as the trusted source of its recipe.
  Future<String> _writeSource(
    SetupState setupState,
    List<Map<String, dynamic>> included,
  ) async {
    final path = await appPath.getProfileSourcePath(
      setupState.profileId?.toString() ?? emptySourceName,
    );
    final injected = await _resolveInjectedProviders(setupState);
    final proxies = appProxiesPayload(
      setupState.appProxies,
      dialers: setupState.proxyDialers,
      groups: setupState.proxyGroups,
    );
    final groups = <Map<String, dynamic>>[
      for (final group in setupState.proxyGroups)
        {
          ...group.definition,
          if (group.type == GroupType.URLTest ||
              group.type == GroupType.Fallback)
            'url': delayTestUrlOptionById(ModStore.delayTestUrlId).url,
        },
    ];
    if (included.isNotEmpty) {
      final taken = <String>{
        'DIRECT',
        'REJECT',
        'REJECT-DROP',
        'COMPATIBLE',
        'PASS',
        'PASS-RULE',
        'GLOBAL',
        for (final proxy in proxies) proxy['name'].toString(),
        for (final group in groups) group['name'].toString(),
        for (final group in groups)
          if (group['proxies'] is List)
            for (final member in group['proxies'] as List) '$member',
      };
      String free(String base) {
        if (taken.add(base)) return base;
        var name = '$base（额外）';
        for (var n = 2; !taken.add(name); n++) {
          name = '$base（额外$n）';
        }
        return name;
      }

      final dialers = ModStore.chainDialersOfProfile(setupState.profileId);
      final names = <String>[];
      final pairs = <({String orig, String name, String type})>[];
      for (final node in included) {
        final orig = node['name'].toString();
        final name = free(orig);
        names.add(name);
        pairs.add((orig: orig, name: name, type: '${node['type'] ?? ''}'));
        final proxy = {...node, 'name': name}..remove('dialer-proxy');
        if (dialers[name] != null) proxy['dialer-proxy'] = dialers[name];
        proxies.add(proxy);
      }
      for (final group in groups) {
        final members = group['proxies'];
        final list = <dynamic>{
          if (members is List) ...members,
        }.toList();
        if (members is List) group['proxies'] = list;
        final filter = _configRegex(group['filter']);
        if (filter == null) continue;
        group['proxies'] = list;
        final exclude = _configRegex(group['exclude-filter']);
        final excludeType = _configRegex(group['exclude-type']);
        final auto =
            group['include-all'] == true ||
            group['include-all-proxies'] == true;
        for (final pair in pairs) {
          if (!filter.hasMatch(pair.orig)) continue;
          if (exclude?.hasMatch(pair.orig) ?? false) continue;
          if (excludeType?.hasMatch(pair.type) ?? false) continue;
          if (auto &&
              filter.hasMatch(pair.name) &&
              !(exclude?.hasMatch(pair.name) ?? false)) {
            continue;
          }
          if (!list.contains(pair.name) && !list.contains(pair.orig)) {
            list.add(pair.name);
          }
        }
      }
      final groupName = free('额外节点');
      final extra = {'name': groupName, 'type': 'select', 'proxies': names};
      final position = ModStore.includedGroupPositionOf(
        setupState.profileId,
      );
      var at = -1;
      if (position == 'first') {
        at = 0;
      } else if (position != null && position.startsWith('after:')) {
        final anchor = position.substring(6);
        final index = groups.indexWhere(
          (group) => group['name'].toString() == anchor,
        );
        if (index >= 0) at = index + 1;
      }
      if (at >= 0) {
        groups.insert(at, extra);
      } else {
        groups.add(extra);
      }
    }
    for (final node in ModStore.probeNodes) {
      proxies.add({...node}..remove('dialer-proxy'));
    }
    final wireGuardIpv6 = [...included, ...ModStore.probeNodes].any(
      (node) =>
          node['type'] == 'wireguard' &&
          ('${node['ipv6'] ?? ''}'.contains(':') ||
              '${node['ip'] ?? ''}'.contains(':')),
    );
    final text = await encodeYamlTask({
      if (wireGuardIpv6) 'ipv6': true,
      'proxies': [
        for (final proxy in proxies) normalizeWireGuardProxy(proxy),
      ],
      if (groups.isNotEmpty) 'proxy-groups': groups,
      'rules': [for (final rule in setupState.rules) rule.rawValue],
      if (injected.proxies.isNotEmpty) 'proxy-providers': injected.proxies,
      if (injected.rules.isNotEmpty) 'rule-providers': injected.rules,
    });
    final write = _sourceWrite.then((_) async {
      final file = File(path);
      if (await file.exists() && await file.readAsString() == text) {
        return;
      }
      await file.writeAsStringAtomically(text);
    });
    _sourceWrite = write.then((_) {}, onError: (_) {});
    await write;
    return path;
  }

  /// Only what the custom profile actually references is injected, so an
  /// app-level provider costs nothing in the profiles that never name it.
  Future<({Map<String, dynamic> proxies, Map<String, dynamic> rules})>
  _resolveInjectedProviders(SetupState setupState) async {
    final usedProxyProviders = <String>{
      for (final proxyGroup in setupState.proxyGroups) ...?proxyGroup.use,
    };
    final usedRuleProviders = <String>{
      for (final rule in setupState.rules) ...rule.ruleSets,
      if (setupState.profileType == ProfileType.custom)
        ...setupState.overrides.ruleSets,
    };
    if (usedProxyProviders.isEmpty && usedRuleProviders.isEmpty) {
      return (
        proxies: const <String, dynamic>{},
        rules: const <String, dynamic>{},
      );
    }
    final options = setupState.overrides.proxyProviders;
    final proxies = <String, dynamic>{};
    for (final entry in setupState.profileProviders.entries) {
      if (!usedProxyProviders.contains(entry.key)) {
        continue;
      }
      proxies[entry.key] = {
        'type': 'file',
        'path': await appPath.getProfilePath(entry.value.toString()),
        ...?options[entry.key]?.definition,
      };
    }
    final clashProvidersAction = _ref.read(
      clashProvidersActionProvider.notifier,
    );
    final ruleProviders = <String, dynamic>{};
    for (final provider in setupState.clashProviders) {
      if (!usedRuleProviders.contains(provider.label)) {
        continue;
      }
      final prepared = await clashProvidersAction.prepare(provider);
      ruleProviders[prepared.label] = prepared.definition(await prepared.path);
    }
    return (proxies: proxies, rules: ruleProviders);
  }
}
