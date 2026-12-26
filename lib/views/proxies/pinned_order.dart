import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/mod.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Edits one group's manually pinned proxies: checked ones sit in
/// front in drag order under the pinned+smart sort mode, and a pinned
/// proxy is never hidden for timing out.
Future<void> showPinnedOrderSheet(
  BuildContext context,
  WidgetRef ref, {
  required String groupName,
}) async {
  if (groupName.contains('全部节点') || groupName.contains('所有节点')) {
    dialogs.showBanner('「$groupName」组不排序，不能设置置顶', level: BannerLevel.warning);
    return;
  }
  final profileId = ref.read(currentProfileIdProvider);
  final groups = ref.read(groupsProvider);
  final group = groups.getGroup(groupName);
  if (profileId == null || group == null) return;
  final groupNames = {for (final g in groups) g.name};
  final seen = <String>{};
  final candidates = [
    for (final proxy in group.all)
      if (isRealProxy(proxy, groupNames) && seen.add(proxy.name)) proxy,
  ];
  final delayMap = ref.read(delayDataSourceProvider);
  final selectedMap = ref.read(selectedMapProvider);
  final defaultTestUrl = ref.read(
    patchClashConfigProvider.select((state) => state.testUrl),
  );
  String subtitleOf(Proxy proxy) {
    final state = computeProxyDelayState(
      proxyName: proxy.name,
      testUrl: defaultTestUrl,
      groups: groups,
      selectedMap: selectedMap,
      delayMap: delayMap,
    );
    var delay = state.delay;
    if (delay == 0) {
      delay = ModStore.delayCache['$profileId|${proxy.name}']?[0] ?? 0;
    }
    final delayText = delay > 0
        ? '$delay ms'
        : delay < 0
        ? '超时'
        : '未测延迟';
    final speed = ModStore.speedOf(profileId, proxy.name);
    final speedText = speed == null
        ? '未测速'
        : speed > 0
        ? '${speed.toStringAsFixed(1)}MB/s'
        : '测速失败';
    return '$delayText · $speedText';
  }

  await showNestedSheet<void>(
    context,
    builder: (context) => _PinnedOrderSheet(
      profileId: profileId,
      groupName: groupName,
      candidates: candidates,
      subtitleOf: subtitleOf,
    ),
  );
}

class _PinnedOrderSheet extends ConsumerStatefulWidget {
  final int profileId;
  final String groupName;
  final List<Proxy> candidates;
  final String Function(Proxy proxy) subtitleOf;

  const _PinnedOrderSheet({
    required this.profileId,
    required this.groupName,
    required this.candidates,
    required this.subtitleOf,
  });

  @override
  ConsumerState<_PinnedOrderSheet> createState() => _PinnedOrderSheetState();
}

class _PinnedOrderSheetState extends ConsumerState<_PinnedOrderSheet> {
  late List<Proxy> _rows;
  late int _pinnedCount;

  @override
  void initState() {
    super.initState();
    final byName = {for (final proxy in widget.candidates) proxy.name: proxy};
    final pinned = [
      for (final name in ModStore.pinnedOf(widget.profileId, widget.groupName))
        ?byName[name],
    ];
    final pinnedNames = {for (final proxy in pinned) proxy.name};
    _pinnedCount = pinned.length;
    _rows = [
      ...pinned,
      for (final proxy in widget.candidates)
        if (!pinnedNames.contains(proxy.name)) proxy,
    ];
  }

  void _toggle(int index) {
    setState(() {
      final proxy = _rows.removeAt(index);
      if (index < _pinnedCount) {
        _pinnedCount--;
        _rows.insert(_pinnedCount, proxy);
      } else {
        _rows.insert(_pinnedCount, proxy);
        _pinnedCount++;
      }
    });
  }

  void _clear() {
    setState(() {
      _pinnedCount = 0;
      final byName = {for (final proxy in _rows) proxy.name: proxy};
      _rows = [
        for (final proxy in widget.candidates) byName[proxy.name]!,
      ];
    });
  }

  Future<void> _save() async {
    await ModStore.setPinned(widget.profileId, widget.groupName, [
      for (final proxy in _rows.take(_pinnedCount)) proxy.name,
    ]);
    ref.read(pinnedVersionProvider.notifier).bump();
    ref.read(proxiesActionProvider.notifier).updateGroupsDebounce();
    if (mounted) Navigator.of(context).pop();
  }

  Widget _buildItem(int index) {
    final proxy = _rows[index];
    final pinned = index < _pinnedCount;
    return ReorderDragStartListener(
      key: Key(proxy.name),
      index: index,
      child: ItemPositionProvider(
        position: ItemPosition.get(index, _rows.length),
        child: DecorationListItem(
          contentPadding: EdgeInsetsDirectional.only(
            start: context.listInsets.leading,
          ),
          leading: Checkbox(
            value: pinned,
            isCircle: true,
            onChanged: (_) => _toggle(index),
          ),
          title: Text(
            pinned ? '${index + 1}. ${proxy.name}' : proxy.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            widget.subtitleOf(proxy),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: pinned ? SortHandle(index: index) : null,
          onPressed: () => _toggle(index),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      confirmationAction: IconButtonData(
        glyph: AppGlyphs.check,
        onPressed: _save,
        tooltip: context.appLocalizations.save,
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsetsDirectional.only(
              start: context.listInsets.leading,
              end: context.listInsets.trailing,
              top: context.contentTopPadding,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '${widget.groupName}：勾选置顶、拖动排顺序，保存生效。'
                    '排序方式选「手动置顶+综合」时排最前面，'
                    '置顶节点超时也不隐藏。',
                  ),
                ),
                if (_pinnedCount > 0)
                  TextButton(
                    onPressed: _clear,
                    child: const Text('清空置顶'),
                  ),
              ],
            ),
          ),
          Expanded(
            child: PrismReorderableListView(
              padding: context.listInsets.page(
                top: 12,
                bottom: 32 + context.bottomInset,
              ),
              proxyDecorator: (child, index, animation) {
                return commonProxyDecorator(
                  _buildItem(index),
                  index,
                  animation,
                );
              },
              onReorderItem: (oldIndex, newIndex) {
                if (oldIndex >= _pinnedCount || newIndex >= _pinnedCount) {
                  return;
                }
                setState(() {
                  _rows = _rows.copyAndReorder(oldIndex, newIndex);
                });
              },
              itemBuilder: (_, index) => _buildItem(index),
              itemCount: _rows.length,
            ),
          ),
        ],
      ),
      title: '设置置顶顺序',
    );
  }
}
