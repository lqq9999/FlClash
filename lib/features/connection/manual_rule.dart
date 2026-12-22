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
  final existing = ref
      .read(profileRulesProvider(profileId))
      .value
      ?.where(
        (rule) =>
            rule.content == spec.content &&
            (rule.ruleAction == spec.action ||
                rule.ruleAction == RuleAction.DOMAIN),
      )
      .firstOrNull;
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
        SelectionSection(label: '目标策略组', items: targets),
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
  final rules = ref.read(profileRulesProvider(profileId).notifier);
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
