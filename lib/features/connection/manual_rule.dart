import 'dart:async';
import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

const _deleteMarker = '__mod_delete_manual_rule__';

({RuleAction action, String content, bool noResolve})? _ruleFor(
  TrackerInfo trackerInfo,
) {
  final host = trackerInfo.metadata.host.trim();
  if (host.isNotEmpty && InternetAddress.tryParse(host) == null) {
    return (action: RuleAction.DOMAIN_SUFFIX, content: host, noResolve: false);
  }
  final ip = trackerInfo.metadata.destinationIP.trim();
  final address = InternetAddress.tryParse(ip);
  if (address == null) return null;
  return address.type == InternetAddressType.IPv6
      ? (action: RuleAction.IP_CIDR6, content: '$ip/128', noResolve: true)
      : (action: RuleAction.IP_CIDR, content: '$ip/32', noResolve: true);
}

Future<void> showManualRuleSheet(
  BuildContext context,
  ProviderContainer ref,
  TrackerInfo trackerInfo,
) async {
  final profileId = ref.read(currentProfileIdProvider);
  final spec = _ruleFor(trackerInfo);
  if (profileId == null || spec == null) return;
  Rule? findExisting(List<Rule>? rules) => rules
      ?.where(
        (rule) =>
            rule.content == spec.content &&
            (rule.ruleAction == spec.action ||
                rule.ruleAction == RuleAction.DOMAIN),
      )
      .firstOrNull;
  final profileExisting =
      findExisting(ref.read(profileRulesProvider(profileId)).value);
  final globalExisting = findExisting(ref.read(globalRulesProvider).value);
  final scope = await showNestedSheet<String>(
    context,
    builder: (context) => SelectionSheet<String>(
      title: '分流规则：${spec.content}',
      sections: const [
        SelectionSection(
          label: '生效范围',
          items: ['profile', 'global'],
        ),
      ],
      labelBuilder: (item) => item == 'global' ? '全局（所有订阅）' : '当前订阅',
      selectedOf: (_) => 'profile',
      onSelected: (item) => Navigator.of(context).pop(item),
    ),
  );
  if (scope == null) return;
  final isGlobal = scope == 'global';
  final existing = isGlobal ? globalExisting : profileExisting;
  final groups = ref.read(groupsProvider);
  final targets = <String>[
    'DIRECT',
    'REJECT',
    for (final group in groups)
      if (group.name != 'DIRECT' && group.name != 'REJECT') group.name,
  ];
  final picked = await showNestedSheet<String>(
    context,
    builder: (context) => SelectionSheet<String>(
      title: '分流规则：${spec.content}',
      sections: [
        SelectionSection(
          label: isGlobal ? '目标策略组（全局）' : '目标策略组（当前订阅）',
          items: targets,
        ),
        if (existing != null)
          const SelectionSection(items: [_deleteMarker]),
      ],
      labelBuilder: (item) => item == _deleteMarker ? '删除已有规则' : item,
      selectedOf: (_) =>
          existing?.ruleTarget ?? trackerInfo.chains.lastOrNull,
      onSelected: (item) => Navigator.of(context).pop(item),
    ),
  );
  if (picked == null) return;
  final RuleListMixin rules = isGlobal
      ? ref.read(globalRulesProvider.notifier)
      : ref.read(profileRulesProvider(profileId).notifier);
  if (picked == _deleteMarker) {
    if (existing != null) rules.delAll([existing.id]);
  } else {
    rules.put(
      Rule(
        id: existing?.id ?? snowflake.id,
        ruleAction: spec.action,
        content: spec.content,
        ruleTarget: picked,
        noResolve: spec.noResolve,
        order: existing?.order,
      ),
    );
  }
  ref.read(setupActionProvider.notifier).applyProfileDebounce(silence: true);
  if (trackerInfo.isActive) {
    unawaited(
      ref
          .read(coreHandlerProvider)
          .api
          .closeConnections(ids: [trackerInfo.id]),
    );
  }
}
