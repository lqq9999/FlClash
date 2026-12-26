import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'speed_test.dart';

var _geoRunning = false;

String _geoText(String nodeName, ExitGeo geo) {
  final place = [
    geo.country,
    geo.region,
    geo.city,
  ].nonNulls.where((part) => part.isNotEmpty).join(' · ');
  final flag = flagEmoji(geo.countryCode);
  final note = geo.countryNote == null ? '' : '（${geo.countryNote}）';
  return [
    '节点：$nodeName',
    '出口 IP：${geo.ip}',
    if (place.isNotEmpty)
      '落地区域：${flag.isEmpty ? '' : '$flag '}$place$note',
    if (geo.isp != null) '运营商：${geo.isp}',
    if (geo.cleanliness != null)
      '干净程度：${geo.cleanliness!.label}（${geo.cleanliness!.detail}）',
    if (geo.timezone != null) '时区：${geo.timezone}',
  ].join('\n');
}

Widget _geoBody(
  BuildContext context,
  String text,
  CleanlinessGrade? grade,
) {
  final valueStyle = TextStyle(
    color: context.colorScheme.onSurface,
    fontWeight: FontWeight.w700,
  );
  final gradeStyle = TextStyle(
    color: context.colorScheme.delayColor(switch (grade) {
      CleanlinessGrade.clean => 100,
      CleanlinessGrade.fair => 600,
      CleanlinessGrade.dirty => -1,
      null => null,
    }),
    fontWeight: FontWeight.w700,
  );
  final spans = <TextSpan>[];
  final lines = text.split('\n');
  for (var i = 0; i < lines.length; i++) {
    if (i > 0) spans.add(const TextSpan(text: '\n'));
    final line = lines[i];
    final colon = line.indexOf('：');
    if (colon < 0) {
      spans.add(TextSpan(text: line));
    } else {
      spans.add(TextSpan(text: line.substring(0, colon + 1)));
      final value = line.substring(colon + 1);
      final bracket = value.indexOf('（');
      if (grade != null && line.startsWith('干净程度：') && bracket > 0) {
        spans.add(
          TextSpan(text: value.substring(0, bracket), style: gradeStyle),
        );
        spans.add(
          TextSpan(text: value.substring(bracket), style: valueStyle),
        );
      } else {
        spans.add(TextSpan(text: value, style: valueStyle));
      }
    }
  }
  return Text.rich(TextSpan(children: spans));
}

/// Real exit region of [proxy], probed through a temporary listener
/// pinned to it, the same injection the speed test uses.
Future<void> showExitGeo(
  BuildContext context,
  WidgetRef ref,
  Proxy proxy, {
  void Function(ExitGeo geo)? onGeo,
}) async {
  if (speedTestRunning) {
    dialogs.showBanner('速度测速进行中，测完再查落地区域', level: BannerLevel.warning);
    return;
  }
  if (_geoRunning) {
    dialogs.showBanner('正在查落地区域，稍等一下', level: BannerLevel.warning);
    return;
  }
  if (ModStore.speedTestRunning) {
    dialogs.showBanner('正在自动识别国旗，稍等一下再查', level: BannerLevel.warning);
    return;
  }
  if (ref.read(coreStatusProvider) != CoreStatus.connected) {
    dialogs.showBanner('先开 VPN 再查落地区域', level: BannerLevel.warning);
    return;
  }
  _geoRunning = true;
  ModStore.speedTestRunning = true;
  final profileId = ref.read(currentProfileIdProvider);
  final body = ValueNotifier<(String, CleanlinessGrade?)>(
    ('正在查「${proxy.name}」的落地区域…', null),
  );
  final finished = ValueNotifier<bool>(false);
  var cancelled = false;
  var popped = false;
  var workDone = false;
  var dialogDone = false;
  void maybeDispose() {
    if (!workDone || !dialogDone) return;
    body.dispose();
    finished.dispose();
  }

  BuildContext? dialogContext;
  void closeDialog() {
    if (popped) return;
    final dialog = dialogContext;
    if (dialog == null || !dialog.mounted) return;
    popped = true;
    Navigator.of(dialog).pop();
  }

  unawaited(
    dialogs
        .showCommonDialog<void>(
          dismissible: false,
          child: Builder(
            builder: (context) {
              dialogContext = context;
              return AlertDialog(
                title: '落地区域',
                actions: [
                  ValueListenableBuilder<bool>(
                    valueListenable: finished,
                    builder: (context, done, _) => TextButton(
                      onPressed: () {
                        if (!done) cancelled = true;
                        closeDialog();
                      },
                      child: Text(done ? '关闭' : '取消'),
                    ),
                  ),
                ],
                child: ValueListenableBuilder<(String, CleanlinessGrade?)>(
                  valueListenable: body,
                  builder: (context, value, _) =>
                      _geoBody(context, value.$1, value.$2),
                ),
              );
            },
          ),
        )
        .whenComplete(() {
          dialogDone = true;
          maybeDispose();
        }),
  );
  var injected = false;
  try {
    final port = await freeLoopbackPort();
    ModStore.speedTestListeners = [
      {
        'name': 'mod-geo-0',
        'type': 'mixed',
        'listen': '127.0.0.1',
        'port': port,
        'proxy': proxy.name,
      },
    ];
    injected = true;
    final applied = await ref
        .read(setupActionProvider.notifier)
        .applyProfile(silence: true, force: true);
    if (cancelled) return;
    if (!applied) {
      body.value = ('查询失败：查询端口注入失败，配置已恢复', null);
      return;
    }
    if (ref.read(currentProfileIdProvider) != profileId) {
      body.value = ('查询失败：订阅已切换', null);
      return;
    }
    if (ref.read(coreStatusProvider) != CoreStatus.connected) {
      body.value = ('查询失败：VPN 已关闭', null);
      return;
    }
    final result = await fetchExitGeo(
      port,
      isCancelled: () =>
          cancelled || ref.read(currentProfileIdProvider) != profileId,
    );
    if (cancelled) return;
    if (result.geo != null && profileId != null) {
      await ModStore.recordExitGeo(profileId, proxy.name, result.geo!);
      ref.read(proxyFlagsVersionProvider.notifier).bump();
      onGeo?.call(result.geo!);
    }
    body.value = result.geo != null
        ? (_geoText(proxy.name, result.geo!), result.geo!.cleanliness?.grade)
        : ('查询失败：${result.failure ?? '订阅已切换'}', null);
  } catch (error) {
    if (!cancelled) body.value = ('查询失败：$error', null);
  } finally {
    ModStore.speedTestListeners = const [];
    if (injected) {
      try {
        await ref
            .read(setupActionProvider.notifier)
            .applyProfile(silence: true, force: true);
      } catch (_) {}
    }
    finished.value = true;
    _geoRunning = false;
    ModStore.speedTestRunning = false;
    workDone = true;
    maybeDispose();
  }
}
