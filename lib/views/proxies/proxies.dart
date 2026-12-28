import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/mod.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/proxies/list.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'speed_test.dart';
import 'tab.dart';

class ProxiesView extends ConsumerStatefulWidget {
  const ProxiesView({super.key, this.picker = false});

  /// Leaves the bar only its search and delay test, for picking a proxy from a
  /// sheet.
  final bool picker;

  @override
  ConsumerState<ProxiesView> createState() => _ProxiesViewState();
}

class _ProxiesViewState extends ConsumerState<ProxiesView> {
  final GlobalKey<ProxiesTabViewState> _proxiesTabKey = GlobalKey();

  // The same instance on every build, so the bar changing with the current
  // group or its delay test leaves the page alone.
  late final _tabView = ProxiesTabView(key: _proxiesTabKey);
  bool _isTab = false;

  void _updateStyle(
    ProxiesStyleProps Function(ProxiesStyleProps state) update,
  ) {
    ref.read(proxiesStyleSettingProvider.notifier).update(update);
  }

  List<PopupMenuItem> _buildMenuItems(
    BuildContext context,
    ProxiesStyleProps style,
  ) {
    final appLocalizations = context.appLocalizations;
    return [
      _optionsMenuItem(
        glyph: AppGlyphs.appsList,
        label: appLocalizations.style,
        section: const PopupMenuSection(),
        options: ProxiesType.values,
        value: style.type,
        textOf: (type) => type.label,
        onSelected: (type) =>
            _updateStyle((state) => state.copyWith(type: type)),
      ),
      _optionsMenuItem(
        glyph: AppGlyphs.sort,
        label: '排序方式',
        options: ModSortMode.values,
        value: ModStore.resolveSortMode(style.sortType.name),
        textOf: (mode) => switch (mode) {
          ModSortMode.smart => '综合',
          ModSortMode.pinnedSmart => '手动置顶+综合',
          ModSortMode.delay => appLocalizations.delay,
          ModSortMode.speed => '真实速度',
          ModSortMode.none => appLocalizations.defaultText,
          ModSortMode.name => appLocalizations.name,
        },
        note: '置顶名单长按顶部策略组名设置',
        onSelected: (mode) async {
          await ModStore.setSortMode(mode);
          ref.read(smartSortVersionProvider.notifier).bump();
          _updateStyle(
            (state) => state.copyWith(
              sortType: switch (mode) {
                ModSortMode.delay => ProxiesSortType.delay,
                ModSortMode.name => ProxiesSortType.name,
                _ => ProxiesSortType.none,
              },
            ),
          );
          ref.read(proxiesActionProvider.notifier).updateGroupsDebounce();
        },
      ),
      _optionsMenuItem(
        glyph: AppGlyphs.dashboard,
        label: appLocalizations.layout,
        options: ProxiesLayout.values,
        value: style.layout,
        textOf: (layout) => switch (layout) {
          ProxiesLayout.tight => appLocalizations.tight,
          ProxiesLayout.standard => appLocalizations.standard,
          ProxiesLayout.loose => appLocalizations.loose,
        },
        onSelected: (layout) =>
            _updateStyle((state) => state.copyWith(layout: layout)),
      ),
      _optionsMenuItem(
        glyph: AppGlyphs.textSize,
        label: appLocalizations.size,
        options: ProxyCardType.values,
        value: style.cardType,
        textOf: (type) => type.label,
        onSelected: (type) =>
            _updateStyle((state) => state.copyWith(cardType: type)),
      ),
      if (style.type == ProxiesType.list)
        _optionsMenuItem(
          glyph: AppGlyphs.iconTile,
          label: appLocalizations.iconStyle,
          options: ProxiesIconStyle.values,
          value: style.iconStyle,
          textOf: (iconStyle) => switch (iconStyle) {
            ProxiesIconStyle.filled => appLocalizations.iconStyleFilled,
            ProxiesIconStyle.plain => appLocalizations.iconStylePlain,
            ProxiesIconStyle.hidden => appLocalizations.iconStyleHidden,
          },
          onSelected: (iconStyle) =>
              _updateStyle((state) => state.copyWith(iconStyle: iconStyle)),
        ),
      _optionsMenuItem(
        glyph: AppGlyphs.bolt,
        label: '自动测延迟间隔（本订阅）',
        options: const [0, 30, 60, 300, 600, 1800],
        value: ModStore.autoTestIntervalSeconds(
          ref.watch(currentProfileIdProvider),
        ),
        textOf: (seconds) => switch (seconds) {
          0 => '关',
          30 => '30秒',
          60 => '1分钟',
          300 => '5分钟',
          600 => '10分钟',
          _ => '30分钟',
        },
        onSelected: (seconds) async {
          final profileId = ref.read(currentProfileIdProvider);
          if (profileId == null) return;
          await ModStore.setAutoTestIntervalSeconds(profileId, seconds);
          ref.read(autoTestIntervalVersionProvider.notifier).bump();
        },
      ),
      _optionsMenuItem(
        glyph: AppGlyphs.bolt,
        label: '测延迟链接',
        options: [for (final option in delayTestUrlOptions) option.id],
        value: delayTestUrlOptionById(ModStore.delayTestUrlId).id,
        textOf: (id) => delayTestUrlOptionById(id).name,
        note: '所有组统一用这个链接测延迟',
        onSelected: (id) async {
          await ref
              .read(proxiesActionProvider.notifier)
              .setDelayTestUrl(delayTestUrlOptionById(id));
          ref.read(delayTestUrlVersionProvider.notifier).bump();
        },
      ),
      PopupMenuItem(
        glyph: AppGlyphs.speed,
        label: '测真实速度',
        section: const PopupMenuSection(),
        subItems: [
          PopupMenuItem(
            glyph: AppGlyphs.speed,
            label: speedTestRunning ? '速度测速中…' : '速度测速（当前组全测）',
            onPressed: () => speedTestCurrentGroup(context, ref),
          ),
          PopupMenuItem(
            glyph: AppGlyphs.speed,
            label: '速度测速（只测没结果的）',
            onPressed: () =>
                speedTestCurrentGroup(context, ref, onlyMissing: true),
          ),
          _optionsMenuItem(
            glyph: AppGlyphs.speed,
            label: '速度测速地址',
            options: [for (final source in speedTestSources) source.id],
            value: speedTestSourceById(ModStore.speedTestSourceId).id,
            textOf: (id) => speedTestSourceById(id).name,
            note:
                'CF 节点推荐 Google/Firefox\n'
                '其他三源经 CF 节点测不出速度',
            onSelected: (id) async {
              await ModStore.setSpeedTestSourceId(id);
              ref.read(speedTestSourceVersionProvider.notifier).bump();
            },
          ),
          _optionsMenuItem(
            glyph: AppGlyphs.speed,
            label: '测速时长（本订阅）',
            options: speedTestDurationOptions,
            value: ModStore.speedTestSeconds(
              ref.watch(currentProfileIdProvider),
            ),
            textOf: (seconds) => '$seconds秒',
            note: '每个订阅单独记，CF 节点启动慢可调长',
            onSelected: (seconds) async {
              final profileId = ref.read(currentProfileIdProvider);
              if (profileId == null) return;
              await ModStore.setSpeedTestSeconds(profileId, seconds);
              ref.read(speedTestDurationVersionProvider.notifier).bump();
            },
          ),
        ],
      ),
      PopupMenuItem(
        glyph: AppGlyphs.speed,
        label: '综合选择（延迟+速度）',
        subtitle: '（明显更好才切，每组冷却10分钟）',
        checked: ModStore.smartSelect,
        onPressed: () {
          final action = ref.read(proxiesActionProvider.notifier);
          final version = ref.read(smartSelectVersionProvider.notifier);
          action
              .setSmartSelect(!ModStore.smartSelect)
              .then((_) => version.bump());
          version.bump();
        },
      ),
      PopupMenuItem(
        glyph: AppGlyphs.eyeOff,
        label: appLocalizations.hideTimeoutProxies,
        checked: style.hideTimeoutProxies,
        onPressed: () => _updateStyle(
          (state) =>
              state.copyWith(hideTimeoutProxies: !state.hideTimeoutProxies),
        ),
      ),
      PopupMenuItem(
        glyph: AppGlyphs.locate,
        label: '自动加国旗（本订阅）',
        checked: ModStore.autoFlagEnabled(ref.watch(currentProfileIdProvider)),
        onPressed: () async {
          final profileId = ref.read(currentProfileIdProvider);
          if (profileId == null) return;
          final enabled = ModStore.autoFlagEnabled(profileId);
          if (!enabled) {
            final confirmed = await dialogs.showMessage(
              context: context,
              title: '自动加国旗说明',
              confirmText: '知道了',
              message: const TextSpan(
                text:
                    '带五角星★的旗是查落地确认的；带问号?的旗是按名字'
                    '认出的；带手指👆的旗是你手动改的；名字自带的旗'
                    '不带标记。名字里认不出地区的节点，会查落地补上国旗。',
              ),
            );
            if (confirmed != true || !mounted) return;
          }
          await ModStore.setAutoFlagEnabled(profileId, !enabled);
          ref.read(proxyFlagsVersionProvider.notifier).bump();
        },
      ),
    ];
  }

  IconButtonData _delayAction() {
    final isDelayTesting = ref.watch(currentGroupDelayTestingProvider);
    return IconButtonData(
      glyph: AppGlyphs.bolt,
      onPressed: () {
        _proxiesTabKey.currentState?.delayTestCurrentGroup();
      },
      tooltip: context.appLocalizations.delayTest,
      isLoading: isDelayTesting,
    );
  }

  void _onSearch(String value) {
    ref.read(queryProvider(QueryTag.proxies).notifier).value = value;
  }

  @override
  void initState() {
    super.initState();
    ref.listenManual(
      proxiesStyleSettingProvider.select(
        (state) => state.type == ProxiesType.tab,
      ),
      (prev, next) {
        if (prev != next) {
          setState(() {
            _isTab = next;
          });
        }
      },
      fireImmediately: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    final style = ref.watch(proxiesStyleSettingProvider);
    ref.watch(autoTestIntervalVersionProvider);
    ref.watch(delayTestUrlVersionProvider);
    ref.watch(speedTestSourceVersionProvider);
    ref.watch(speedTestDurationVersionProvider);
    ref.watch(speedTestRunningVersionProvider);
    ref.watch(smartSelectVersionProvider);
    ref.watch(smartSortVersionProvider);
    ref.watch(proxyFlagsVersionProvider);
    final isLoading = ref.watch(loadingProvider(LoadingTag.proxies));
    final isInit = ref.watch(initProvider);
    final isUnlisted =
        !isInit &&
        ref.watch(
          currentGroupsStateProvider.select((state) => state.value.isEmpty),
        );
    final picker = widget.picker;
    final mobile = ViewScope.isMobileOf(context);
    final locate = IconButtonData(
      glyph: AppGlyphs.locate,
      onPressed: () => _proxiesTabKey.currentState?.scrollToGroupSelected(),
      tooltip: context.appLocalizations.scrollToSelected,
    );
    final floating = _isTab && !picker && (mobile || system.isAndroid);
    final delay = _isTab && !floating ? _delayAction() : null;
    return Scaffold(
      isLoading: isLoading || !isInit,
      resizeToAvoidBottomInset: false,
      searchActions: [if (_isTab) delay ?? locate],
      iconActions: [?delay, if (_isTab && !picker) locate],
      menuItems: picker ? const [] : _buildMenuItems(context, style),
      title: context.appLocalizations.proxies,
      searchState: AppBarSearchState(onSearch: _onSearch),
      body: Stack(
        children: [
          Positioned.fill(
            child: switch (style.type) {
              _ when isUnlisted => const SizedBox.shrink(),
              ProxiesType.tab => _tabView,
              ProxiesType.list => const ProxiesListView(),
            },
          ),
          // On Android the bolt floats here at any width, foldables too.
          if (floating && !isUnlisted)
            PositionedDirectional(
              end: 16,
              bottom: 16 + context.bottomInset,
              child: _DelayTestButton(
                onPressed: () =>
                    _proxiesTabKey.currentState?.delayTestCurrentGroup(),
              ),
            ),
        ],
      ),
    );
  }
}

class _DelayTestButton extends ConsumerWidget {
  const _DelayTestButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = context.colorScheme;
    final glass = TonalButtonTheme.glassOf(context);
    final isDelayTesting = ref.watch(currentGroupDelayTestingProvider);
    return ElasticPress(
      enabled: !isDelayTesting,
      child: IconButton(
        tooltip: context.appLocalizations.delayTest,
        style: ButtonStyle.from(
          fixedSize: const Size.square(56),
          iconSize: 24,
          backgroundColor: glass ? null : colorScheme.primary,
          foregroundColor: colorScheme.onPrimary,
          ringStandsOff: !glass,
        ),
        onPressed: isDelayTesting ? null : onPressed,
        icon: isDelayTesting
            ? const ActivityIndicator(size: 24)
            : const GlyphIcon(AppGlyphs.bolt),
      ),
    );
  }
}

PopupMenuItem _optionsMenuItem<T>({
  required Glyph glyph,
  required String label,
  required List<T> options,
  required T value,
  required String Function(T option) textOf,
  required ValueSetter<T> onSelected,
  PopupMenuSection? section,
  String? note,
}) {
  return PopupMenuItem(
    glyph: glyph,
    label: label,
    section: section,
    subItems: [
      for (final option in options)
        PopupMenuItem(
          label: textOf(option),
          checked: option == value,
          onPressed: () => onSelected(option),
        ),
      if (note != null)
        for (final (index, line) in note.split('\n').indexed)
          PopupMenuItem(
            label: line,
            section: index == 0 ? const PopupMenuSection() : null,
          ),
    ],
  );
}
