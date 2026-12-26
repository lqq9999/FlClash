import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/mod.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'exit_geo.dart';

/// Exit-IP flag fallback for names detection cannot place. Only the
/// current group queues, one batch injects every listener in a
/// single config apply, and answers land in the auto flag map.
/// Shares the speed-test lock, so it never runs beside a speed test,
/// an exit-geo lookup, or the include-picker probe; while busy or
/// the VPN is off it simply waits and retries.
class FlagLookup {
  FlagLookup._();

  static final _queues = <int, FlagLookupQueue>{};
  static final _waiting = <(int, String, String)>{};
  static ProviderContainer? _container;
  static Timer? _retryTimer;

  static void enqueue(
    ProviderContainer container, {
    required int profileId,
    required String groupName,
    required String proxyName,
  }) {
    if (!ModStore.needsFlagLookup(profileId, proxyName)) return;
    _container = container;
    _waiting.add((profileId, groupName, proxyName));
    // Cards enqueue one by one as they render; gather the whole
    // group first so one batch injects every listener at once.
    _retryTimer?.cancel();
    _retryTimer = Timer(const Duration(milliseconds: 800), _tryStart);
  }

  static void forget(int profileId, String proxyName) {
    _queues[profileId]?.forget(proxyName);
  }

  static bool _ready(ProviderContainer container, int profileId) {
    return container.read(currentProfileIdProvider) == profileId &&
        container.read(coreStatusProvider) == CoreStatus.connected &&
        !ModStore.speedTestRunning;
  }

  static void _tryStart() {
    final container = _container;
    if (container == null || _waiting.isEmpty) return;
    final currentGroup = container.read(
      currentProfileProvider.select((profile) => profile?.currentGroupName),
    );
    final ready = <(int, String, String)>[];
    _waiting.removeWhere((entry) {
      final (profileId, groupName, proxyName) = entry;
      if (!ModStore.needsFlagLookup(profileId, proxyName)) return true;
      if (groupName != currentGroup) return true;
      if (!_ready(container, profileId)) return false;
      ready.add(entry);
      return true;
    });
    for (final (profileId, _, proxyName) in ready) {
      _queueOf(container, profileId).enqueue([proxyName]);
    }
    if (_waiting.isNotEmpty) {
      _retryTimer?.cancel();
      _retryTimer = Timer(const Duration(seconds: 5), _tryStart);
    }
  }

  static FlagLookupQueue _queueOf(ProviderContainer container, int profileId) {
    return _queues.putIfAbsent(
      profileId,
      () => FlagLookupQueue(
        needsLookup: (name) => ModStore.needsFlagLookup(profileId, name),
        lookupBatch: (names) => _lookupBatch(container, profileId, names),
        record: (name, code) async {
          await ModStore.setAutoFlag(profileId, name, code);
          container.read(proxyFlagsVersionProvider.notifier).bump();
        },
      ),
    );
  }

  static Future<Map<String, String>> _lookupBatch(
    ProviderContainer container,
    int profileId,
    List<String> names,
  ) async {
    if (!_ready(container, profileId)) {
      throw StateError('flag lookup not ready');
    }
    ModStore.speedTestRunning = true;
    var injected = false;
    try {
      final usedPorts = <int>{};
      final ports = <String, int>{};
      for (final name in names) {
        final port = await freeLoopbackPort(exclude: usedPorts);
        usedPorts.add(port);
        ports[name] = port;
      }
      ModStore.speedTestListeners = [
        for (final (index, name) in names.indexed)
          {
            'name': 'mod-flag-$index',
            'type': 'mixed',
            'listen': '127.0.0.1',
            'port': ports[name],
            'proxy': name,
          },
      ];
      injected = true;
      final applied = await container
          .read(setupActionProvider.notifier)
          .applyProfile(silence: true, force: true);
      if (!applied || !_ready(container, profileId)) {
        throw StateError('flag lookup aborted');
      }
      final found = <String, String>{};
      for (final name in names) {
        if (container.read(currentProfileIdProvider) != profileId ||
            container.read(coreStatusProvider) != CoreStatus.connected) {
          throw StateError('flag lookup aborted');
        }
        final code = await fetchExitCountryCode(
          ports[name]!,
          isCancelled: () =>
              container.read(currentProfileIdProvider) != profileId,
        );
        if (code != null) found[name] = code;
      }
      return found;
    } finally {
      ModStore.speedTestListeners = const [];
      if (injected) {
        try {
          await container
              .read(setupActionProvider.notifier)
              .applyProfile(silence: true, force: true);
        } catch (_) {}
      }
      ModStore.speedTestRunning = false;
      _tryStart();
    }
  }
}

const _autoPick = '__auto__';

/// Manual flag pick from the long-press menu; '' in the store means
/// no flag, removing the record restores automatic recognition.
Future<void> showModifyFlag(
  BuildContext context,
  WidgetRef ref, {
  required Proxy proxy,
  required String groupName,
}) async {
  final profileId = ref.read(currentProfileIdProvider);
  if (profileId == null) return;
  final res = await showNestedSheet<String>(
    context,
    builder: (context) => SelectionSheet<String>(
      title: '修改国旗',
      sections: [
        const SelectionSection(items: ['', _autoPick]),
        SelectionSection(
          label: '地区',
          items: [for (final region in proxyRegions) region.code],
        ),
      ],
      labelBuilder: (item) => switch (item) {
        '' => '不要旗',
        _autoPick => '恢复自动识别',
        _ => '${flagEmoji(item)} ${proxyRegionOf(item)?.label ?? item}',
      },
      selectedOf: (ref) {
        ref.watch(proxyFlagsVersionProvider);
        return ModStore.manualFlagOf(profileId, proxy.name) ?? _autoPick;
      },
      onSelected: (item) => Navigator.of(context).pop(item),
    ),
  );
  if (res == null || !context.mounted) return;
  final container = ProviderScope.containerOf(context);
  await ModStore.setManualFlag(
    profileId,
    proxy.name,
    res == _autoPick ? null : res,
  );
  ref.read(proxyFlagsVersionProvider.notifier).bump();
  if (res == _autoPick) {
    FlagLookup.forget(profileId, proxy.name);
    FlagLookup.enqueue(
      container,
      profileId: profileId,
      groupName: groupName,
      proxyName: proxy.name,
    );
  }
}

const _sensitiveKeys = {
  'password',
  'uuid',
  'private-key',
  'pre-shared-key',
  'auth-key',
  'token',
  'secret',
  'psk',
};

bool _isSensitiveKey(String key) {
  final lower = key.toLowerCase();
  return _sensitiveKeys.contains(lower) ||
      lower.endsWith('password') ||
      lower.endsWith('private-key');
}

/// Read-only node details: basics plus the kernel's full definition,
/// secrets masked until tapped open.
Future<void> showProxyInfo(
  BuildContext context,
  WidgetRef ref, {
  required Proxy proxy,
  required String groupName,
}) async {
  await showNestedSheet<void>(
    context,
    builder: (context) => _ProxyInfoSheet(proxy: proxy, groupName: groupName),
  );
}

class _ProxyInfoSheet extends ConsumerStatefulWidget {
  final Proxy proxy;
  final String groupName;

  const _ProxyInfoSheet({required this.proxy, required this.groupName});

  @override
  ConsumerState<_ProxyInfoSheet> createState() => _ProxyInfoSheetState();
}

class _ProxyInfoSheetState extends ConsumerState<_ProxyInfoSheet> {
  Map<String, dynamic>? _definition;
  var _loaded = false;
  final _revealed = <String>{};

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    Map<String, dynamic>? definition;
    try {
      definition = await ref
          .read(coreHandlerProvider)
          .api
          .proxyDefinition(widget.proxy.name);
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _definition = definition;
      _loaded = true;
    });
  }

  List<(String, String, bool)> _definitionRows() {
    final rows = <(String, String, bool)>[];
    void walk(String prefix, Map<dynamic, dynamic> map) {
      for (final entry in map.entries) {
        final key = entry.key.toString();
        final path = prefix.isEmpty ? key : '$prefix.$key';
        final value = entry.value;
        if (value is Map) {
          walk(path, value);
        } else if (value is List) {
          rows.add((path, value.join(', '), _isSensitiveKey(key)));
        } else if (value != null) {
          rows.add((path, value.toString(), _isSensitiveKey(key)));
        }
      }
    }

    final definition = _definition;
    if (definition != null) walk('', definition);
    return rows;
  }

  Future<void> _copyShareLink() async {
    var definition = _definition;
    if (definition == null) {
      try {
        definition = await ref
            .read(coreHandlerProvider)
            .api
            .proxyDefinition(widget.proxy.name);
      } catch (_) {}
    }
    if (definition == null) {
      dialogs.showBanner('内核没返回这个节点的参数，生成不了分享链接', level: BannerLevel.warning);
      return;
    }
    final List<String> links;
    try {
      links = await ref.read(coreHandlerProvider).encodeShareLinks([
        {...definition, 'name': widget.proxy.name},
      ]);
    } catch (error) {
      dialogs.showBanner(
        '${widget.proxy.type} 协议生成分享链接失败：${compactError(error)}',
        level: BannerLevel.warning,
      );
      return;
    }
    final link = links.isEmpty ? '' : links.first.trim();
    if (!link.contains('://')) {
      dialogs.showBanner(
        '${widget.proxy.type} 协议不支持生成分享链接',
        level: BannerLevel.warning,
      );
      return;
    }
    await Clipboard.setData(ClipboardData(text: link));
    dialogs.showBanner('分享链接已复制');
  }

  Widget _row(
    String title,
    String value, {
    bool sensitive = false,
    VoidCallback? onPressed,
    Widget? trailing,
  }) {
    final shown = !sensitive || _revealed.contains(title);
    return DecorationListItem(
      onPressed: onPressed,
      title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        shown ? value : '••••••••',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      trailing:
          trailing ??
          (sensitive
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: shown ? '隐藏' : '显示',
                  onPressed: () => setState(() {
                    shown ? _revealed.remove(title) : _revealed.add(title);
                  }),
                  icon: GlyphIcon(shown ? AppGlyphs.eyeOff : AppGlyphs.eye),
                ),
                IconButton(
                  tooltip: '复制',
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: value));
                    dialogs.showBanner('已复制');
                  },
                  icon: const GlyphIcon(AppGlyphs.copy),
                ),
              ],
            )
          : null),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(proxyFlagsVersionProvider);
    ref.watch(chainDialersVersionProvider);
    final profileId = ref.watch(currentProfileIdProvider);
    final proxy = widget.proxy;
    final groups = ref.read(groupsProvider);
    final delayState = computeProxyDelayState(
      proxyName: proxy.name,
      testUrl: ref.read(
        patchClashConfigProvider.select((state) => state.testUrl),
      ),
      groups: groups,
      selectedMap: ref.read(selectedMapProvider),
      delayMap: ref.read(delayDataSourceProvider),
    );
    var delay = delayState.delay;
    if (delay == 0) {
      delay = ModStore.delayCache['$profileId|${proxy.name}']?[0] ?? 0;
    }
    final speed = ModStore.speedOf(profileId, proxy.name);
    final manualDialer = ModStore.chainDialerOf(profileId, proxy.name);
    final configDialer = ModStore.configDialerOf(profileId, proxy.name);
    final front = manualDialer ?? configDialer;
    final definitionRows = _definitionRows();
    return Scaffold(
      title: '节点具体信息',
      body: ListView(
        padding: context.listInsets.page(
          top: context.contentTopPadding,
          bottom: 32 + context.bottomInset,
        ),
        children: [
          _row('显示名', ModStore.displayNameOf(profileId, proxy.name)),
          _row('原名', proxy.name),
          _row(
            '分享链接',
            '点一下生成并复制',
            onPressed: _copyShareLink,
            trailing: const GlyphIcon(AppGlyphs.copy),
          ),
          _row('类型', proxy.type),
          _row('所属组', widget.groupName),
          _row(
            '延迟',
            delay > 0
                ? '$delay ms'
                : delay < 0
                ? '超时'
                : '未测延迟',
          ),
          _row(
            '真实速度',
            speed == null
                ? '未测速'
                : speed > 0
                ? '${speed.toStringAsFixed(1)}MB/s'
                : '测速失败',
          ),
          _row(
            '前置代理',
            front == null
                ? '无'
                : manualDialer != null
                ? front
                : '$front（配置自带）',
          ),
          _row(
            '落地区域',
            ModStore.exitGeoOf(profileId, proxy.name)?.placeText ??
                '未查，点一下查',
            onPressed: () => showExitGeo(
              context,
              ref,
              proxy,
              onGeo: (_) {
                if (mounted) setState(() {});
              },
            ),
            trailing: const GlyphIcon(AppGlyphs.chevronForward),
          ),
          if (!_loaded)
            _row('完整参数', '正在读取…')
          else if (definitionRows.isEmpty)
            _row('完整参数', '内核没返回这个节点的参数')
          else
            for (final (key, value, sensitive) in definitionRows)
              if (key != 'name' && key != 'type')
                _row(key, value, sensitive: sensitive),
        ],
      ),
    );
  }
}
