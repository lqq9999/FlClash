import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

bool _speedTesting = false;

bool _coreReady(WidgetRef ref) {
  if (ref.read(coreStatusProvider) == CoreStatus.connected) return true;
  dialogs.showBanner('先开 VPN 再测速', level: BannerLevel.warning);
  return false;
}

List<Proxy> _leafProxies(Group group, List<Group> groups) {
  final seen = <String>{};
  final result = <Proxy>[];
  void visit(Group current, Set<String> path) {
    if (!path.add(current.name)) return;
    for (final proxy in current.all) {
      final sub = groups.getGroup(proxy.name);
      if (sub != null) {
        visit(sub, path);
      } else if (isRealProxy(proxy, {for (final g in groups) g.name}) &&
          seen.add(proxy.name)) {
        result.add(proxy);
      }
    }
    path.remove(current.name);
  }

  visit(group, {});
  return result;
}

Future<void> speedTestCurrentGroup(BuildContext context, WidgetRef ref) async {
  if (_speedTesting || !_coreReady(ref)) return;
  final groups = ref.read(groupsProvider);
  final groupName = ref.read(
    proxiesTabControllerStateProvider.select((state) => state.currentGroupName),
  );
  final group = groupName == null ? null : groups.getGroup(groupName);
  if (group == null) return;
  final profileId = ref.read(currentProfileIdProvider);
  final leaves = _leafProxies(group, groups);
  final reachable = [
    for (final proxy in leaves)
      if ((ModStore.delayCache['$profileId|${proxy.name}']?[0] ?? -1) > 0)
        proxy,
  ];
  if (reachable.isEmpty) {
    dialogs.showBanner(
      '还没有延迟结果，先点闪电测一遍延迟，通了的节点再测速度',
      level: BannerLevel.warning,
    );
    return;
  }
  final skipped = leaves.length - reachable.length;
  final confirmed = await dialogs.showMessage(
    title: '速度测速',
    message: TextSpan(
      text:
          '逐个测「${group.name}」里 ${reachable.length} 个延迟通的节点'
          '${skipped > 0 ? '（跳过 $skipped 个没通/没测的）' : ''}。\n'
          '每个节点最多下载约 $speedTestMaxMegabytes MB、最多 10 秒，'
          '预计最大流量约 ${reachable.length * speedTestMaxMegabytes} MB。\n'
          '测速中可以随时停止。',
    ),
    confirmText: '开始测速',
  );
  if (confirmed != true || !context.mounted) return;
  await _runSpeedTests(ref, reachable, skipped: skipped);
}

Future<void> speedTestSingle(
  BuildContext context,
  WidgetRef ref,
  Proxy proxy,
) async {
  if (_speedTesting || !_coreReady(ref)) return;
  await _runSpeedTests(ref, [proxy], skipped: 0);
}

Future<void> _runSpeedTests(
  WidgetRef ref,
  List<Proxy> proxies, {
  required int skipped,
}) async {
  _speedTesting = true;
  ModStore.speedTestRunning = true;
  var cancelled = false;
  var finished = false;
  var dialogPopped = false;
  final progress = ValueNotifier<String>('准备中…');
  BuildContext? dialogContext;
  void closeDialog() {
    if (dialogPopped) return;
    final dialog = dialogContext;
    if (dialog == null || !dialog.mounted) return;
    dialogPopped = true;
    Navigator.of(dialog).pop();
  }

  final dialogShown = Completer<void>();
  final dialogFuture = dialogs.showCommonDialog<void>(
    dismissible: false,
    child: Builder(
      builder: (context) {
        dialogContext = context;
        if (!dialogShown.isCompleted) dialogShown.complete();
        if (finished) {
          WidgetsBinding.instance.addPostFrameCallback((_) => closeDialog());
        }
        return AlertDialog(
          title: '速度测速',
          actions: [
            TextButton(
              onPressed: () => cancelled = true,
              child: const Text('停止'),
            ),
          ],
          child: ValueListenableBuilder<String>(
            valueListenable: progress,
            builder: (context, text, _) => Text(text),
          ),
        );
      },
    ),
  );
  unawaited(
    dialogFuture.whenComplete(
      () => Future<void>.delayed(const Duration(seconds: 1), progress.dispose),
    ),
  );
  final profileId = ref.read(currentProfileIdProvider);
  var done = 0;
  var failed = 0;
  var index = 0;
  // Provider nodes go in their own round: if the core rejects listeners
  // referencing them, only that round fails, config nodes keep results.
  final rounds = [
    [for (final proxy in proxies) if (proxy.providerName == null) proxy],
    [for (final proxy in proxies) if (proxy.providerName != null) proxy],
  ];
  try {
    await dialogShown.future.timeout(
      const Duration(seconds: 3),
      onTimeout: () {},
    );
    for (final round in rounds) {
      if (round.isEmpty || cancelled) continue;
      try {
        final ports = <String, int>{};
        final usedPorts = <int>{};
        for (final proxy in round) {
          final port = await freeLoopbackPort(exclude: usedPorts);
          usedPorts.add(port);
          ports[proxy.name] = port;
        }
        ModStore.speedTestListeners = [
          for (final (i, proxy) in round.indexed)
            {
              'name': 'mod-speedtest-$i',
              'type': 'mixed',
              'listen': '127.0.0.1',
              'port': ports[proxy.name],
              'proxy': proxy.name,
            },
        ];
        final applied = await ref
            .read(setupActionProvider.notifier)
            .applyProfile(silence: true, force: true);
        if (!applied) {
          for (final proxy in round) {
            failed++;
            index++;
            await ModStore.recordSpeed(profileId, proxy.name, 0);
          }
          ref.read(speedVersionProvider.notifier).bump();
          dialogs.showBanner(
            round.first.providerName != null
                ? '订阅源节点测速端口注入失败，这批记失败，其它节点不受影响'
                : '测速端口注入失败，配置已恢复',
            level: BannerLevel.error,
          );
          continue;
        }
        for (final proxy in round) {
          if (cancelled) break;
          index++;
          progress.value = '第 $index/${proxies.length} 个：${proxy.name}';
          final mbps = await downloadSpeedMbps(
            ports[proxy.name]!,
            isCancelled: () => cancelled,
            onSample: (speed) {
              progress.value =
                  '第 $index/${proxies.length} 个：${proxy.name}\n'
                  '当前 ${speed.toStringAsFixed(1)} MB/s';
            },
          );
          if (cancelled) break;
          if (mbps == null) {
            failed++;
            await ModStore.recordSpeed(profileId, proxy.name, 0);
          } else {
            done++;
            await ModStore.recordSpeed(
              profileId,
              proxy.name,
              double.parse(mbps.toStringAsFixed(1)),
            );
          }
          ref.read(speedVersionProvider.notifier).bump();
        }
      } finally {
        ModStore.speedTestListeners = const [];
        try {
          await ref
              .read(setupActionProvider.notifier)
              .applyProfile(silence: true, force: true);
        } catch (_) {}
      }
    }
  } catch (error) {
    dialogs.showBanner('速度测速出错：$error', level: BannerLevel.error);
  } finally {
    finished = true;
    _speedTesting = false;
    ModStore.speedTestRunning = false;
    closeDialog();
  }
  dialogs.showBanner(
    cancelled
        ? '速度测速已停止：完成 $done 个，失败 $failed 个'
        : '速度测速完成：$done 个有结果，失败 $failed 个'
              '${skipped > 0 ? '，跳过 $skipped 个' : ''}',
  );
}
