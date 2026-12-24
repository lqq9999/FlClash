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
    final source = profileId != null && type != ProfileType.custom
        ? await sourceRecipeOf(
            profileId: profileId,
            type: type,
            trustInbounds: setupState.trustInbounds,
            scriptId:
                setupState.script?.id ??
                _ref.read(profileProvider(profileId))?.scriptId,
          )
        : Recipe(source: await _writeSource(setupState));
    final effectiveSource = profileId != null && type != ProfileType.custom
        ? await _withModWrapper(source, profileId)
        : source;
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

  /// Mod rewrites ride a generated wrapper script: the user's own script
  /// runs first, then chain dialers are set by proxy name and
  /// url-test/fallback groups get the picked delay test URL as url.
  Future<Recipe> _withModWrapper(Recipe source, int profileId) async {
    final dialers = ModStore.chainDialersOfProfile(profileId);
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
  Future<String> _writeSource(SetupState setupState) async {
    final path = await appPath.getProfileSourcePath(
      setupState.profileId?.toString() ?? emptySourceName,
    );
    final injected = await _resolveInjectedProviders(setupState);
    final text = await encodeYamlTask({
      'proxies': appProxiesPayload(
        setupState.appProxies,
        dialers: setupState.proxyDialers,
        groups: setupState.proxyGroups,
      ),
      if (setupState.proxyGroups.isNotEmpty)
        'proxy-groups': [
          for (final group in setupState.proxyGroups)
            {
              ...group.definition,
              if (group.type == GroupType.URLTest ||
                  group.type == GroupType.Fallback)
                'url': delayTestUrlOptionById(ModStore.delayTestUrlId).url,
            },
        ],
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
