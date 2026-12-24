import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Pastes node links, or an airport subscription URL answering with node
/// links. Returns a summary to show, or null when nothing was added.
Future<String?> showAddLocalNodeDialog(BuildContext context, WidgetRef ref) {
  return dialogs.showCommonDialog<String>(
    child: _AddLocalNodeDialog(ref: ref),
  );
}

class _AddLocalNodeDialog extends StatefulWidget {
  const _AddLocalNodeDialog({required this.ref});

  final WidgetRef ref;

  @override
  State<_AddLocalNodeDialog> createState() => _AddLocalNodeDialogState();
}

class _AddLocalNodeDialogState extends State<_AddLocalNodeDialog> {
  final _controller = TextEditingController();
  String? _error;
  var _adding = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final links = [
      for (final line in _controller.text.split('\n'))
        if (line.trim().isNotEmpty) line.trim(),
    ];
    if (links.isEmpty) {
      setState(() => _error = '先粘贴节点链接');
      return;
    }
    final isSubscription =
        links.length == 1 &&
        (links.single.startsWith('http://') ||
            links.single.startsWith('https://'));
    if (!isSubscription && links.any((link) => !link.isShareLink)) {
      setState(
        () => _error =
            '只认节点链接（ss://、vmess://、vless://、trojan://、'
            'hysteria2://、tuic://、anytls:// 等）或机场订阅链接',
      );
      return;
    }
    setState(() {
      _adding = true;
      _error = null;
    });
    try {
      final action = widget.ref.read(profilesActionProvider.notifier);
      final String message;
      if (isSubscription) {
        final result = await action.addNodeSubscription(links.single);
        message = result.clashConfig
            ? '这是 Clash 配置订阅，已按订阅添加「${result.label}」'
            : '已添加节点订阅「${result.label}」，共 ${result.count} 个节点'
                  '${result.skipped > 0 ? '，跳过 ${result.skipped} 个读不出的链接' : ''}';
      } else {
        final result = await action.addLocalNodes(links);
        message =
            '已添加 ${result.names.length} 个节点到「本地节点」'
            '${result.skipped > 0 ? '，跳过 ${result.skipped} 个读不出的链接' : ''}';
      }
      if (mounted) {
        Navigator.of(context).pop(message);
      }
    } catch (error) {
      if (mounted) {
        setState(() => _error = compactError(error));
      }
    } finally {
      if (mounted) {
        setState(() => _adding = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    return AlertDialog(
      title: '添加节点/订阅',
      hasFields: true,
      actions: [
        TextButton(
          onPressed: _adding ? null : _submit,
          child: Text(appLocalizations.confirm),
        ),
      ],
      child: TextField(
        controller: _controller,
        autofocus: true,
        minLines: 3,
        maxLines: null,
        keyboardType: TextInputType.url,
        autocorrect: false,
        enableIMEPersonalizedLearning: false,
        decoration: InputDecoration(
          hintText: '粘贴节点链接，一行一个；或机场订阅链接\nvless://…',
          errorText: _error,
          errorMaxLines: 4,
        ),
      ),
    );
  }
}

/// The manually added nodes, as a plain list to add to or delete from.
class LocalNodesView extends ConsumerStatefulWidget {
  const LocalNodesView({super.key, this.profileId, this.title = '本地节点'});

  final int? profileId;
  final String title;

  @override
  ConsumerState<LocalNodesView> createState() => _LocalNodesViewState();
}

class _LocalNodesViewState extends ConsumerState<LocalNodesView> {
  List<Map<String, dynamic>>? _nodes;

  @override
  void initState() {
    super.initState();
    unawaited(_reload());
  }

  Future<void> _reload() async {
    final nodes = await ref
        .read(profilesActionProvider.notifier)
        .localNodes(widget.profileId);
    if (mounted) {
      setState(() => _nodes = nodes);
    }
  }

  Future<void> _handleAdd() async {
    final message = await showAddLocalNodeDialog(context, ref);
    if (message != null) {
      await _reload();
    }
  }

  Future<void> _handleDelete(Map<String, dynamic> node) async {
    final name = node['name'].toString();
    final res = await dialogs.showMessage(
      title: '删除节点',
      message: TextSpan(text: '确定删除「$name」吗？'),
      destructive: true,
      confirmText: context.appLocalizations.delete,
    );
    if (!mounted || res != true) {
      return;
    }
    await globalState.safeRun(
      () => ref
          .read(profilesActionProvider.notifier)
          .deleteLocalNode(name, widget.profileId),
      silence: false,
    );
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final nodes = _nodes;
    return Scaffold(
      title: widget.title,
      actions: [
        IconButton(
          tooltip: '添加节点/订阅',
          onPressed: _handleAdd,
          icon: const GlyphIcon(AppGlyphs.addCircle),
        ),
      ],
      body: nodes == null
          ? const SizedBox.shrink()
          : nodes.isEmpty
          ? NullStatus(
              label: '还没有节点',
              description: '点右上角加号，粘贴节点链接添加',
              illustration: NullStatusIllustration.profile,
            )
          : ListView(
              padding: context.listInsets
                  .page(top: 16, bottom: 16)
                  .copyWith(
                    top: context.contentTopPadding,
                    bottom: 16 + context.bottomInset,
                  ),
              children: [
                for (final node in nodes)
                  DecorationListItem(
                    title: Text(
                      node['name'].toString(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      '${node['type']} · ${node['server']}:${node['port']}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: IconButton(
                      tooltip: context.appLocalizations.delete,
                      onPressed: () => _handleDelete(node),
                      icon: const GlyphIcon(AppGlyphs.delete),
                    ),
                  ),
              ],
            ),
    );
  }
}

/// Picks which separately added nodes one profile includes when it runs.
class IncludeLocalNodesView extends ConsumerStatefulWidget {
  const IncludeLocalNodesView({super.key, required this.profile});

  final Profile profile;

  @override
  ConsumerState<IncludeLocalNodesView> createState() =>
      _IncludeLocalNodesViewState();
}

class _IncludeLocalNodesViewState
    extends ConsumerState<IncludeLocalNodesView> {
  final _searchController = TextEditingController();
  List<({Profile profile, String label, List<Map<String, dynamic>> nodes})>?
  _groups;
  late final Set<String> _picked = ModStore.includedLocalNodesOf(
    widget.profile.id,
  );
  var _query = '';
  var _saving = false;
  String? _position;
  List<String> _groupNames = const [];

  String get _positionLabel => switch (_position) {
    'first' => '放最前面',
    final String position when position.startsWith('after:') =>
      '放在「${position.substring(6)}」后面',
    _ => '放最后面（默认）',
  };

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    _position = ModStore.includedGroupPositionOf(widget.profile.id);
    final action = ref.read(profilesActionProvider.notifier);
    _groupNames = await action.profileGroupNames(widget.profile);
    final groups = await action.localNodeGroups();
    _picked.retainWhere(
      {
        for (final group in groups)
          for (final node in group.nodes)
            ProfilesAction.includedNodeKey(
              group.profile.id,
              node['name'].toString(),
            ),
      }.contains,
    );
    if (mounted) {
      setState(() => _groups = groups);
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    await globalState.safeRun(
      () => ref
          .read(profilesActionProvider.notifier)
          .setIncludedLocalNodes(widget.profile, _picked, _position),
      silence: false,
    );
    if (!mounted) return;
    dialogs.showBanner(
      _picked.isEmpty
          ? '已保存，「${widget.profile.realLabel}」不包含单独添加的节点'
          : '已保存，勾选的 ${_picked.length} 个节点会包含进'
                '「${widget.profile.realLabel}」，并按地区组正则自动归组',
      level: BannerLevel.success,
    );
    Navigator.of(context).pop();
  }

  bool _matches(Map<String, dynamic> node) {
    if (_query.isEmpty) return true;
    final text =
        '${node['name']} ${node['type']} ${node['server']}:${node['port']}'
            .toLowerCase();
    return text.contains(_query);
  }

  @override
  Widget build(BuildContext context) {
    final groups = _groups;
    final total = groups?.fold(0, (sum, group) => sum + group.nodes.length);
    return Scaffold(
      title: '包含本地节点',
      confirmationAction: IconButtonData(
        glyph: AppGlyphs.check,
        onPressed: _save,
        tooltip: context.appLocalizations.save,
      ),
      body: groups == null
          ? const SizedBox.shrink()
          : total == 0
          ? const NullStatus(
              label: '还没有单独添加的节点',
              description: '先在添加配置里用「添加节点/订阅」加节点或机场订阅，再回来勾选',
              illustration: NullStatusIllustration.profile,
            )
          : Column(
              children: [
                Padding(
                  padding: context.listInsets
                      .page(top: 16, bottom: 8)
                      .copyWith(top: context.contentTopPadding),
                  child: DecorationListItem(
                    title: const Text('「额外节点」组位置'),
                    subtitle: Text(
                      _positionLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: const GlyphIcon(AppGlyphs.chevronForward),
                    onPressed: _pickPosition,
                  ),
                ),
                Padding(
                  padding: context.listInsets.page(top: 8, bottom: 8),
                  child: TextField(
                    controller: _searchController,
                    autocorrect: false,
                    enableIMEPersonalizedLearning: false,
                    decoration: const InputDecoration(
                      hintText: '搜索节点名或地址',
                    ),
                    onChanged: (value) =>
                        setState(() => _query = value.trim().toLowerCase()),
                  ),
                ),
                Expanded(
                  child: ListView(
                    padding: context.listInsets
                        .page(top: 8, bottom: 16)
                        .copyWith(bottom: 16 + context.bottomInset),
                    children: [
                      for (final group in groups)
                        if (group.nodes.any(_matches)) ...[
                          Padding(
                            padding: const EdgeInsets.only(top: 12, bottom: 4),
                            child: Text(
                              '${group.label}（${group.nodes.length} 个）',
                              style: AppTextStyle.headline.of(context),
                            ),
                          ),
                          for (final node in group.nodes)
                            if (_matches(node))
                              DecorationListItem(
                                title: Text(
                                  node['name'].toString(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                subtitle: Text(
                                  '${node['type']} · '
                                  '${node['server']}:${node['port']}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                trailing: Checkbox(
                                  value: _picked.contains(
                                    ProfilesAction.includedNodeKey(
                                      group.profile.id,
                                      node['name'].toString(),
                                    ),
                                  ),
                                  isCircle: true,
                                  onChanged: (_) => _toggle(
                                    group.profile.id,
                                    node['name'].toString(),
                                  ),
                                ),
                                onPressed: () => _toggle(
                                  group.profile.id,
                                  node['name'].toString(),
                                ),
                              ),
                        ],
                    ],
                  ),
                ),
              ],
            ),
    );
  }

  Future<void> _pickPosition() async {
    final picked = await BaseNavigator.push<String>(
      context,
      _GroupPositionView(groupNames: _groupNames, current: _position),
    );
    if (!mounted || picked == null) return;
    setState(() => _position = picked.isEmpty ? null : picked);
  }

  void _toggle(int sourceProfileId, String name) {
    final key = ProfilesAction.includedNodeKey(sourceProfileId, name);
    setState(() {
      if (!_picked.remove(key)) {
        _picked.add(key);
      }
    });
  }
}

/// Where the 额外节点 group sits among the profile's own groups. Pops
/// '' for last (the default), 'first', or 'after:<group name>'.
class _GroupPositionView extends StatefulWidget {
  const _GroupPositionView({required this.groupNames, required this.current});

  final List<String> groupNames;
  final String? current;

  @override
  State<_GroupPositionView> createState() => _GroupPositionViewState();
}

class _GroupPositionViewState extends State<_GroupPositionView> {
  final _searchController = TextEditingController();
  var _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Widget _option(String label, String value) {
    final selected = (widget.current ?? '') == value;
    return DecorationListItem(
      title: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: selected ? const GlyphIcon(AppGlyphs.check) : null,
      onPressed: () => Navigator.of(context).pop(value),
    );
  }

  @override
  Widget build(BuildContext context) {
    final names = [
      for (final name in widget.groupNames)
        if (_query.isEmpty || name.toLowerCase().contains(_query)) name,
    ];
    return Scaffold(
      title: '「额外节点」组位置',
      body: Column(
        children: [
          Padding(
            padding: context.listInsets
                .page(top: 16, bottom: 8)
                .copyWith(top: context.contentTopPadding),
            child: TextField(
              controller: _searchController,
              autocorrect: false,
              enableIMEPersonalizedLearning: false,
              decoration: const InputDecoration(hintText: '搜索策略组名'),
              onChanged: (value) =>
                  setState(() => _query = value.trim().toLowerCase()),
            ),
          ),
          Expanded(
            child: ListView(
              padding: context.listInsets
                  .page(top: 8, bottom: 16)
                  .copyWith(bottom: 16 + context.bottomInset),
              children: [
                if (_query.isEmpty) ...[
                  _option('放最前面', 'first'),
                  _option('放最后面（默认）', ''),
                ],
                for (final name in names)
                  _option('放在「$name」后面', 'after:$name'),
                if (names.isEmpty && _query.isNotEmpty)
                  const Padding(
                    padding: EdgeInsets.only(top: 24),
                    child: Text('没有这个名字的策略组'),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
