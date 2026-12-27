import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/models/custom_profile_issues.dart';
import 'package:fl_clash/models/custom_proxy_names.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/mod.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'exit_geo.dart';
import 'proxy_info.dart';
import 'speed_test.dart';

void selectGroupProxy(
  WidgetRef ref, {
  required String groupName,
  required GroupType groupType,
  required String proxyName,
}) {
  final isComputedSelected = groupType.isComputedSelected;
  if (isComputedSelected || groupType == GroupType.Selector) {
    final currentProxyName = ref.read(proxyNameProvider(groupName));
    final nextProxyName = switch (isComputedSelected) {
      true => currentProxyName == proxyName ? '' : proxyName,
      false => proxyName,
    };
    ref
        .read(proxiesActionProvider.notifier)
        .changeProxyDebounce(groupName, nextProxyName);
    return;
  }
  dialogs.showBanner(
    currentAppLocalizations.notSelectedTip,
    level: BannerLevel.warning,
  );
}

/// Built-ins and groups have no definition, and a custom profile's own proxies
/// are the local proxies already.
bool _isAddableToLocal(Proxy proxy, {required bool isCustomProfile}) {
  return (proxy.providerName != null || !isCustomProfile) &&
      !reservedCustomProxyNames.contains(proxy.name) &&
      GroupTypeExtension.getGroupType(proxy.type) == null;
}

class ProxyCard extends ConsumerWidget {
  final String groupName;
  final Proxy proxy;
  final GroupType groupType;
  final ProxyCardType type;
  final String? testUrl;

  const ProxyCard({
    super.key,
    required this.groupName,
    required this.testUrl,
    required this.proxy,
    required this.groupType,
    required this.type,
  });

  Measure get measure => globalState.measure;

  Widget _buildProxyNameText(BuildContext context, WidgetRef ref) {
    ref.watch(proxyFlagsVersionProvider);
    ref.watch(pinnedVersionProvider);
    final profileId = ref.watch(currentProfileIdProvider);
    final manuallyPinned =
        _speedEligible &&
        ModStore.pinnedOf(profileId, groupName).contains(proxy.name);
    final displayName = _speedEligible
        ? ModStore.displayNameOf(profileId, proxy.name)
        : proxy.name;
    if (_speedEligible &&
        profileId != null &&
        ModStore.needsFlagLookup(profileId, proxy.name)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted) return;
        FlagLookup.enqueue(
          ProviderScope.containerOf(context),
          profileId: profileId,
          groupName: groupName,
          proxyName: proxy.name,
        );
      });
    }
    final lines = type == ProxyCardType.compact ? 1 : 2;
    final nameText = SizedBox(
      height: measure.textHeight(AppTextStyle.subheadline) * lines,
      child: EmojiText(
        displayName,
        maxLines: lines,
        overflow: TextOverflow.ellipsis,
        style: AppTextStyle.subheadline.of(context),
      ),
    );
    if (!manuallyPinned) return nameText;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 3,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 3),
          child: GlyphIcon(
            AppGlyphs.pin,
            size: 14,
            color: context.colorScheme.primary,
          ),
        ),
        Expanded(child: nameText),
      ],
    );
  }

  void _handleSelect(WidgetRef ref) {
    selectGroupProxy(
      ref,
      groupName: groupName,
      groupType: groupType,
      proxyName: proxy.name,
    );
  }

  void _handleAddToLocalProxies(WidgetRef ref) {
    final proxiesAction = ref.read(proxiesActionProvider.notifier);
    globalState.safeRun(() => proxiesAction.addToLocalProxies(proxy.name));
  }

  bool get _hasDelayText =>
      proxy.type != 'Reject' &&
      proxy.type != 'RejectDrop' &&
      proxy.name != 'REJECT' &&
      proxy.name != 'REJECT-DROP';

  bool get _chainEligible => proxy.providerName == null && _speedEligible;

  bool get _speedEligible =>
      !reservedCustomProxyNames.contains(proxy.name) &&
      GroupTypeExtension.getGroupType(proxy.type) == null &&
      proxy.type != 'Direct' &&
      proxy.type != 'Reject' &&
      proxy.type != 'RejectDrop';

  Future<void> _handleChain(BuildContext context, WidgetRef ref) async {
    final profileId = ref.read(currentProfileIdProvider);
    if (profileId == null) return;
    final groups = ref.read(groupsProvider);
    final dialers = ModStore.chainDialersOfProfile(profileId);
    final loopOf = dialerLoopsOf(
      [
        for (final (index, group) in groups.indexed)
          ProxyGroup(
            id: index,
            name: group.name,
            type: group.type,
            proxies: [for (final member in group.all) member.name],
          ),
      ],
      proxy: proxy.name,
      dialers: dialers,
    );
    bool loops(String target) => loopOf(target).isNotEmpty;
    final groupNames = {for (final group in groups) group.name};
    final nodeNames = <String>{};
    for (final group in groups) {
      for (final member in group.all) {
        if (member.name != proxy.name &&
            isRealProxy(member, groupNames) &&
            !loops(member.name)) {
          nodeNames.add(member.name);
        }
      }
    }
    final appLocalizations = context.appLocalizations;
    final delayMap = ref.read(delayDataSourceProvider);
    final selectedMap = ref.read(selectedMapProvider);
    final defaultTestUrl = ref.read(
      patchClashConfigProvider.select((state) => state.testUrl),
    );
    int delayOf(String name) {
      final state = computeProxyDelayState(
        proxyName: name,
        testUrl: defaultTestUrl,
        groups: groups,
        selectedMap: selectedMap,
        delayMap: delayMap,
      );
      var delay = state.delay;
      if (delay == 0) {
        delay = ModStore.delayCache['$profileId|$name']?[0] ?? 0;
      }
      return delay;
    }

    final nodeTypes = <String, String>{
      for (final group in groups)
        for (final member in group.all)
          if (isRealProxy(member, groupNames)) member.name: member.type,
    };
    final configDialer = ModStore.configDialerOf(profileId, proxy.name);
    final manualDialer = ModStore.chainDialerOf(profileId, proxy.name);
    String markedSubtitle(String name, {bool node = false}) {
      return proxyNodeSubtitle(
        delay: delayOf(name),
        speed: node ? ModStore.speedOf(profileId, name) : null,
        type: node ? nodeTypes[name] : null,
        extra: name == configDialer ? '配置自带' : null,
      );
    }

    final res = await showNestedSheet<String>(
      context,
      builder: (context) => SelectionSheet<String>(
        title: '前置代理',
        sections: [
          SelectionSection(
            items: [''],
            subtitleBuilder: (_, item) => configDialer == null
                ? null
                : manualDialer == null
                ? '实际用配置自带的 ${groupNames.contains(configDialer) ? configDialer : ModStore.displayNameOf(profileId, configDialer)}'
                : '取消手动后用配置自带的 ${groupNames.contains(configDialer) ? configDialer : ModStore.displayNameOf(profileId, configDialer)}',
          ),
          SelectionSection(
            label: appLocalizations.proxyGroup,
            items: [
              for (final group in groups)
                if (!loops(group.name)) group.name,
            ],
            subtitleBuilder: (_, item) => markedSubtitle(item),
          ),
          SelectionSection(
            label: '节点',
            items: nodeNames.toList(),
            subtitleBuilder: (_, item) => markedSubtitle(item, node: true),
          ),
        ],
        labelBuilder: (item) => item.isEmpty
            ? appLocalizations.none
            : nodeNames.contains(item)
            ? ModStore.displayNameOf(profileId, item)
            : item,
        selectedOf: (ref) {
          ref.watch(chainDialersVersionProvider);
          return ModStore.chainDialerOf(profileId, proxy.name) ?? '';
        },
        onSelected: (item) => Navigator.of(context).pop(item),
      ),
    );
    if (res == null) return;
    await ModStore.setChainDialer(
      profileId,
      proxy.name,
      res.isEmpty ? null : res,
    );
    ref.read(chainDialersVersionProvider.notifier).bump();
    ref
        .read(setupActionProvider.notifier)
        .applyProfileDebounce(silence: true);
  }

  List<PopupMenuItem> _menuItems(
    BuildContext context,
    WidgetRef ref, {
    required bool inUse,
    required bool pinned,
    required bool addable,
    required bool isCustomProfile,
  }) {
    final appLocalizations = context.appLocalizations;
    return [
      if (groupType == GroupType.Selector)
        PopupMenuItem(
          glyph: AppGlyphs.checkCircle,
          label: appLocalizations.select,
          checked: inUse,
          onPressed: () => _handleSelect(ref),
        )
      else if (groupType.isComputedSelected)
        PopupMenuItem(
          glyph: AppGlyphs.pin,
          label: appLocalizations.preferred,
          checked: pinned,
          onPressed: () => _handleSelect(ref),
        ),
      if (addable)
        PopupMenuItem(
          glyph: AppGlyphs.listAdd,
          label: appLocalizations.addToLocalProxies,
          onPressed: () => _handleAddToLocalProxies(ref),
        ),
      if (!isCustomProfile && _chainEligible)
        PopupMenuItem(
          glyph: AppGlyphs.link,
          label: '添加前置代理',
          onPressed: () => _handleChain(context, ref),
        ),
      if (_speedEligible)
        PopupMenuItem(
          glyph: AppGlyphs.speed,
          label: '测真实速度',
          onPressed: () => speedTestSingle(context, ref, proxy),
        ),
      if (_speedEligible)
        PopupMenuItem(
          glyph: AppGlyphs.proxies,
          label: '查看落地区域',
          onPressed: () => showExitGeo(context, ref, proxy),
        ),
      if (_speedEligible)
        PopupMenuItem(
          glyph: AppGlyphs.info,
          label: '查看节点具体信息',
          onPressed: () =>
              showProxyInfo(context, ref, proxy: proxy, groupName: groupName),
        ),
      if (_speedEligible)
        PopupMenuItem(
          glyph: AppGlyphs.locate,
          label: '修改国旗',
          onPressed: () =>
              showModifyFlag(context, ref, proxy: proxy, groupName: groupName),
        ),
      if (_speedEligible)
        PopupMenuItem(
          glyph: AppGlyphs.copy,
          label: '复制分享链接',
          onPressed: () => copyProxyShareLink(ref, proxy),
        ),
    ];
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final measure = globalState.measure;
    final isLoose = type == ProxyCardType.loose;
    final delayWidth = ValueNotifier<double>(0);
    final delayText = _DelayText(
      proxy: proxy,
      testUrl: testUrl,
      alignment: isLoose ? Alignment.centerLeft : Alignment.centerRight,
      widthNotifier: delayWidth,
    );
    final proxyNameText = _buildProxyNameText(context, ref);
    final typeStyle = AppTextStyle.footnote
        .of(context)
        .copyWith(
          overflow: TextOverflow.ellipsis,
          color: context.colorScheme.onSurface.opacity80,
        );
    final chainStyle = AppTextStyle.caption1
        .of(context)
        .copyWith(
          overflow: TextOverflow.ellipsis,
          color: context.colorScheme.onSurface.opacity80,
        );
    final details = isLoose
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                height: measure.textHeight(AppTextStyle.footnote),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Flexible(
                      child: _ProxyDesc(proxy: proxy, style: typeStyle),
                    ),
                    _SpeedText(proxy: proxy, groupName: groupName),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              delayText,
            ],
          )
        : SizedBox(
            height: measure.textHeight(AppTextStyle.footnote),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Flexible(
                  flex: 1,
                  child: TooltipText(
                    text: Text(proxy.type, maxLines: 1, style: typeStyle),
                  ),
                ),
                _SpeedText(proxy: proxy, groupName: groupName),
                delayText,
              ],
            ),
          );
    return Consumer(
      builder: (context, ref, _) {
        final inUse = ref.watch(
          selectedProxyNameProvider(
            groupName,
          ).select((name) => name == proxy.name),
        );
        final pinned =
            groupType.isComputedSelected &&
            ref.watch(
              proxyNameProvider(groupName).select((name) => name == proxy.name),
            );
        final isCustomProfile = ref.watch(
          currentProfileProvider.select(
            (profile) => profile?.type == ProfileType.custom,
          ),
        );
        return ContextMenuRegion(
          menuItems: _menuItems(
            context,
            ref,
            inUse: inUse,
            pinned: pinned,
            addable: _isAddableToLocal(proxy, isCustomProfile: isCustomProfile),
            isCustomProfile: isCustomProfile,
          ),
          child: Card(
            radius: AppCorner.lg,
            enterActionsOnRight: true,
            key: key,
            onPressed: () => _handleSelect(ref),
            isSelected: inUse,
            padding: EdgeInsets.zero,
            child: _DelayHitRegion(
              onTap: _hasDelayText
                  ? () => ref
                        .read(proxiesActionProvider.notifier)
                        .proxyDelayTest(proxy, testUrl)
                  : null,
              alignLeft: isLoose,
              slot: measure.textHeight(AppTextStyle.footnote),
              textHeight: measure.textHeight(AppTextStyle.caption2),
              widthListenable: delayWidth,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 4,
                      children: [
                        Expanded(child: proxyNameText),
                        if (pinned)
                          SelectionBadge(glyph: Glyphs.pin, tonal: !inUse)
                        else if (inUse)
                          const SelectionBadge(),
                      ],
                    ),
                    const SizedBox(height: 2),
                    _ChainLine(proxy: proxy, style: chainStyle),
                    const SizedBox(height: 2),
                    details,
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ProxyDesc extends ConsumerWidget {
  const _ProxyDesc({required this.proxy, required this.style});

  final Proxy proxy;
  final TextStyle style;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isGroup = GroupType.values.any((type) => type.name == proxy.type);
    final nodeName = isGroup
        ? ref.watch(
            realSelectedProxyStateProvider(
              proxy.name,
            ).select((state) => state.proxyName),
          )
        : proxy.name;
    ref.watch(proxyFlagsVersionProvider);
    final shownNode = ModStore.displayNameOf(
      ref.watch(currentProfileIdProvider),
      nodeName,
    );
    final base = nodeName == proxy.name
        ? proxy.type
        : '${proxy.type}($shownNode)';
    return EmojiText(
      base,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
  }
}

class _ChainLine extends ConsumerWidget {
  const _ChainLine({required this.proxy, required this.style});

  final Proxy proxy;
  final TextStyle style;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(chainDialersVersionProvider);
    final profileId = ref.watch(currentProfileIdProvider);
    if (profileId != null && !ModStore.hasConfigDialers(profileId)) {
      ref.read(setupActionProvider.notifier).ensureConfigDialers(profileId);
    }
    ref.watch(proxyFlagsVersionProvider);
    final rawTarget =
        ModStore.chainDialerOf(profileId, proxy.name) ??
        ModStore.configDialerOf(profileId, proxy.name);
    final target = rawTarget == null ||
            ref.read(groupsProvider).any((group) => group.name == rawTarget)
        ? rawTarget
        : ModStore.displayNameOf(profileId, rawTarget);
    final height = globalState.measure.textHeight(AppTextStyle.caption1);
    if (target == null) {
      return SizedBox(height: height);
    }
    return SizedBox(
      height: height,
      child: EmojiText(
        '⛓ $target',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: style,
      ),
    );
  }
}

class _SpeedText extends ConsumerWidget {
  const _SpeedText({required this.proxy, required this.groupName});

  final Proxy proxy;
  final String groupName;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(speedVersionProvider);
    final profileId = ref.watch(currentProfileIdProvider);
    final live = ModStore.liveSpeed;
    if (live != null && live.$1 == profileId && live.$2 == proxy.name) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Text(
          live.$3 > 0 ? '${live.$3.toStringAsFixed(1)}MB/s' : '测速中',
          maxLines: 1,
          style: AppTextStyle.footnote
              .of(context)
              .copyWith(color: context.colorScheme.primary),
        ),
      );
    }
    final entry = ModStore.speedEntryOf(profileId, proxy.name);
    if (entry == null) {
      return const SizedBox.shrink();
    }
    final (speed, testedAt) = entry;
    // Same 7-day freshness window smart selection uses.
    final stale =
        DateTime.now().millisecondsSinceEpoch - testedAt >
        const Duration(days: 7).inMilliseconds;
    // speedVersion above rebuilds this on every new result, so a plain
    // read of the group members is fresh enough for the maximum.
    var groupMaxSpeed = 0.0;
    for (final member
        in ref.read(groupsProvider).getGroup(groupName)?.all ??
            const <Proxy>[]) {
      final memberSpeed = ModStore.speedOf(profileId, member.name) ?? 0;
      if (memberSpeed > groupMaxSpeed) groupMaxSpeed = memberSpeed;
    }
    final tierColor = context.colorScheme.speedColor(speed, groupMaxSpeed);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Text(
        speed > 0 ? '${speed.toStringAsFixed(1)}MB/s' : '—',
        maxLines: 1,
        style: AppTextStyle.footnote.of(context).copyWith(
          color: (tierColor ?? context.colorScheme.onSurfaceVariant)
              .withValues(alpha: stale ? 0.45 : 1),
        ),
      ),
    );
  }
}

class _DelayText extends ConsumerStatefulWidget {
  const _DelayText({
    required this.proxy,
    required this.testUrl,
    required this.alignment,
    required this.widthNotifier,
  });

  final Proxy proxy;
  final String? testUrl;
  final Alignment alignment;
  final ValueNotifier<double> widthNotifier;

  @override
  ConsumerState<_DelayText> createState() => _DelayTextState();
}

class _DelayTextState extends ConsumerState<_DelayText> {
  final FocusNode _focusNode = SkipTraversalFocusNode();
  bool _isFocused = false;

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_handleFocusChange);
  }

  @override
  void dispose() {
    _focusNode.removeListener(_handleFocusChange);
    _focusNode.dispose();
    super.dispose();
  }

  void _handleFocusChange() {
    final isFocused = _focusNode.hasPrimaryFocus;
    if (isFocused == _isFocused) {
      return;
    }
    setState(() {
      _isFocused = isFocused;
    });
  }

  void _handleTestCurrentDelay() {
    ref
        .read(proxiesActionProvider.notifier)
        .proxyDelayTest(widget.proxy, widget.testUrl);
  }

  Widget _withFocusRing(BuildContext context, Widget child) {
    if (!_isFocused) {
      return child;
    }
    return Stack(
      clipBehavior: Clip.none,
      children: [
        child,
        Positioned(
          top: -2,
          right: -3,
          bottom: -2,
          left: -3,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: ShapeDecoration(
                shape: AppShape.xs.copyWith(
                  side: focusRingSide(context.colorScheme),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final slot = globalState.measure.textHeight(AppTextStyle.footnote);
    if (widget.proxy.type == 'Reject' ||
        widget.proxy.type == 'RejectDrop' ||
        widget.proxy.name == 'REJECT' ||
        widget.proxy.name == 'REJECT-DROP') {
      return SizedBox(height: slot);
    }
    final delay = ref.watch(
      delayProvider(proxyName: widget.proxy.name, testUrl: widget.testUrl),
    );
    final phase = ref.watch(
      delayTestPhaseProvider(
        proxyName: widget.proxy.name,
        testUrl: widget.testUrl,
      ),
    );
    final label = delay == null
        ? null
        : delay > 0
        ? '$delay ms'
        : delayFailureText(delay, context.appLocalizations);
    widget.widthNotifier.value = phase != null || label == null
        ? slot
        : globalState.measure
              .computeTextSize(
                Text(
                  label,
                  maxLines: 1,
                  style: AppTextStyle.caption2.of(context, emphasized: true),
                ),
              )
              .width;
    return Actions(
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            _handleTestCurrentDelay();
            return null;
          },
        ),
      },
      child: Focus(
        focusNode: _focusNode,
        child: SizedBox(
          height: slot,
          child: FadeBox(
            alignment: widget.alignment,
            child: phase != null || delay == null
                ? SizedBox(
                    height: slot,
                    width: slot,
                    child: _withFocusRing(context, switch (phase) {
                      DelayTestPhase.running ||
                      DelayTestPhase.queued => Center(
                        child: Text(
                          '…',
                          maxLines: 1,
                          style: AppTextStyle.caption2
                              .of(context, emphasized: true)
                              .copyWith(
                                color: context
                                    .colorScheme
                                    .onSurfaceVariant
                                    .opacity38,
                              ),
                        ),
                      ),
                      null => HoverTooltip(
                        message: context.appLocalizations.delayTest,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: _handleTestCurrentDelay,
                          child: GlyphIcon(AppGlyphs.bolt, size: slot),
                        ),
                      ),
                    }),
                  )
                : GestureDetector(
                    onTap: _handleTestCurrentDelay,
                    child: _withFocusRing(
                      context,
                      Text(
                        label!,
                        maxLines: 1,
                        style: AppTextStyle.caption2
                            .of(context, emphasized: true)
                            .copyWith(
                              overflow: TextOverflow.ellipsis,
                              color: context.colorScheme.delayColor(delay),
                            ),
                      ),
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

class _DelayHitRegion extends SingleChildRenderObjectWidget {
  const _DelayHitRegion({
    required this.onTap,
    required this.alignLeft,
    required this.slot,
    required this.textHeight,
    required this.widthListenable,
    required super.child,
  });

  final VoidCallback? onTap;
  final bool alignLeft;
  final double slot;
  final double textHeight;
  final ValueListenable<double> widthListenable;

  @override
  _RenderDelayHitRegion createRenderObject(BuildContext context) {
    return _RenderDelayHitRegion(
      onTap: onTap,
      alignLeft: alignLeft,
      slot: slot,
      textHeight: textHeight,
      widthListenable: widthListenable,
      gestureSettings: MediaQuery.maybeGestureSettingsOf(context),
    );
  }

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderDelayHitRegion renderObject,
  ) {
    renderObject
      ..onTap = onTap
      ..alignLeft = alignLeft
      ..slot = slot
      ..textHeight = textHeight
      ..widthListenable = widthListenable
      ..gestureSettings = MediaQuery.maybeGestureSettingsOf(context);
  }
}

class _RenderDelayHitRegion extends RenderProxyBox {
  _RenderDelayHitRegion({
    required VoidCallback? onTap,
    required bool alignLeft,
    required double slot,
    required double textHeight,
    required ValueListenable<double> widthListenable,
    required DeviceGestureSettings? gestureSettings,
  }) : _alignLeft = alignLeft,
       _slot = slot,
       _textHeight = textHeight,
       _widthListenable = widthListenable {
    _tap
      ..onTap = onTap
      ..gestureSettings = gestureSettings;
  }

  final TapGestureRecognizer _tap = TapGestureRecognizer();
  bool _alignLeft;
  double _slot;
  double _textHeight;
  ValueListenable<double> _widthListenable;

  set onTap(VoidCallback? value) => _tap.onTap = value;

  set alignLeft(bool value) => _alignLeft = value;

  set slot(double value) => _slot = value;

  set textHeight(double value) => _textHeight = value;

  set widthListenable(ValueListenable<double> value) =>
      _widthListenable = value;

  set gestureSettings(DeviceGestureSettings? value) =>
      _tap.gestureSettings = value;

  Rect get _hotRect {
    if (_tap.onTap == null) {
      return Rect.zero;
    }
    final centerY = size.height - _slot / 2;
    final top = centerY - _textHeight / 2 - 10;
    final bottom = centerY + _textHeight / 2 + 10;
    final textWidth = _widthListenable.value;
    return _alignLeft
        ? Rect.fromLTRB(0, top, 12 + textWidth + 12, bottom)
        : Rect.fromLTRB(
            size.width - 12 - textWidth - 8,
            top,
            size.width,
            bottom,
          );
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    final childHit = child?.hitTest(result, position: position) ?? false;
    if (_hotRect.contains(position)) {
      result.add(BoxHitTestEntry(this, position));
      return true;
    }
    return childHit;
  }

  @override
  void handleEvent(PointerEvent event, BoxHitTestEntry entry) {
    if (event is PointerDownEvent && _tap.onTap != null) {
      _tap.addPointer(event);
    }
  }

  @override
  void dispose() {
    _tap.dispose();
    super.dispose();
  }
}
