import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/mcp_api.dart';
import 'package:fl_clash/common/rulekit_api.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/mcp.dart';
import 'package:fl_clash/providers/mitm.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/providers/rulekit.dart';
import 'package:fl_clash/views/config/on_demand.dart';
import 'package:fl_clash/views/config/override.dart';
import 'package:fl_clash/views/config/user_agents.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

part 'general/overrides.dart';
part 'general/port_form.dart';

class UaItem extends ConsumerWidget {
  const UaItem({super.key});

  @override
  Widget build(BuildContext context, ref) {
    final appLocalizations = context.appLocalizations;
    final globalUa = ref.watch(
      patchClashConfigProvider.select((state) => state.globalUa),
    );
    return ListItem.open(
      title: Text(appLocalizations.userAgent),
      subtitle: Text(globalUa ?? appLocalizations.defaultText),
      widget: const UserAgentsView(),
    );
  }
}

class DelayTestTimeoutItem extends ConsumerWidget {
  const DelayTestTimeoutItem({super.key});

  @override
  Widget build(BuildContext context, ref) {
    return ConfigOptionsItem<int>(
      title: (l) => l.delayTestTimeout,
      options: delayTestTimeoutOptions,
      textBuilder: (value) => '$value ms',
      selector: appSettingProvider.select((state) => state.delayTestTimeout),
      onChanged: (ref, value) => ref
          .read(appSettingProvider.notifier)
          .update((state) => state.copyWith(delayTestTimeout: value)),
    );
  }
}

class FindProcessItem extends ConsumerWidget {
  const FindProcessItem({super.key});

  @override
  Widget build(BuildContext context, ref) {
    final forced = ref.watch(
      appSettingProvider.select((state) => state.trafficStatistics),
    );
    return ConfigToggleItem(
      title: (l) => l.alwaysFindProcess,
      enabled: !forced,
      selector: patchClashConfigProvider.select(
        (state) => forced || state.findProcessMode == FindProcessMode.always,
      ),
      onChanged: (ref, value) => ref
          .read(patchClashConfigProvider.notifier)
          .update(
            (state) => state.copyWith(
              findProcessMode: value
                  ? FindProcessMode.always
                  : FindProcessMode.strict,
            ),
          ),
    );
  }
}

class PortItem extends ConsumerWidget {
  const PortItem({super.key});

  Future<void> handleShowPortForm(BuildContext context) async {
    await showFormSheet<void>(
      context: context,
      builder: (_) => const _PortForm(),
    );
  }

  @override
  Widget build(BuildContext context, ref) {
    final appLocalizations = context.appLocalizations;
    final mixedPort = ref.watch(
      patchClashConfigProvider.select((state) => state.mixedPort),
    );
    return ListItem(
      title: Text(appLocalizations.port),
      subtitle: Text('$mixedPort'),
      onTap: () {
        handleShowPortForm(context);
      },
    );
  }
}

class HostsItem extends ConsumerWidget {
  const HostsItem({super.key});

  @override
  Widget build(BuildContext context, ref) {
    final appLocalizations = context.appLocalizations;
    final hosts = ref.watch(
      patchClashConfigProvider.select((state) => state.hosts),
    );
    final taken =
        ref.watch(mitmTakeoverProvider).value?.hosts ??
        const <String, String>{};
    return ListItem.open(
      title: const Text('Hosts'),
      subtitle: Text(
        hosts.isEmpty
            ? appLocalizations.none
            : appLocalizations.itemsCount(hosts.length),
      ),
      widget: MapEditView(
        title: 'Hosts',
        entries: hosts,
        keyMaxLength: TextInputLimits.domain,
        valueMaxLength: TextInputLimits.hostValue,
        titleBuilder: (item) => Text(item.key),
        subtitleBuilder: (item) => Text(
          [
            item.value,
            if (taken[item.key] case final module?)
              appLocalizations.mitmChangeReplacedBy(module),
          ].join('\n'),
        ),
      ),
      onChanged: (value) {
        if (value is! Map<String, String>) {
          return;
        }
        ref
            .read(patchClashConfigProvider.notifier)
            .update((state) => state.copyWith(hosts: value));
      },
    );
  }
}

class AuthenticationItem extends ConsumerWidget {
  const AuthenticationItem({super.key});

  @override
  Widget build(BuildContext context, ref) {
    return ConfigToggleItem(
      title: (l) => l.authentication,
      selector: networkSettingProvider.select(
        (state) => state.authentication.enable,
      ),
      onChanged: (ref, value) =>
          ref.read(networkSettingProvider.notifier).update((state) {
            var authentication = state.authentication.copyWith(enable: value);
            if (value && authentication.username.isEmpty) {
              authentication = authentication.copyWith(
                username: generateRandomSecret(8),
                password: generateRandomSecret(16),
              );
            }
            return state.copyWith(authentication: authentication);
          }),
    );
  }
}

class AuthenticationAccountItem extends ConsumerWidget {
  const AuthenticationAccountItem({super.key});

  @override
  Widget build(BuildContext context, ref) {
    return ConfigTextItem(
      title: (l) => l.account,
      maxLength: TextInputLimits.userName,
      keyboardType: TextInputType.url,
      selector: networkSettingProvider.select(
        (state) => state.authentication.username,
      ),
      // mihomo and the Dart proxy string both split user:pass on the first
      // colon, so a colon in the username breaks authentication.
      normalize: (value) => value.trim().replaceAll(':', ''),
      onChanged: (ref, value) => ref
          .read(networkSettingProvider.notifier)
          .update((state) => state.copyWith.authentication(username: value)),
    );
  }
}

class AuthenticationPasswordItem extends ConsumerWidget {
  const AuthenticationPasswordItem({super.key});

  @override
  Widget build(BuildContext context, ref) {
    return ConfigTextItem(
      title: (l) => l.password,
      maxLength: TextInputLimits.password,
      keyboardType: TextInputType.url,
      selector: networkSettingProvider.select(
        (state) => state.authentication.password,
      ),
      normalize: (value) => value.trim(),
      onChanged: (ref, value) => ref
          .read(networkSettingProvider.notifier)
          .update((state) => state.copyWith.authentication(password: value)),
    );
  }
}

class ExternalControllerSecretItem extends ConsumerWidget {
  const ExternalControllerSecretItem({super.key});

  @override
  Widget build(BuildContext context, ref) {
    return ConfigTextItem(
      title: (l) => l.externalControllerSecret,
      maxLength: TextInputLimits.password,
      keyboardType: TextInputType.url,
      selector: patchClashConfigProvider.select((state) => state.secret),
      normalize: (value) => value.trim(),
      onChanged: (ref, value) => ref
          .read(patchClashConfigProvider.notifier)
          .update((state) => state.copyWith(secret: value)),
    );
  }
}

ConfigToggleItem _clashToggle({
  required ConfigLabel title,
  required bool Function(PatchClashConfig state) select,
  required PatchClashConfig Function(PatchClashConfig state, bool value) update,
}) {
  return ConfigToggleItem(
    title: title,
    selector: patchClashConfigProvider.select(select),
    onChanged: (ref, value) => ref
        .read(patchClashConfigProvider.notifier)
        .update((state) => update(state, value)),
  );
}

ConfigToggleItem _appSettingToggle({
  required ConfigLabel title,
  required bool Function(AppSettingProps state) select,
  required AppSettingProps Function(AppSettingProps state, bool value) update,
}) {
  return ConfigToggleItem(
    title: title,
    selector: appSettingProvider.select(select),
    onChanged: (ref, value) => ref
        .read(appSettingProvider.notifier)
        .update((state) => update(state, value)),
  );
}

/// Rows expanded inside one section item form one continuous card: square
/// joins between them, rounded only where the outer item itself ends.
Widget _groupedRows(BuildContext context, List<Widget> rows) {
  final outer = ItemPositionProvider.of(context)?.position;
  return Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (var i = 0; i < rows.length; i++)
        ItemPositionProvider(
          position: switch ((
            i == 0 &&
                (outer == ItemPosition.start ||
                    outer == ItemPosition.startAndEnd),
            i == rows.length - 1 &&
                (outer == ItemPosition.end ||
                    outer == ItemPosition.startAndEnd),
          )) {
            (true, true) => ItemPosition.startAndEnd,
            (true, false) => ItemPosition.start,
            (false, true) => ItemPosition.end,
            _ => ItemPosition.middle,
          },
          child: rows[i],
        ),
    ],
  );
}

/// RuleKit extension local API switch + token (tap to copy).
class RuleKitItems extends ConsumerStatefulWidget {
  const RuleKitItems({super.key});

  @override
  ConsumerState<RuleKitItems> createState() => _RuleKitItemsState();
}

class _RuleKitItemsState extends ConsumerState<RuleKitItems> {
  @override
  Widget build(BuildContext context) {
    final enabled = ModStore.ruleKitEnabled;
    final token = ModStore.ruleKitToken;
    return _groupedRows(context, [
      ListItem.toggle(
        title: const Text('RuleKit 接口'),
        subtitle: const Text('127.0.0.1:$ruleKitPort，仅本机'),
        value: enabled,
        onChanged: (value) async {
          final container = ProviderScope.containerOf(context, listen: false);
          await ModStore.setRuleKitEnabled(value);
          final error = await RuleKitService.sync(container);
          if (error != null) {
            dialogs.showBanner(error, level: BannerLevel.error);
          }
          if (mounted) setState(() {});
        },
      ),
      if (enabled && token.isNotEmpty)
        ListItem(
          title: const Text('RuleKit 令牌'),
          subtitle: Text(token),
          onTap: () async {
            await Clipboard.setData(ClipboardData(text: token));
            dialogs.showBanner('RuleKit 令牌已复制');
          },
        ),
    ]);
  }
}

/// MCP service switch, bind scope, address and token (tap to copy).
class McpItems extends ConsumerStatefulWidget {
  const McpItems({super.key});

  @override
  ConsumerState<McpItems> createState() => _McpItemsState();
}

class _McpItemsState extends ConsumerState<McpItems> {
  List<String> _addresses = const [];

  @override
  void initState() {
    super.initState();
    McpService.lanAddresses().then((addresses) {
      if (mounted) setState(() => _addresses = addresses);
    });
  }

  Future<void> _sync() async {
    final container = ProviderScope.containerOf(context, listen: false);
    final error = await McpService.sync(container);
    if (error != null) {
      dialogs.showBanner(error, level: BannerLevel.error);
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final enabled = ModStore.mcpEnabled;
    final lan = ModStore.mcpLan;
    final https = ModStore.mcpHttps;
    final httpsUrl = McpService.https?.url ?? '';
    final token = ModStore.mcpToken;
    final host = lan && _addresses.isNotEmpty ? _addresses.first : '127.0.0.1';
    final url = 'http://$host:$mcpPort/mcp';
    return _groupedRows(context, [
      ListItem.toggle(
        title: const Text('MCP 服务'),
        subtitle: Text(lan ? '端口 $mcpPort，局域网可连' : '127.0.0.1:$mcpPort，仅本机'),
        value: enabled,
        onChanged: (value) async {
          await ModStore.setMcpEnabled(value);
          await _sync();
        },
      ),
      if (enabled) ...[
        ListItem.toggle(
          title: const Text('MCP 局域网接入'),
          subtitle: const Text('关=仅本机，开=局域网/Tailscale'),
          value: lan,
          onChanged: (value) async {
            await ModStore.setMcpLan(value);
            await _sync();
          },
        ),
        ListItem.toggle(
          title: const Text('MCP HTTPS 接入'),
          subtitle: const Text('Tailscale 证书，443 端口'),
          value: https,
          onChanged: (value) async {
            await ModStore.setMcpHttps(value);
            await _sync();
          },
        ),
        if (https)
          ListItem(
            title: const Text('MCP HTTPS 地址'),
            subtitle: Text(
              httpsUrl.isEmpty ? '等 Tailscale 连上后显示' : httpsUrl,
            ),
            onTap: httpsUrl.isEmpty
                ? null
                : () async {
                    await Clipboard.setData(ClipboardData(text: httpsUrl));
                    dialogs.showBanner('MCP HTTPS 地址已复制');
                  },
          ),
        ListItem(
          title: const Text('MCP 地址'),
          subtitle: Text(url),
          onTap: () async {
            await Clipboard.setData(ClipboardData(text: url));
            dialogs.showBanner('MCP 地址已复制');
          },
        ),
        if (token.isNotEmpty)
          ListItem(
            title: const Text('MCP 令牌'),
            subtitle: Text(token),
            onTap: () async {
              await Clipboard.setData(ClipboardData(text: token));
              dialogs.showBanner('MCP 令牌已复制');
            },
          ),
      ],
    ]);
  }
}

class GeneralView extends ConsumerWidget {
  const GeneralView({super.key});

  List<Widget> _startupItems(AppLocalizations appLocalizations) {
    return [
      if (system.isDesktop || system.isAndroid)
        _appSettingToggle(
          title: (l) => l.autoLaunch,
          select: (state) => state.autoLaunch,
          update: (state, value) => state.copyWith(autoLaunch: value),
        ),
      if (system.isDesktop)
        _appSettingToggle(
          title: (l) => l.silentLaunch,
          select: (state) => state.silentLaunch,
          update: (state, value) => state.copyWith(silentLaunch: value),
        ),
      _appSettingToggle(
        title: (l) => l.autoRun,
        select: (state) => state.autoRun,
        update: (state, value) => state.copyWith(autoRun: value),
      ),
      ListItem.open(
        title: Text(appLocalizations.onDemand),
        widget: const OnDemandView(),
      ),
      _appSettingToggle(
        title: (l) => l.minimizeOnExit,
        select: (state) => state.minimizeOnExit,
        update: (state, value) => state.copyWith(minimizeOnExit: value),
      ),
      if (system.isAndroid) ...[
        _appSettingToggle(
          title: (l) => l.exclude,
          select: (state) => state.hidden,
          update: (state, value) => state.copyWith(hidden: value),
        ),
        _appSettingToggle(
          title: (l) => l.showNotificationStopAction,
          select: (state) => state.showNotificationStopAction,
          update: (state, value) =>
              state.copyWith(showNotificationStopAction: value),
        ),
      ],
    ];
  }

  List<Widget> _inboundItems({
    required bool authentication,
    required bool externalController,
  }) {
    return [
      const PortItem(),
      _clashToggle(
        title: (l) => l.allowLan,
        select: (state) => state.allowLan,
        update: (state, value) => state.copyWith(allowLan: value),
      ),
      _clashToggle(
        title: (l) => l.externalController,
        select: (state) =>
            state.externalController == ExternalControllerStatus.open,
        update: (state, value) => state
            .copyWith(
              externalController: value
                  ? ExternalControllerStatus.open
                  : ExternalControllerStatus.close,
            )
            .ensureControllerSecret(),
      ),
      if (externalController) ...[
        const ExternalControllerSecretItem(),
        _clashToggle(
          title: (l) => l.externalControllerCors,
          select: (state) => state.externalControllerCors,
          update: (state, value) =>
              state.copyWith(externalControllerCors: value),
        ),
      ],
      const AuthenticationItem(),
      if (authentication) ...const [
        AuthenticationAccountItem(),
        AuthenticationPasswordItem(),
      ],
      const RuleKitItems(),
      const McpItems(),
    ];
  }

  List<Widget> _connectionItems() {
    return [
      const DelayTestTimeoutItem(),
      _appSettingToggle(
        title: (l) => l.trafficUsage,
        select: (state) => state.trafficStatistics,
        update: (state, value) => state.copyWith(trafficStatistics: value),
      ),
      const FindProcessItem(),
      _appSettingToggle(
        title: (l) => l.autoCloseConnections,
        select: (state) => state.closeConnections,
        update: (state, value) => state.copyWith(closeConnections: value),
      ),
      _appSettingToggle(
        title: (l) => l.onlyStatisticsProxy,
        select: (state) => state.onlyStatisticsProxy,
        update: (state, value) => state.copyWith(onlyStatisticsProxy: value),
      ),
    ];
  }

  List<Widget> _requestItems() {
    return [
      const UaItem(),
      _appSettingToggle(
        title: (l) => l.checkCertificate,
        select: (state) => state.checkCertificate,
        update: (state, value) => state.copyWith(checkCertificate: value),
      ),
    ];
  }

  List<Widget> _coreItems() {
    return [
      const HostsItem(key: ValueKey(#hosts)),
      ConfigToggleItem(
        key: const ValueKey(#appendSystemDns),
        title: (l) => l.appendSystemDns,
        selector: networkSettingProvider.select(
          (state) => state.appendSystemDns,
        ),
        onChanged: (ref, value) => ref
            .read(networkSettingProvider.notifier)
            .update((state) => state.copyWith(appendSystemDns: value)),
      ),
    ];
  }

  List<Widget> _logItems() {
    return [
      _appSettingToggle(
        title: (l) => l.logcat,
        select: (state) => state.openLogs,
        update: (state, value) => state.copyWith(openLogs: value),
      ),
    ];
  }

  @override
  Widget build(BuildContext context, ref) {
    final appLocalizations = context.appLocalizations;
    final authentication = ref.watch(
      networkSettingProvider.select((state) => state.authentication.enable),
    );
    final externalController = ref.watch(
      patchClashConfigProvider.select(
        (state) => state.externalController == ExternalControllerStatus.open,
      ),
    );
    return BaseScaffold(
      title: appLocalizations.general,
      body: SectionsView(
        children: [
          generateSection(
            title: appLocalizations.startupAndBackground,
            items: _startupItems(appLocalizations),
            footer: appLocalizations.autoRunDesc,
          ),
          generateSection(
            title: appLocalizations.requests,
            items: _requestItems(),
            footer: appLocalizations.checkCertificateDesc,
          ),
          generateSection(
            title: appLocalizations.inbound,
            items: _inboundItems(
              authentication: authentication,
              externalController: externalController,
            ),
            footer: [
              appLocalizations.externalControllerDesc,
              if (externalController)
                appLocalizations.externalControllerCorsDesc,
            ].join('\n'),
          ),
          generateSection(
            title: appLocalizations.connection,
            items: _connectionItems(),
          ),
          OverrideSection(
            title: appLocalizations.core,
            spec: _generalOverrideSpec,
            items: _coreItems(),
          ),
          generateSection(
            title: appLocalizations.logsAndDiagnostics,
            items: _logItems(),
            footer: appLocalizations.logcatDesc,
            last: true,
          ),
        ],
      ),
    );
  }
}
