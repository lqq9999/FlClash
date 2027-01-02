import 'dart:async';
import 'dart:convert';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'clipboard_autofill.dart';
import 'custom/custom_proxy_edit.dart';

/// Pastes node links, or an airport subscription URL answering with node
/// links. Returns a summary to show, or null when nothing was added.
Future<String?> showAddLocalNodeDialog(
  BuildContext context,
  WidgetRef ref,
) async {
  final initialText = await clipboardAutofillText(pickClipboardNodes);
  return dialogs.showCommonDialog<String>(
    child: _AddLocalNodeDialog(ref: ref, initialText: initialText ?? ''),
  );
}

class _AddLocalNodeDialog extends StatefulWidget {
  const _AddLocalNodeDialog({required this.ref, this.initialText = ''});

  final WidgetRef ref;
  final String initialText;

  @override
  State<_AddLocalNodeDialog> createState() => _AddLocalNodeDialogState();
}

class _AddLocalNodeDialogState extends State<_AddLocalNodeDialog> {
  late final _controller = TextEditingController(text: widget.initialText);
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
      setState(() => _error = '先粘贴节点链接或订阅链接');
      return;
    }
    final isSubscription =
        links.length == 1 &&
        (links.single.startsWith('http://') ||
            links.single.startsWith('https://'));
    var inWireGuardSection = false;
    bool unreadable(String link) {
      if (RegExp(r'^\[WireGuard\s+.+\]$', caseSensitive: false)
          .hasMatch(link)) {
        inWireGuardSection = true;
        return false;
      }
      if (link.startsWith('[')) inWireGuardSection = false;
      if (inWireGuardSection) return false;
      return !link.isShareLink && parseClientNodeLine(link) == null;
    }

    if (!isSubscription && links.any(unreadable)) {
      setState(
        () => _error =
            '只认节点链接、圈X/Surge/Loon 格式的节点行或机场订阅链接',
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
        message =
            '已添加节点订阅「${result.label}」，共 ${result.count} 个节点'
            '${result.skipped > 0 ? '，跳过 ${result.skipped} 个读不出的节点' : ''}';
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

  Future<void> _pickFile() async {
    final platformFile = await picker.pickerFile();
    if (platformFile == null || !mounted) return;
    setState(() {
      _adding = true;
      _error = null;
    });
    try {
      final bytes = await platformFile.readBytes();
      final text = utf8.decode(
        decompressUnlabeled(bytes),
        allowMalformed: true,
      );
      final result = await widget.ref
          .read(profilesActionProvider.notifier)
          .addNodesFromFile(text, platformFile.name);
      if (mounted) {
        Navigator.of(context).pop(
          '已从文件「${result.label}」提取 ${result.count} 个节点'
          '${result.skipped > 0 ? '，跳过 ${result.skipped} 个读不出的节点' : ''}',
        );
      }
    } catch (error) {
      if (mounted) {
        setState(() => _error = '读取文件失败：${compactError(error)}');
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
      title: '只添加节点/订阅',
      hasFields: true,
      actions: [
        TextButton(
          onPressed: _adding ? null : _pickFile,
          child: const Text('选择本地文件'),
        ),
        TextButton(
          onPressed: _adding ? null : _submit,
          child: Text(appLocalizations.confirm),
        ),
      ],
      child: TextField(
        controller: _controller,
        autofocus: true,
        minLines: 4,
        maxLines: null,
        keyboardType: TextInputType.url,
        autocorrect: false,
        enableIMEPersonalizedLearning: false,
        decoration: InputDecoration(
          hintText: '粘贴节点链接或订阅链接\n'
              '节点链接一行一个\n'
              '订阅链接和本地文件\n'
              '都只提取里面的节点',
          hintMaxLines: 4,
          errorText: _error,
          errorMaxLines: 4,
        ),
      ),
    );
  }
}

/// The manually added nodes, as a plain list to add to or delete from.
/// Protocol and address, plus the tested speed when there is one;
/// an untested node shows no speed placeholder.
String _nodeSubtitle(Map<String, dynamic> node, List<int?> profileIds) {
  final name = node['name'].toString();
  double? speed;
  for (final profileId in profileIds) {
    speed = ModStore.speedOf(profileId, name);
    if (speed != null) break;
  }
  return [
    '${node['type']} · ${node['server']}:${node['port']}',
    if (speed != null)
      speed > 0 ? '${speed.toStringAsFixed(1)}MB/s' : '测速失败',
  ].join(' · ');
}

class LocalNodesView extends ConsumerStatefulWidget {
  const LocalNodesView({super.key, this.profileId, this.title = '本地节点'});

  final int? profileId;
  final String title;

  @override
  ConsumerState<LocalNodesView> createState() => _LocalNodesViewState();
}

class _LocalNodesViewState extends ConsumerState<LocalNodesView> {
  List<Map<String, dynamic>>? _nodes;
  var _sortMode = ModStore.localNodeSortMode;
  var _selecting = false;
  final _selected = <String>{};
  final _delays = <String, int>{};
  final _probeAbort = Completer<void>();
  var _probeCancelled = false;
  var _probing = false;
  var _probeAgain = false;

  int? get _sourceId => widget.profileId ?? ModStore.localNodesProfileId;

  @override
  void initState() {
    super.initState();
    unawaited(_reload(probe: true));
  }

  @override
  void dispose() {
    _probeCancelled = true;
    if (!_probeAbort.isCompleted) _probeAbort.complete();
    super.dispose();
  }

  Future<void> _reload({bool probe = false}) async {
    final nodes = await ref
        .read(profilesActionProvider.notifier)
        .localNodes(widget.profileId);
    if (!mounted) return;
    final sourceId = _sourceId;
    final names = {for (final node in nodes) node['name'].toString()};
    _delays.removeWhere((name, _) => !names.contains(name));
    if (sourceId != null) {
      for (final name in names) {
        final delay = ModStore.delayCache['$sourceId|$name']?[0];
        if (delay != null && delay != 0) {
          _delays.putIfAbsent(name, () => delay);
        }
      }
    }
    setState(() => _nodes = nodes);
    if (probe) {
      unawaited(_probeDelays(nodes));
    }
  }

  Future<void> _probeDelays(List<Map<String, dynamic>> nodes) async {
    final sourceId = _sourceId;
    if (sourceId == null || nodes.isEmpty) return;
    if (_probing) {
      _probeAgain = true;
      return;
    }
    _probing = true;
    try {
      await _probeNodeDelays(
        targets: [
          for (final node in nodes) (sourceId: sourceId, node: node),
        ],
        abort: _probeAbort.future,
        isCancelled: () => _probeCancelled,
        isMounted: () => mounted,
        onResult: (_, name, value) {
          _delays[name] = value;
          if (mounted) setState(() {});
        },
      );
    } finally {
      _probing = false;
    }
    if (_probeAgain && mounted && !_probeCancelled) {
      _probeAgain = false;
      final current = _nodes;
      if (current != null) {
        unawaited(_probeDelays(current));
      }
    }
  }

  Future<void> _handleAdd() async {
    final message = await showAddLocalNodeDialog(context, ref);
    if (message != null) {
      await _reload(probe: true);
    }
  }

  /// The full per-protocol form the custom profile editor uses, saving
  /// back into this profile's file instead of the custom proxy library.
  Future<void> _handleEdit(Map<String, dynamic> node) async {
    final oldName = node['name'].toString();
    final isSubscription =
        widget.profileId != null &&
        (ModStore.localNodeSources['${widget.profileId}'] ?? '').isNotEmpty;
    var saved = false;
    await showNestedFormSheet<CustomProxy>(
      context: context,
      profileId: null,
      overrides: [
        customProxyProvider.overrideWithBuild(
          (_, _) => CustomProxy(
            id: 1,
            definition: Map<String, dynamic>.from(node),
          ),
        ),
      ],
      currentOf: (ref) => ref.read(customProxyProvider),
      formBuilder: (_) => EditCustomProxyView(
        otherNames: {
          for (final other in _nodes ?? const <Map<String, dynamic>>[])
            if (other['name'].toString() != oldName)
              other['name'].toString(),
        },
        note: isSubscription
            ? '这是节点订阅里的节点，刷新节点后，编辑会被订阅内容覆盖'
            : null,
        onSaveDefinition: (definition) async {
          try {
            await ref
                .read(profilesActionProvider.notifier)
                .updateLocalNode(oldName, definition, widget.profileId);
            saved = true;
            return null;
          } catch (error) {
            return compactError(error);
          }
        },
      ),
    );
    if (saved) {
      await _reload(probe: true);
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

  Future<void> _copyShareLinks(List<Map<String, dynamic>> nodes) async {
    if (nodes.isEmpty) return;
    final List<String> links;
    try {
      links = await ref.read(coreHandlerProvider).encodeShareLinks(nodes);
    } catch (error) {
      dialogs.showBanner(
        '生成分享链接失败：${compactError(error)}',
        level: BannerLevel.warning,
      );
      return;
    }
    final valid = [
      for (final link in links)
        if (link.trim().contains('://')) link.trim(),
    ];
    if (valid.isEmpty) {
      dialogs.showBanner(
        nodes.length == 1
            ? '${nodes.single['type']} 协议不支持生成分享链接'
            : '选中的节点都不支持生成分享链接',
        level: BannerLevel.warning,
      );
      return;
    }
    await Clipboard.setData(ClipboardData(text: valid.join('\n')));
    final skipped = nodes.length - valid.length;
    dialogs.showBanner(
      valid.length == 1 && skipped == 0
          ? '分享链接已复制'
          : '已复制 ${valid.length} 条分享链接'
                '${skipped > 0 ? '，$skipped 个不支持已跳过' : ''}',
    );
  }

  void _toggleSelected(String name) {
    setState(() {
      if (!_selected.remove(name)) {
        _selected.add(name);
      }
    });
  }

  Future<void> _handleDeleteSelected() async {
    final count = _selected.length;
    if (count == 0) return;
    final res = await dialogs.showMessage(
      title: '删除节点',
      message: TextSpan(text: '确定删除已选的 $count 个节点吗？删了不能恢复。'),
      destructive: true,
      confirmText: context.appLocalizations.delete,
    );
    if (!mounted || res != true) {
      return;
    }
    await globalState.safeRun(
      () => ref
          .read(profilesActionProvider.notifier)
          .deleteLocalNodes({..._selected}, widget.profileId),
      silence: false,
    );
    if (!mounted) return;
    setState(() {
      _selecting = false;
      _selected.clear();
    });
    await _reload();
  }

  Widget _selectionHeader(
    BuildContext context,
    List<Map<String, dynamic>> nodes,
  ) {
    final allSelected = nodes.every(
      (node) => _selected.contains(node['name'].toString()),
    );
    final colorScheme = context.colorScheme;
    return Padding(
      padding: context.listInsets.page(top: 8, bottom: 8),
      child: Row(
        children: [
          TextButton(
            onPressed: () => setState(() {
              if (allSelected) {
                _selected.clear();
              } else {
                _selected.addAll([
                  for (final node in nodes) node['name'].toString(),
                ]);
              }
            }),
            child: Text(allSelected ? '全不选' : '全选'),
          ),
          const Spacer(),
          TextButton(
            onPressed: _selected.isEmpty
                ? null
                : () => _copyShareLinks([
                    for (final node in nodes)
                      if (_selected.contains(node['name'].toString())) node,
                  ]),
            child: Text('复制已选（${_selected.length}）'),
          ),
          FilledButton(
            onPressed: _selected.isEmpty ? null : _handleDeleteSelected,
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
            child: Text('删除（已选 ${_selected.length} 个）'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final nodes = _nodes;
    final shown = nodes == null
        ? null
        : sortLocalNodes(nodes, _sortMode, _delays);
    return Scaffold(
      title: widget.title,
      actions: [
        if (nodes != null && nodes.isNotEmpty) ...[
          PopupAnchor(
            targetBuilder: (open) => TextButton(
              onPressed: open,
              child: const Text('排序'),
            ),
            popupBuilder: (_) => PopupMenu(
              items: [
                for (final mode in LocalNodeSortMode.values)
                  PopupMenuItem(
                    label: mode.label,
                    checked: mode == _sortMode,
                    onPressed: () {
                      setState(() => _sortMode = mode);
                      unawaited(ModStore.setLocalNodeSortMode(mode));
                    },
                  ),
              ],
            ),
          ),
          TextButton(
            onPressed: () => setState(() {
              _selecting = !_selecting;
              _selected.clear();
            }),
            child: Text(_selecting ? '取消' : '多选'),
          ),
        ],
        IconButton(
          tooltip: '只添加节点/订阅',
          onPressed: _handleAdd,
          icon: const GlyphIcon(AppGlyphs.addCircle),
        ),
      ],
      header: _selecting && nodes != null && nodes.isNotEmpty
          ? _selectionHeader(context, nodes)
          : null,
      body: nodes == null
          ? const SizedBox.shrink()
          : nodes.isEmpty
          ? NullStatus(
              label: '还没有节点',
              description: '点右上角加号，粘贴节点链接或订阅链接添加',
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
                for (final node in shown!)
                  ContextMenuRegion(
                    menuBuilder: _selecting
                        ? null
                        : (_) => [
                            PopupMenuItem(
                              glyph: AppGlyphs.copy,
                              label: '复制分享链接',
                              onPressed: () => _copyShareLinks([node]),
                            ),
                          ],
                    child: DecorationListItem(
                      title: Text(
                        node['name'].toString(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        _nodeSubtitle(node, [
                          ref.read(currentProfileIdProvider),
                          widget.profileId,
                        ]),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_delays[node['name'].toString()] case final delay?
                              when delay != 0)
                            Padding(
                              padding: const EdgeInsets.only(right: 4),
                              child: Text(
                                delay > 0 ? '$delay ms' : '超时',
                                style: TextStyle(
                                  color: context.colorScheme.delayColor(delay),
                                ),
                              ),
                            ),
                          if (_selecting)
                            Checkbox(
                              value: _selected.contains(
                                node['name'].toString(),
                              ),
                              isCircle: true,
                              onChanged: (_) =>
                                  _toggleSelected(node['name'].toString()),
                            )
                          else
                            Transform.translate(
                              offset: const Offset(8, 0),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    tooltip: context.appLocalizations.edit,
                                    onPressed: () => _handleEdit(node),
                                    padding: EdgeInsets.zero,
                                    style: ButtonStyle.from(
                                      minimumSize: const Size(36, 44),
                                      fixedSize: const Size(36, 44),
                                      tapTargetSize:
                                          TapTargetSize.shrinkWrap,
                                    ),
                                    icon: const GlyphIcon(AppGlyphs.edit),
                                  ),
                                  IconButton(
                                    tooltip: context.appLocalizations.delete,
                                    onPressed: () => _handleDelete(node),
                                    padding: EdgeInsets.zero,
                                    style: ButtonStyle.from(
                                      minimumSize: const Size(36, 44),
                                      fixedSize: const Size(36, 44),
                                      tapTargetSize:
                                          TapTargetSize.shrinkWrap,
                                    ),
                                    icon: const GlyphIcon(AppGlyphs.delete),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                      onPressed: _selecting
                          ? () => _toggleSelected(node['name'].toString())
                          : () => _handleEdit(node),
                    ),
                  ),
              ],
            ),
    );
  }
}

var _nodeProbeRunning = false;

/// These nodes may not be in the running config, so copies under a
/// unique prefix are injected for the probe and removed after; the
/// speed-test flag keeps speed/geo sessions and continuous delay
/// testing out meanwhile.
Future<void> _probeNodeDelays({
  required List<({int sourceId, Map<String, dynamic> node})> targets,
  required Future<void> abort,
  required bool Function() isCancelled,
  required bool Function() isMounted,
  required void Function(int sourceId, String name, int value) onResult,
  int? alsoRecordProfileId,
}) async {
  if (targets.isEmpty || _nodeProbeRunning) return;
  final container = globalState.container;
  if (ModStore.speedTestRunning) {
    dialogs.showBanner('测速进行中，这页的延迟先不测', level: BannerLevel.warning);
    return;
  }
  if (container.read(coreStatusProvider) != CoreStatus.connected) {
    dialogs.showBanner('VPN 没开，这页的延迟没测', level: BannerLevel.warning);
    return;
  }
  _nodeProbeRunning = true;
  ModStore.speedTestRunning = true;
  final startProfileId = container.read(currentProfileIdProvider);
  final prefix = '__mod_probe_${DateTime.now().millisecondsSinceEpoch}_';
  bool stale() =>
      isCancelled() ||
      container.read(currentProfileIdProvider) != startProfileId ||
      container.read(coreStatusProvider) != CoreStatus.connected;
  var injected = false;
  try {
    ModStore.probeNodes = [
      for (var i = 0; i < targets.length; i++)
        {...targets[i].node, 'name': '$prefix$i'},
    ];
    injected = true;
    final applied = await container
        .read(setupActionProvider.notifier)
        .applyProfile(silence: true, force: true);
    if (!applied) {
      if (isMounted()) {
        dialogs.showBanner('延迟测试注入失败', level: BannerLevel.warning);
      }
      return;
    }
    if (stale()) return;
    final url = delayTestUrlOptionById(ModStore.delayTestUrlId).url;
    final timeout = container.read(appSettingProvider).delayTestTimeout;
    final pool = TaskPool(maxConcurrentDelayTests);
    await Future.wait([
      for (var i = 0; i < targets.length; i++)
        pool.run(() async {
          if (stale()) return;
          try {
            final result = await container
                .read(coreHandlerProvider)
                .api
                .testDelay(
                  '$prefix$i',
                  url: url,
                  timeout: timeout,
                  abort: abort,
                );
            final name = targets[i].node['name'].toString();
            ModStore.recordDelay(targets[i].sourceId, name, result.value);
            if (alsoRecordProfileId != null &&
                alsoRecordProfileId != targets[i].sourceId) {
              ModStore.recordDelay(alsoRecordProfileId, name, result.value);
            }
            onResult(targets[i].sourceId, name, result.value);
          } catch (_) {}
        }),
    ]);
  } catch (_) {
    if (isMounted()) {
      dialogs.showBanner('延迟测试注入失败', level: BannerLevel.warning);
    }
  } finally {
    ModStore.probeNodes = const [];
    if (injected &&
        container.read(coreStatusProvider) == CoreStatus.connected) {
      try {
        await container
            .read(setupActionProvider.notifier)
            .applyProfile(silence: true, force: true);
      } catch (_) {}
    }
    ModStore.speedTestRunning = false;
    _nodeProbeRunning = false;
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
  final _collapsed = <int>{};
  final _delays = <String, int>{};
  final _probeAbort = Completer<void>();
  var _probeCancelled = false;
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
    _probeCancelled = true;
    if (!_probeAbort.isCompleted) _probeAbort.complete();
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
    for (final group in groups) {
      if (groups.length > 1 && group.nodes.length > 30) {
        _collapsed.add(group.profile.id);
      }
      for (final node in group.nodes) {
        final name = node['name'].toString();
        final delay =
            ModStore.delayCache['${group.profile.id}|$name']?[0] ??
            ModStore.delayCache['${widget.profile.id}|$name']?[0];
        if (delay != null && delay != 0) {
          _delays[ProfilesAction.includedNodeKey(group.profile.id, name)] =
              delay;
        }
      }
    }
    if (mounted) {
      setState(() => _groups = groups);
      unawaited(_probeDelays(groups));
    }
  }

  Future<void> _probeDelays(
    List<({Profile profile, String label, List<Map<String, dynamic>> nodes})>
    groups,
  ) {
    return _probeNodeDelays(
      targets: [
        for (final group in groups)
          for (final node in group.nodes)
            (sourceId: group.profile.id, node: node),
      ],
      abort: _probeAbort.future,
      isCancelled: () => _probeCancelled,
      isMounted: () => mounted,
      alsoRecordProfileId: widget.profile.id,
      onResult: (sourceId, name, value) {
        _delays[ProfilesAction.includedNodeKey(sourceId, name)] = value;
        if (mounted) setState(() {});
      },
    );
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
      title: '包含额外节点',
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
              description: '先在添加配置里用「只添加节点/订阅」加节点或机场订阅，再回来勾选',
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
                          _groupHeader(context, group),
                          if (_query.isNotEmpty ||
                              !_collapsed.contains(group.profile.id))
                            for (final node in group.nodes)
                              if (_matches(node))
                              DecorationListItem(
                                title: Text(
                                  node['name'].toString(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                subtitle: Text(
                                  _nodeSubtitle(node, [
                                    widget.profile.id,
                                    group.profile.id,
                                  ]),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                trailing: _delayTrailing(
                                  context,
                                  group.profile.id,
                                  node,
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

  Widget _delayTrailing(
    BuildContext context,
    int sourceId,
    Map<String, dynamic> node,
  ) {
    final name = node['name'].toString();
    final delay = _delays[ProfilesAction.includedNodeKey(sourceId, name)];
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (delay != null && delay != 0)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Text(
              delay > 0 ? '$delay ms' : '超时',
              style: TextStyle(
                color: context.colorScheme.delayColor(delay),
              ),
            ),
          ),
        Checkbox(
          value: _picked.contains(
            ProfilesAction.includedNodeKey(sourceId, name),
          ),
          isCircle: true,
          onChanged: (_) => _toggle(sourceId, name),
        ),
      ],
    );
  }

  Widget _groupHeader(
    BuildContext context,
    ({Profile profile, String label, List<Map<String, dynamic>> nodes})
    group,
  ) {
    final visible = [
      for (final node in group.nodes)
        if (_matches(node)) node,
    ];
    final pickedCount = group.nodes
        .where(
          (node) => _picked.contains(
            ProfilesAction.includedNodeKey(
              group.profile.id,
              node['name'].toString(),
            ),
          ),
        )
        .length;
    final allVisiblePicked = visible.every(
      (node) => _picked.contains(
        ProfilesAction.includedNodeKey(
          group.profile.id,
          node['name'].toString(),
        ),
      ),
    );
    final collapsed =
        _query.isEmpty && _collapsed.contains(group.profile.id);
    return Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 4),
      child: Row(
        children: [
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() {
                if (!_collapsed.remove(group.profile.id)) {
                  _collapsed.add(group.profile.id);
                }
              }),
              child: Row(
                children: [
                  GlyphIcon(
                    collapsed
                        ? AppGlyphs.chevronForward
                        : AppGlyphs.chevronDown,
                  ),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      '${group.label}（已勾 $pickedCount/'
                      '${group.nodes.length}）',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.headline.of(context),
                    ),
                  ),
                ],
              ),
            ),
          ),
          TextButton(
            onPressed: () => setState(() {
              for (final node in visible) {
                final key = ProfilesAction.includedNodeKey(
                  group.profile.id,
                  node['name'].toString(),
                );
                if (allVisiblePicked) {
                  _picked.remove(key);
                } else {
                  _picked.add(key);
                }
              }
            }),
            child: Text(allVisiblePicked ? '全不选' : '全选'),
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
