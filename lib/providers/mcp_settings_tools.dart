part of 'mcp.dart';

typedef _SettingPlan = ({
  Future<void> Function() apply,
  Object? echo,
  bool deferred,
});

typedef _OverrideField<M> = ({
  Object? Function(M model) read,
  M Function(M model, Object? value) write,
});

typedef _OverrideAccess<M> = ({
  M Function() readModel,
  Set<String> Function() readKeys,
  void Function(
    M Function(M model) transform,
    Set<String> Function(Set<String> keys) keysTransform,
  )
  update,
});

extension _McpSettingsTools on _McpBackend {
  bool _settingBool(String key, Object? value) {
    if (value is! bool) throw McpToolError('$key 只能是 true 或 false');
    return value;
  }

  int _settingInt(
    String key,
    Object? value, {
    int? min,
    int? max,
    List<int>? options,
  }) {
    final number = value is num && value == value.truncate()
        ? value.toInt()
        : null;
    if (number == null) throw McpToolError('$key 必须是整数');
    if (options != null && !options.contains(number)) {
      throw McpToolError('$key 只能是 ${options.join(' / ')}');
    }
    if ((min != null && number < min) || (max != null && number > max)) {
      throw McpToolError('$key 必须在 $min 到 $max 之间');
    }
    return number;
  }

  String _settingString(String key, Object? value) {
    if (value is! String) throw McpToolError('$key 必须是字符串');
    return value.trim();
  }

  String? _settingNullableString(String key, Object? value) {
    if (value == null) return null;
    final text = _settingString(key, value);
    return text.isEmpty ? null : text;
  }

  List<String> _settingStringList(String key, Object? value) {
    if (value is! List) throw McpToolError('$key 必须是字符串数组');
    return [
      for (final item in value)
        if (item is String && item.trim().isNotEmpty)
          item.trim()
        else
          throw McpToolError('$key 里每一项都必须是非空字符串'),
    ];
  }

  List<int> _settingIntList(
    String key,
    Object? value, {
    required int min,
    required int max,
  }) {
    if (value is! List) throw McpToolError('$key 必须是整数数组');
    return [
      for (final item in value) _settingInt(key, item, min: min, max: max),
    ];
  }

  Map<String, String> _settingStringMap(String key, Object? value) {
    if (value is! Map) throw McpToolError('$key 必须是对象（键值都是字符串）');
    final result = <String, String>{};
    for (final entry in value.entries) {
      final name = '${entry.key}'.trim();
      final item = entry.value;
      final text = switch (item) {
        final String text => text.trim(),
        final List list => [
          for (final part in list) _settingString(key, part),
        ].join(', '),
        _ => throw McpToolError('$key 的值必须是字符串或字符串数组'),
      };
      if (name.isEmpty || text.isEmpty) {
        throw McpToolError('$key 的键和值都不能为空');
      }
      result[name] = text;
    }
    return result;
  }

  T _settingEnum<T extends Enum>(String key, Object? value, List<T> values) {
    final name = _settingString(key, value);
    for (final item in values) {
      if (item.name == name) return item;
    }
    throw McpToolError(
      '$key 只能是 ${values.map((item) => item.name).join(' / ')}',
    );
  }

  String _settingChoice(String key, Object? value, List<String> options) {
    final name = _settingString(key, value);
    if (!options.contains(name)) {
      throw McpToolError('$key 只能是 ${options.join(' / ')}');
    }
    return name;
  }

  _SettingPlan _plan(
    Object? echo,
    Future<void> Function() apply, {
    bool deferred = false,
  }) => (apply: apply, echo: echo, deferred: deferred);

  Future<void> Function() _appApply(
    AppSettingProps Function(AppSettingProps state) update,
  ) => () async {
    _container.read(appSettingProvider.notifier).update(update);
  };

  Future<void> Function() _clashApply(
    PatchClashConfig Function(PatchClashConfig state) update,
  ) => () async {
    _container.read(patchClashConfigProvider.notifier).update(update);
  };

  Future<void> Function() _networkApply(
    NetworkProps Function(NetworkProps state) update,
  ) => () async {
    _container.read(networkSettingProvider.notifier).update(update);
  };

  Future<void> Function() _vpnApply(
    VpnProps Function(VpnProps state) update,
  ) => () async {
    _container.read(vpnSettingProvider.notifier).update(update);
  };

  Future<void> Function() _themeApply(
    ThemeProps Function(ThemeProps state) update,
  ) => () async {
    _container.read(themeSettingProvider.notifier).update(update);
  };

  _SettingPlan _appBoolPlan(
    String key,
    Object? value,
    AppSettingProps Function(AppSettingProps state, bool value) update,
  ) {
    final enabled = _settingBool(key, value);
    return _plan(enabled, _appApply((state) => update(state, enabled)));
  }

  _SettingPlan _clashBoolPlan(
    String key,
    Object? value,
    PatchClashConfig Function(PatchClashConfig state, bool value) update, {
    bool deferred = false,
  }) {
    final enabled = _settingBool(key, value);
    return _plan(
      enabled,
      _clashApply((state) => update(state, enabled)),
      deferred: deferred,
    );
  }

  _SettingPlan _networkBoolPlan(
    String key,
    Object? value,
    NetworkProps Function(NetworkProps state, bool value) update,
  ) {
    final enabled = _settingBool(key, value);
    return _plan(
      enabled,
      _networkApply((state) => update(state, enabled)),
      deferred: true,
    );
  }

  _SettingPlan _vpnBoolPlan(
    String key,
    Object? value,
    VpnProps Function(VpnProps state, bool value) update,
  ) {
    final enabled = _settingBool(key, value);
    return _plan(
      enabled,
      _vpnApply((state) => update(state, enabled)),
      deferred: true,
    );
  }

  _SettingPlan _themeBoolPlan(
    String key,
    Object? value,
    ThemeProps Function(ThemeProps state, bool value) update,
  ) {
    final enabled = _settingBool(key, value);
    return _plan(enabled, _themeApply((state) => update(state, enabled)));
  }

  int _currentProfileIdOrThrow() {
    final profileId = _container.read(currentProfileIdProvider);
    if (profileId == null) throw const McpToolError('没有当前订阅');
    return profileId;
  }

  Future<Map<String, Object?>> _getSettings() async {
    await ModStore.ensureLoaded();
    final app = _container.read(appSettingProvider);
    final clash = _container.read(patchClashConfigProvider);
    final network = _container.read(networkSettingProvider);
    final vpn = _container.read(vpnSettingProvider);
    final theme = _container.read(themeSettingProvider);
    final style = _container.read(proxiesStyleSettingProvider);
    final dav = _container.read(davSettingProvider);
    final profileId = _container.read(currentProfileIdProvider);
    final profile = _container.read(currentProfileProvider);
    return {
      'app': {
        'autoLaunch': app.autoLaunch,
        'silentLaunch': app.silentLaunch,
        'autoRun': app.autoRun,
        'minimizeOnExit': app.minimizeOnExit,
        'showNotificationStopAction': app.showNotificationStopAction,
        'checkCertificate': app.checkCertificate,
        'delayTestTimeout': app.delayTestTimeout,
        'trafficStatistics': app.trafficStatistics,
        'closeConnections': app.closeConnections,
        'onlyStatisticsProxy': app.onlyStatisticsProxy,
        'openLogs': app.openLogs,
        'autoCheckUpdate': app.autoCheckUpdate,
        'updateChannel': app.updateChannel.name,
        'locale': app.locale,
        'restoreStrategy': app.restoreStrategy.name,
      },
      'clash': {
        'allowLan': clash.allowLan,
        'mixedPort': clash.mixedPort,
        'port': clash.port,
        'socksPort': clash.socksPort,
        'redirPort': clash.redirPort,
        'tproxyPort': clash.tproxyPort,
        'findProcessMode': clash.findProcessMode.name,
        'logLevel': clash.logLevel.name,
        'ipv6': clash.ipv6,
        'unifiedDelay': clash.unifiedDelay,
        'tcpConcurrent': clash.tcpConcurrent,
        'testUrl': clash.testUrl,
        'generalOverrideKeys': [
          for (final key in clash.generalOverrideKeys) key.path,
        ],
        'hosts': clash.hosts,
        'globalUa': clash.globalUa,
        'geoAutoUpdate': clash.geoAutoUpdate,
        'geoUpdateInterval': clash.geoUpdateInterval,
        'externalController':
            clash.externalController == ExternalControllerStatus.open,
        'externalControllerCors': clash.externalControllerCors,
        'interfaceNameMode': clash.interfaceNameMode.name,
        'interfaceName': clash.interfaceName,
        'disableKeepAlive': clash.disableKeepAlive,
        'keepAliveIdle': clash.keepAliveIdle,
        'keepAliveInterval': clash.keepAliveInterval,
        'routingMark': clash.routingMark,
      },
      'network': {
        'systemProxy': network.systemProxy,
        'bypassDomain': network.bypassDomain,
        'bypassPrivateRoute': network.bypassPrivateRoute,
        'pacMode': network.pacMode,
        'pacScript': network.pacScript,
        'appendSystemDns': network.appendSystemDns,
      },
      'vpn': {
        'systemProxy': vpn.systemProxy,
        'allowBypass': vpn.allowBypass,
        'ipv6': vpn.ipv6,
        'dnsHijacking': vpn.dnsHijacking,
        'inet4Address': vpn.inet4Address,
        'inet6Address': vpn.inet6Address,
      },
      'theme': {
        'themeMode': theme.themeMode.name,
        'pureBlack': theme.pureBlack,
        'primaryColor': theme.primaryColor,
        'colorStyle': theme.colorStyle.name,
        'floatingNavigationBar': app.floatingNavigationBar,
        'tabAnimation': app.tabAnimation.name,
        'liquidGlass': theme.liquidGlass.name,
        'sidebarBlur': theme.sidebarBlur,
        'filledPrefixIcons': theme.filledPrefixIcons,
        'fontFamily': theme.fontFamily,
        'textScale': {
          'enable': theme.textScale.enable,
          'scale': theme.textScale.scale,
        },
      },
      'proxy': {
        'currentProfile': profile?.realLabel,
        'sortMode': ModStore.resolveSortMode(style.sortType.name).name,
        'autoTestIntervalSeconds': ModStore.autoTestIntervalSeconds(profileId),
        'delayTestUrl': delayTestUrlOptionById(ModStore.delayTestUrlId).id,
        'speedTestSourceId': speedTestSourceById(ModStore.speedTestSourceId).id,
        'speedTestSeconds': ModStore.speedTestSeconds(profileId),
        'smartSelect': ModStore.smartSelect,
        'autoFlagEnabled': ModStore.autoFlagEnabled(profileId),
        'hideTimeoutProxies': style.hideTimeoutProxies,
        'localNodeSortMode': ModStore.localNodeSortMode.name,
      },
      'backup': {
        'webdavConfigured': dav != null,
        'webdavAutoDays': ModStore.webDavAutoBackupDays,
        'backupFileName': dav?.fileName,
      },
    };
  }

  _SettingPlan _portPlan(
    String key,
    Object? value, {
    required bool allowZero,
    required PatchClashConfig Function(PatchClashConfig state, int port)
    update,
  }) {
    final port = _settingInt(key, value, min: 0, max: 65535);
    if (port == 0 && !allowZero) {
      throw McpToolError('$key 不能为 0，界面范围是 1024 到 49151');
    }
    if (port != 0 && (port < 1024 || port > 49151)) {
      throw McpToolError(
        '$key 只能是 ${allowZero ? '0（关）或 ' : ''}1024 到 49151（界面范围）',
      );
    }
    if (port == mcpPort) {
      throw McpToolError('$key 不能用 MCP 服务端口 $mcpPort');
    }
    final clash = _container.read(patchClashConfigProvider);
    final ports = {
      'clash.mixedPort': clash.mixedPort,
      'clash.port': clash.port,
      'clash.socksPort': clash.socksPort,
      'clash.redirPort': clash.redirPort,
      'clash.tproxyPort': clash.tproxyPort,
    };
    final others = [
      for (final entry in ports.entries)
        if (entry.key != key) entry.value,
    ];
    if (port != 0 && others.contains(port)) {
      throw McpToolError('$key 的端口 $port 和其他入站端口冲突');
    }
    return _plan(
      port,
      _clashApply((state) => update(state, port)),
      deferred: true,
    );
  }

  _SettingPlan _generalOverrideBoolPlan(
    String key,
    Object? value,
    GeneralOverrideKey overrideKey,
    PatchClashConfig Function(PatchClashConfig state, bool value) update,
  ) {
    final enabled = _settingBool(key, value);
    return _plan(
      enabled,
      _clashApply(
        (state) => update(state, enabled).copyWith(
          generalOverrideKeys: {...state.generalOverrideKeys, overrideKey},
        ),
      ),
      deferred: true,
    );
  }

  _SettingPlan _themeEnumPlan(
    String key,
    Object? value,
    String jsonKey,
    List<String> options,
  ) {
    final name = _settingChoice(key, value, options);
    return _plan(
      name,
      _themeApply(
        (state) => ThemeProps.fromJson({
          ...state.toJson(),
          'textScale': state.textScale.toJson(),
          jsonKey: name,
        }),
      ),
    );
  }

  _SettingPlan _primaryColorPlan(String key, Object? value) {
    int? color;
    if (value is num) {
      color = _settingInt(key, value, min: 0, max: 0xFFFFFFFF);
    } else if (value is String) {
      final text = value.trim().replaceFirst('#', '');
      final parsed = int.tryParse(text, radix: 16);
      if (parsed == null || (text.length != 6 && text.length != 8)) {
        throw McpToolError('$key 只能是 ARGB 整数或 #RRGGBB / #AARRGGBB，null 恢复默认');
      }
      color = text.length == 6 ? 0xFF000000 | parsed : parsed;
    } else if (value != null) {
      throw McpToolError('$key 只能是 ARGB 整数或 #RRGGBB / #AARRGGBB，null 恢复默认');
    }
    final picked = color;
    return _plan(
      picked,
      _themeApply((state) {
        final colors = [...state.primaryColors];
        if (picked != null && !colors.contains(picked)) colors.add(picked);
        return state.copyWith(primaryColor: picked, primaryColors: colors);
      }),
    );
  }

  _SettingPlan _textScalePlan(String key, Object? value) {
    bool? enable;
    double? scale;
    if (value is bool) {
      enable = value;
    } else if (value is num) {
      enable = true;
      scale = value.toDouble();
    } else if (value is Map) {
      final rawEnable = value['enable'];
      final rawScale = value['scale'];
      if (rawEnable != null) enable = _settingBool('$key.enable', rawEnable);
      if (rawScale is num) scale = rawScale.toDouble();
      if (rawScale != null && rawScale is! num) {
        throw McpToolError('$key.scale 必须是数字');
      }
      if (enable == null && scale == null) {
        throw McpToolError('$key 要带 enable 或 scale');
      }
    } else {
      throw McpToolError('$key 只能是倍数、true/false 或 {enable, scale}');
    }
    if (scale != null && (scale < minTextScale || scale > maxTextScale)) {
      throw McpToolError('$key 必须在 $minTextScale 到 $maxTextScale 之间');
    }
    final nextEnable = enable;
    final nextScale = scale;
    final current = _container.read(themeSettingProvider).textScale;
    return _plan(
      {
        'enable': nextEnable ?? current.enable,
        'scale': nextScale ?? current.scale,
      },
      _themeApply(
        (state) => state.copyWith(
          textScale: state.textScale.copyWith(
            enable: nextEnable ?? state.textScale.enable,
            scale: nextScale ?? state.textScale.scale,
          ),
        ),
      ),
    );
  }

  void _settingConfirm(bool confirm, String what) {
    if (!confirm) {
      throw McpToolError('$what 是危险操作，带上 confirm: true 再执行');
    }
  }

  Future<McpToolOutcome> _setSetting(Map<String, Object?> args) async {
    final key = _arg(args, 'key');
    if (key.isEmpty) throw const McpToolError('key 不能为空');
    if (!args.containsKey('value')) {
      throw const McpToolError('缺少 value（要传的值）');
    }
    await ModStore.ensureLoaded();
    final plan = _settingPlan(key, args['value'], confirm: args['confirm'] == true);
    final result = <String, Object?>{
      'ok': true,
      'key': key,
      'value': plan.echo,
      if (plan.deferred) 'appliedAfterResponse': true,
    };
    if (plan.deferred) {
      return McpToolOutcome(
        result,
        afterResponse: () => _deferred(plan.apply),
      );
    }
    await plan.apply();
    return McpToolOutcome(result);
  }

  _SettingPlan _settingPlan(
    String key,
    Object? value, {
    required bool confirm,
  }) {
    final plan =
        _appSettingPlan(key, value, confirm) ??
        _clashSettingPlan(key, value, confirm) ??
        _clashSettingPlan2(key, value, confirm) ??
        _networkVpnSettingPlan(key, value, confirm) ??
        _themeSettingPlan(key, value, confirm) ??
        _proxySettingPlan(key, value, confirm) ??
        _backupSettingPlan(key, value, confirm);
    if (plan == null) {
      throw McpToolError('没有这个设置项：$key，先用 get_settings 看可写的 key');
    }
    return plan;
  }

  _SettingPlan? _appSettingPlan(String key, Object? value, bool confirm) =>
      switch (key) {
    'app.autoLaunch' => _appBoolPlan(
      key,
      value,
      (state, v) => state.copyWith(autoLaunch: v),
    ),
    'app.silentLaunch' => _appBoolPlan(
      key,
      value,
      (state, v) => state.copyWith(silentLaunch: v),
    ),
    'app.autoRun' => _appBoolPlan(
      key,
      value,
      (state, v) => state.copyWith(autoRun: v),
    ),
    'app.minimizeOnExit' => _appBoolPlan(
      key,
      value,
      (state, v) => state.copyWith(minimizeOnExit: v),
    ),
    'app.showNotificationStopAction' => _appBoolPlan(
      key,
      value,
      (state, v) => state.copyWith(showNotificationStopAction: v),
    ),
    'app.checkCertificate' => () {
      if (value == false) _settingConfirm(confirm, '关闭证书校验');
      return _appBoolPlan(
        key,
        value,
        (state, v) => state.copyWith(checkCertificate: v),
      );
    }(),
    'app.delayTestTimeout' => () {
      final timeout = _settingInt(
        key,
        value,
        options: delayTestTimeoutOptions,
      );
      return _plan(
        timeout,
        _appApply((state) => state.copyWith(delayTestTimeout: timeout)),
      );
    }(),
    'app.trafficStatistics' => _appBoolPlan(
      key,
      value,
      (state, v) => state.copyWith(trafficStatistics: v),
    ),
    'app.closeConnections' => _appBoolPlan(
      key,
      value,
      (state, v) => state.copyWith(closeConnections: v),
    ),
    'app.onlyStatisticsProxy' => _appBoolPlan(
      key,
      value,
      (state, v) => state.copyWith(onlyStatisticsProxy: v),
    ),
    'app.openLogs' => _appBoolPlan(
      key,
      value,
      (state, v) => state.copyWith(openLogs: v),
    ),
    'app.autoCheckUpdate' => _appBoolPlan(
      key,
      value,
      (state, v) => state.copyWith(autoCheckUpdate: v),
    ),
    'app.updateChannel' => () {
      final channel = _settingEnum(key, value, UpdateChannel.values);
      return _plan(
        channel.name,
        _appApply((state) => state.copyWith(updateChannel: channel)),
      );
    }(),
    'app.locale' => () {
      final locale = _settingNullableString(key, value);
      const supported = ['en', 'es', 'fr', 'ja', 'ko', 'ru', 'zh'];
      if (locale != null && !supported.contains(locale)) {
        throw McpToolError('$key 只能是 ${supported.join(' / ')} 或 null（跟随系统）');
      }
      return _plan(
        locale,
        _appApply((state) => state.copyWith(locale: locale)),
      );
    }(),
    'app.restoreStrategy' => () {
      final strategy = _settingEnum(key, value, RestoreStrategy.values);
      return _plan(
        strategy.name,
        _appApply((state) => state.copyWith(restoreStrategy: strategy)),
      );
    }(),
    'app.floatingNavigationBar' || 'theme.floatingNavigationBar' =>
      _appBoolPlan(
        key,
        value,
        (state, v) => state.copyWith(floatingNavigationBar: v),
      ),
    'app.tabAnimation' || 'theme.tabAnimation' => () {
      final animation = _settingEnum(key, value, TabAnimation.values);
      return _plan(
        animation.name,
        _appApply((state) => state.copyWith(tabAnimation: animation)),
      );
    }(),
    _ => null,
  };
}
