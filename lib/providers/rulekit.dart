import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/rulekit_api.dart';
import 'package:fl_clash/core/api/dto.dart' show ProfilePreview;
import 'package:fl_clash/database/database.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// RuleKit extension backend: rules live in the same added-rules tables
/// the UI edits (global = no profile, current = the current profile), so
/// a write only has to re-apply the profile to take effect.
class RuleKitService {
  RuleKitService._();

  static RuleKitServer? _server;

  static bool get isRunning => _server?.isRunning ?? false;

  /// Starts or stops the listener to match the stored switch, minting a
  /// token on first enable. Returns an error message, or null on success.
  static Future<String?> sync(ProviderContainer container) async {
    await ModStore.ensureLoaded();
    if (!ModStore.ruleKitEnabled) {
      await _server?.stop();
      _server = null;
      return null;
    }
    if (ModStore.ruleKitToken.isEmpty) {
      await ModStore.setRuleKitToken(generateRandomSecret(32));
    }
    _server ??= RuleKitServer(_RuleKitBackend(container));
    try {
      await _server!.start();
      return null;
    } catch (e) {
      return 'RuleKit 接口启动失败（端口 $ruleKitPort 可能被占用）：$e';
    }
  }
}

RuleKitBackend ruleKitBackend(ProviderContainer container) =>
    _RuleKitBackend(container);

const _groupTypes = {
  'selector',
  'urltest',
  'fallback',
  'loadbalance',
  'relay',
  'smart',
};
const _builtinTypes = {'direct', 'reject', 'dns', 'pass', 'rematch'};

class _RuleKitBackend implements RuleKitBackend {
  _RuleKitBackend(this._container);

  final ProviderContainer _container;

  @override
  String get token => ModStore.ruleKitToken;

  @override
  String get version => globalState.packageInfo.version;

  Profile? get _profile => _container.read(currentProfileProvider);

  @override
  RuleKitProfile? get currentProfile {
    final profile = _profile;
    return profile == null
        ? null
        : (id: '${profile.id}', name: profile.realLabel);
  }

  @override
  Future<({List<RuleKitPolicy> groups, List<RuleKitPolicy> nodes})>
  policies() async {
    final groups = <RuleKitPolicy>[];
    final nodes = <String, RuleKitPolicy>{};
    final coreGroups = _container.read(groupsProvider);
    if (coreGroups.isNotEmpty) {
      final groupNames = {for (final group in coreGroups) group.name};
      for (final group in coreGroups) {
        if (group.hidden == true || group.name == 'GLOBAL') continue;
        groups.add((
          name: group.name,
          sub: group.now?.isNotEmpty == true
              ? group.now!
              : group.type.value,
        ));
      }
      for (final group in coreGroups) {
        for (final proxy in group.all) {
          final type = proxy.type.toLowerCase();
          if (groupNames.contains(proxy.name) ||
              _groupTypes.contains(type) ||
              _builtinTypes.contains(type) ||
              proxy.name == 'DIRECT' ||
              proxy.name == 'REJECT') {
            continue;
          }
          nodes.putIfAbsent(
            proxy.name,
            () => (name: proxy.name, sub: proxy.type.toUpperCase()),
          );
        }
      }
      return (groups: groups, nodes: nodes.values.toList());
    }
    // Core not running: fall back to the profile preview so the
    // extension still lists policies.
    final profile = _profile;
    if (profile == null) return (groups: groups, nodes: const <RuleKitPolicy>[]);
    if (profile.type == ProfileType.custom) {
      final customGroups = await database.proxyGroupsDao
          .query(profile.id)
          .get();
      final proxies = await database.customProxiesDao.query().get();
      final groupNames = {for (final group in customGroups) group.name};
      for (final group in customGroups) {
        if (group.hidden == true) continue;
        groups.add((name: group.name, sub: group.type.value));
      }
      for (final proxy in proxies) {
        if (groupNames.contains(proxy.name)) continue;
        nodes.putIfAbsent(
          proxy.name,
          () => (name: proxy.name, sub: proxy.type.toUpperCase()),
        );
      }
      return (groups: groups, nodes: nodes.values.toList());
    }
    final hold = _container.listen(
      sourcePreviewProvider(profile.id),
      (_, _) {},
    );
    final ProfilePreview? preview;
    try {
      preview = await _container.read(
        sourcePreviewProvider(profile.id).future,
      );
    } finally {
      hold.close();
    }
    if (preview == null) return (groups: groups, nodes: const <RuleKitPolicy>[]);
    final groupNames = {for (final group in preview.proxyGroups) group.name};
    for (final group in preview.proxyGroups) {
      if (group.name == 'GLOBAL') continue;
      groups.add((name: group.name, sub: group.type.toUpperCase()));
    }
    for (final proxy in preview.proxies) {
      final type = proxy.type.toLowerCase();
      if (groupNames.contains(proxy.name) ||
          _groupTypes.contains(type) ||
          _builtinTypes.contains(type)) {
        continue;
      }
      nodes.putIfAbsent(
        proxy.name,
        () => (name: proxy.name, sub: proxy.type.toUpperCase()),
      );
    }
    return (groups: groups, nodes: nodes.values.toList());
  }

  bool _isRecognized(Rule rule) =>
      ruleKitRuleTypes.contains(rule.ruleAction.value) &&
      (rule.content?.isNotEmpty ?? false) &&
      (rule.ruleTarget?.isNotEmpty ?? false) &&
      !rule.customExit;

  RuleKitRule _toApiRule(Rule rule) => RuleKitRule(
    type: rule.ruleAction.value,
    value: rule.content!,
    policy: rule.ruleTarget!,
    extra: [
      if (rule.noResolve) 'no-resolve',
      if (rule.src) 'src',
    ],
  );

  int? _profileIdFor(String scope) {
    if (scope == 'global') return null;
    final profile = _profile;
    if (profile == null) {
      throw const RuleKitError(409, '当前没有选中订阅');
    }
    return profile.id;
  }

  Future<List<Rule>> _ownedRules(String scope) {
    final profileId = _profileIdFor(scope);
    return profileId == null
        ? database.rulesDao.queryGlobalRules().get()
        : database.rulesDao.queryProfileRules(profileId).get();
  }

  @override
  Future<List<RuleKitRule>> readRules(String scope) async {
    final rules = await _ownedRules(scope);
    return [for (final rule in rules) if (_isRecognized(rule)) _toApiRule(rule)];
  }

  @override
  Future<void> writeRules(String scope, List<RuleKitRule> rules) async {
    final profileId = _profileIdFor(scope);
    final policies = await this.policies();
    final groupNames = {for (final group in policies.groups) group.name};
    final nodeNames = {for (final node in policies.nodes) node.name};
    for (final rule in rules) {
      final policy = rule.policy;
      if (policy == 'DIRECT' || policy == 'REJECT') continue;
      if (scope == 'global') {
        if (nodeNames.contains(policy)) {
          throw RuleKitError(400, '全局规则不能用单节点：$policy');
        }
        if (!groupNames.contains(policy)) {
          throw RuleKitError(400, '策略组不存在：$policy');
        }
      } else if (!groupNames.contains(policy) &&
          !nodeNames.contains(policy)) {
        throw RuleKitError(400, '当前订阅没有这个策略或节点：$policy');
      }
    }

    final existing = await _ownedRules(scope);
    final slots = [
      for (final rule in existing)
        if (_isRecognized(rule)) rule,
    ];
    Rule toStored(RuleKitRule rule, {Rule? slot}) => Rule(
      id: slot?.id ?? snowflake.id,
      profileId: profileId,
      ruleAction: RuleAction.values.firstWhere(
        (action) => action.value == rule.type,
      ),
      content: rule.value,
      ruleTarget: rule.policy,
      noResolve: rule.extra.contains('no-resolve'),
      src: rule.extra.contains('src'),
      order: slot?.order,
    );
    final stored = [
      for (final (index, rule) in rules.indexed)
        toStored(rule, slot: index < slots.length ? slots[index] : null),
    ];
    final merged = mergeRuleKitRules<Rule>(
      existing: existing,
      isRecognized: _isRecognized,
      replacement: stored,
    );
    // Fresh entries need order keys between their new neighbours.
    final ordered = <Rule>[];
    for (final (index, rule) in merged.indexed) {
      if (rule.order != null) {
        ordered.add(rule);
        continue;
      }
      final before = ordered.lastOrNull?.order;
      String? after;
      for (var i = index + 1; i < merged.length; i++) {
        if (merged[i].order != null) {
          after = merged[i].order;
          break;
        }
      }
      ordered.add(
        rule.copyWith(order: indexing.generateKeyBetween(before, after)),
      );
    }
    final keptIds = {for (final rule in ordered) rule.id};
    final removedIds = [
      for (final rule in existing)
        if (!keptIds.contains(rule.id)) rule.id,
    ];
    await database.transaction(() async {
      for (final rule in ordered) {
        await database.rulesDao.putRule(rule, profileId: profileId);
      }
      if (removedIds.isNotEmpty) {
        await database.rulesDao.delRules(removedIds);
      }
    });
    final applied = await _container
        .read(setupActionProvider.notifier)
        .applyProfile(silence: true, force: true);
    if (!applied) {
      throw const RuleKitError(500, '规则已保存，但重新应用配置失败');
    }
  }
}
