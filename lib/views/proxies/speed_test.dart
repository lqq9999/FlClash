import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// One running speed test. The dialog is only a view on it: swiping it
/// away leaves the test running, and the proxies menu can reopen it.
class _SpeedSession {
  _SpeedSession(this.source);

  final SpeedTestSource source;
  final progress = ValueNotifier<String>('准备中…');
  final stopping = ValueNotifier<bool>(false);
  final dialogShown = Completer<void>();
  var cancelled = false;
  var finished = false;
  var dialogOpen = false;
  var reopenRequested = false;
  Future<void>? dialogFuture;
  void Function()? closeDialog;

  void requestStop() {
    if (finished) {
      closeDialog?.call();
      return;
    }
    cancelled = true;
    stopping.value = true;
    progress.value = '正在停止…';
  }
}

String _bothFailedReason(
  SpeedTestSource first,
  String firstReason,
  SpeedTestSource second,
  String secondReason,
) {
  String short(SpeedTestSource source) => source.name.split(' ').first;
  if (firstReason == secondReason) {
    return '$firstReason（${short(first)}/${short(second)} 都失败）';
  }
  return '${short(first)}：$firstReason；${short(second)}：$secondReason';
}

_SpeedSession? _activeSession;

bool get speedTestRunning => _activeSession != null;

Future<void> _showProgressDialog(_SpeedSession session) async {
  if (session.finished) return;
  if (session.dialogOpen) {
    session.reopenRequested = true;
    await session.dialogFuture;
    if (!session.finished) await _showProgressDialog(session);
    return;
  }
  session.dialogOpen = true;
  session.reopenRequested = false;
  final future = _openProgressDialog(session);
  session.dialogFuture = future;
  await future;
}

Future<void> _openProgressDialog(_SpeedSession session) async {
  var popped = false;
  Route<void>? dialogRoute;
  NavigatorState? dialogNavigator;
  void close() {
    if (popped) return;
    final route = dialogRoute;
    final navigator = dialogNavigator;
    if (route == null || navigator == null || !navigator.mounted) return;
    // Remove this route itself, never pop the page under it.
    if (!route.isActive) return;
    popped = true;
    if (route.isCurrent) {
      navigator.pop();
    } else {
      navigator.removeRoute(route);
    }
  }

  session.closeDialog = close;
  try {
    await dialogs.showCommonDialog<void>(
      dismissible: false,
      child: Builder(
        builder: (context) {
          dialogRoute = ModalRoute.of(context);
          dialogNavigator = Navigator.of(context);
          if (!session.dialogShown.isCompleted) {
            session.dialogShown.complete();
          }
          if (session.finished) {
            WidgetsBinding.instance.addPostFrameCallback((_) => close());
          }
          return AlertDialog(
            title: '速度测速',
            trailing: ValueListenableBuilder<bool>(
              valueListenable: session.stopping,
              builder: (context, isStopping, _) {
                final colorScheme = context.colorScheme;
                return FilledButton(
                  onPressed: isStopping ? null : session.requestStop,
                  style: ButtonStyle.from(
                    backgroundColor: colorScheme.errorFill,
                    foregroundColor: colorScheme.onErrorFill,
                    disabledBackgroundColor: colorScheme.onSurface.opacity12,
                    disabledForegroundColor: colorScheme.onSurface.opacity38,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    minimumSize: const Size(64, 36),
                    tapTargetSize: TapTargetSize.shrinkWrap,
                    shape: AppShape.full,
                  ),
                  child: Text(isStopping ? '正在停止…' : '停止'),
                );
              },
            ),
            child: ValueListenableBuilder<String>(
              valueListenable: session.progress,
              builder: (context, text, _) => Text(text),
            ),
          );
        },
      ),
    );
  } finally {
    session.dialogOpen = false;
    if (session.closeDialog == close) session.closeDialog = null;
  }
  if (!session.finished && !session.reopenRequested) {
    dialogs.showBanner(
      '速度测速在后台继续，点代理页菜单「测真实速度」里的「速度测速中…」可查看或停止',
    );
  }
}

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

Future<void> speedTestCurrentGroup(
  BuildContext context,
  WidgetRef ref, {
  bool onlyMissing = false,
}) async {
  final active = _activeSession;
  if (active != null) {
    await _showProgressDialog(active);
    return;
  }
  if (ModStore.speedTestRunning) {
    dialogs.showBanner('正在查落地区域，查完再测速', level: BannerLevel.warning);
    return;
  }
  if (!_coreReady(ref)) return;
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
  final targets = onlyMissing
      ? [
          for (final proxy in reachable)
            if ((ModStore.speedOf(profileId, proxy.name) ?? 0) <= 0) proxy,
        ]
      : reachable;
  if (targets.isEmpty) {
    dialogs.showBanner('「${group.name}」里通的节点都有速度结果了，无需再测');
    return;
  }
  final skipped = leaves.length - targets.length;
  final source = speedTestSourceById(ModStore.speedTestSourceId);
  final seconds = ModStore.speedTestSeconds(profileId);
  final confirmed = await dialogs.showMessage(
    title: '速度测速',
    message: TextSpan(
      text:
          '逐个测「${group.name}」里 ${targets.length} 个'
          '${onlyMissing ? '没速度结果、' : ''}延迟通的节点'
          '${skipped > 0 ? '（跳过 $skipped 个）' : ''}。\n'
          '测速地址：${source.name}，每个节点最多测 $seconds 秒'
          '（文件下完提前结束），失败会自动换备用地址重试一次。'
          '流量取决于节点速度，快节点 $seconds 秒可能下载很多；'
          '按文件大小算上限约 ${targets.length * source.megabytes} MB，'
          '失败重试可能翻倍。\n'
          '测速中可以随时停止。',
    ),
    confirmText: '开始测速',
  );
  if (confirmed != true || !context.mounted) return;
  await _runSpeedTests(
    ProviderScope.containerOf(context),
    targets,
    skipped: skipped,
    source: source,
    seconds: seconds,
  );
}

Future<void> speedTestSingle(
  BuildContext context,
  WidgetRef ref,
  Proxy proxy,
) async {
  final active = _activeSession;
  if (active != null) {
    await _showProgressDialog(active);
    return;
  }
  if (ModStore.speedTestRunning) {
    dialogs.showBanner('正在查落地区域，查完再测速', level: BannerLevel.warning);
    return;
  }
  if (!_coreReady(ref)) return;
  await _runSpeedTests(
    ProviderScope.containerOf(context),
    [proxy],
    skipped: 0,
    source: speedTestSourceById(ModStore.speedTestSourceId),
    seconds: ModStore.speedTestSeconds(ref.read(currentProfileIdProvider)),
  );
}

Future<void> _runSpeedTests(
  ProviderContainer container,
  List<Proxy> proxies, {
  required int skipped,
  required SpeedTestSource source,
  required int seconds,
}) async {
  final active = _activeSession;
  if (active != null) {
    await _showProgressDialog(active);
    return;
  }
  final session = _SpeedSession(source);
  _activeSession = session;
  ModStore.speedTestRunning = true;
  container.read(speedTestRunningVersionProvider.notifier).bump();
  final progress = session.progress;
  unawaited(_showProgressDialog(session));
  final profileId = container.read(currentProfileIdProvider);
  String? abortReason;
  String? environmentAbort() {
    if (container.read(currentProfileIdProvider) != profileId) return '订阅已切换';
    if (container.read(coreStatusProvider) != CoreStatus.connected) {
      return 'VPN 已关闭';
    }
    return null;
  }

  var done = 0;
  var failed = 0;
  var index = 0;
  final failureReasons = <String, int>{};
  String? lastFailure;
  void noteFailure(String name, String reason) {
    failed++;
    failureReasons[reason] = (failureReasons[reason] ?? 0) + 1;
    lastFailure = '「$name」测速失败：$reason';
  }

  // Provider nodes go in their own round: if the core rejects listeners
  // referencing them, only that round fails, config nodes keep results.
  final rounds = [
    [for (final proxy in proxies) if (proxy.providerName == null) proxy],
    [for (final proxy in proxies) if (proxy.providerName != null) proxy],
  ];
  try {
    await session.dialogShown.future.timeout(
      const Duration(seconds: 3),
      onTimeout: () {},
    );
    for (final round in rounds) {
      if (round.isEmpty || session.cancelled) continue;
      abortReason ??= environmentAbort();
      if (abortReason != null) break;
      var injected = false;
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
        if (session.cancelled) continue;
        progress.value = '正在准备测速端口…';
        injected = true;
        final applied = await container
            .read(setupActionProvider.notifier)
            .applyProfile(silence: true, force: true)
            .timeout(const Duration(seconds: 20), onTimeout: () => false);
        if (session.cancelled) continue;
        abortReason ??= environmentAbort();
        if (abortReason != null) continue;
        if (!applied) {
          for (final proxy in round) {
            noteFailure(proxy.name, '测速端口注入失败');
            index++;
            await ModStore.recordSpeed(profileId, proxy.name, 0);
          }
          container.read(speedVersionProvider.notifier).bump();
          dialogs.showBanner(
            round.first.providerName != null
                ? '订阅源节点测速端口注入失败，这批记失败，其它节点不受影响'
                : '测速端口注入失败，配置已恢复',
            level: BannerLevel.error,
          );
          continue;
        }
        for (final proxy in round) {
          if (session.cancelled) break;
          abortReason ??= environmentAbort();
          if (abortReason != null) break;
          index++;
          var label = '第 $index/${proxies.length} 个：${proxy.name}';
          progress.value = label;
          ModStore.liveSpeed = (profileId, proxy.name, 0);
          container.read(speedVersionProvider.notifier).bump();
          Future<SpeedTestResult> attempt(SpeedTestSource source) {
            return downloadSpeedMbps(
              ports[proxy.name]!,
              url: source.url,
              timeout: Duration(seconds: seconds),
              isCancelled: () =>
                  session.cancelled ||
                  container.read(currentProfileIdProvider) != profileId,
              onSample: (speed) {
                if (session.cancelled) return;
                progress.value =
                    '$label\n当前 ${speed.toStringAsFixed(1)} MB/s';
                ModStore.liveSpeed = (profileId, proxy.name, speed);
                container.read(speedVersionProvider.notifier).bump();
              },
            );
          }

          var result = await attempt(session.source);
          abortReason ??= environmentAbort();
          if (result.mbps == null &&
              result.failure != null &&
              !session.cancelled &&
              abortReason == null) {
            final fallback = speedTestFallbackSource(session.source);
            label = '$label（换源重试 ${fallback.name}）';
            progress.value = '$label…';
            ModStore.liveSpeed = (profileId, proxy.name, 0);
            container.read(speedVersionProvider.notifier).bump();
            final retried = await attempt(fallback);
            abortReason ??= environmentAbort();
            if (retried.mbps != null) {
              result = retried;
            } else if (retried.failure != null) {
              result = SpeedTestResult.failed(
                _bothFailedReason(
                  session.source,
                  result.failure!,
                  fallback,
                  retried.failure!,
                ),
              );
            } else {
              result = retried;
            }
          }
          ModStore.liveSpeed = null;
          if (abortReason != null || session.cancelled) {
            container.read(speedVersionProvider.notifier).bump();
            break;
          }
          if (result.mbps == null) {
            noteFailure(proxy.name, result.failure ?? '未知原因');
            await ModStore.recordSpeed(profileId, proxy.name, 0);
          } else {
            done++;
            await ModStore.recordSpeed(
              profileId,
              proxy.name,
              double.parse(result.mbps!.toStringAsFixed(1)),
            );
          }
          container.read(speedVersionProvider.notifier).bump();
          container.read(proxiesActionProvider.notifier).updateGroupsDebounce();
        }
      } finally {
        ModStore.speedTestListeners = const [];
        if (injected) {
          if (session.cancelled) progress.value = '正在停止，恢复配置…';
          try {
            await container
                .read(setupActionProvider.notifier)
                .applyProfile(silence: true, force: true)
                .timeout(const Duration(seconds: 20), onTimeout: () => false);
          } catch (_) {}
        }
      }
    }
  } catch (error) {
    dialogs.showBanner('速度测速出错：$error', level: BannerLevel.error);
  } finally {
    session.finished = true;
    _activeSession = null;
    ModStore.liveSpeed = null;
    ModStore.speedTestRunning = false;
    session.closeDialog?.call();
    try {
      container.read(speedTestRunningVersionProvider.notifier).bump();
    } catch (_) {}
    unawaited(() async {
      try {
        await session.dialogFuture?.timeout(const Duration(seconds: 5));
      } catch (_) {}
      await Future<void>.delayed(const Duration(milliseconds: 500));
      session.progress.dispose();
      session.stopping.dispose();
    }());
  }
  unawaited(
    container.read(proxiesActionProvider.notifier).applySmartSelection(),
  );
  final reasonSummary = failureReasons.isEmpty
      ? ''
      : '，失败原因：${(failureReasons.entries.toList()
              ..sort((a, b) => b.value.compareTo(a.value)))
            .map((e) => e.value > 1 ? '${e.key}×${e.value}' : e.key)
            .join('、')}';
  dialogs.showBanner(
    proxies.length == 1 && failed == 1 && lastFailure != null
        ? lastFailure!
        : abortReason != null
        ? '$abortReason，速度测速已停止：完成 $done 个，失败 $failed 个'
              '$reasonSummary'
        : session.cancelled
        ? '速度测速已停止：完成 $done 个，失败 $failed 个$reasonSummary'
        : '速度测速完成：$done 个有结果，失败 $failed 个$reasonSummary'
              '${skipped > 0 ? '，跳过 $skipped 个' : ''}',
    level: failed > 0 && done == 0 ? BannerLevel.error : BannerLevel.info,
  );
}
