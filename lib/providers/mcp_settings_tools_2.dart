part of 'mcp.dart';

extension _McpSettingsTools2 on _McpBackend {
  _SettingPlan? _clashSettingPlan(String key, Object? value, bool confirm) =>
      switch (key) {
    'clash.allowLan' => () {
      if (value == true) _settingConfirm(confirm, '开启局域网共享（allowLan）');
      return _clashBoolPlan(
        key,
        value,
        (state, v) => state.copyWith(allowLan: v),
        deferred: true,
      );
    }(),
    'clash.mixedPort' => _portPlan(
      key,
      value,
      allowZero: false,
      update: (state, port) => state.copyWith(mixedPort: port),
    ),
    'clash.port' => _portPlan(
      key,
      value,
      allowZero: true,
      update: (state, port) => state.copyWith(port: port),
    ),
    'clash.socksPort' => _portPlan(
      key,
      value,
      allowZero: true,
      update: (state, port) => state.copyWith(socksPort: port),
    ),
    'clash.redirPort' => _portPlan(
      key,
      value,
      allowZero: true,
      update: (state, port) => state.copyWith(redirPort: port),
    ),
    'clash.tproxyPort' => _portPlan(
      key,
      value,
      allowZero: true,
      update: (state, port) => state.copyWith(tproxyPort: port),
    ),
    'clash.findProcessMode' => () {
      final mode = value is bool
          ? (value ? FindProcessMode.always : FindProcessMode.strict)
          : _settingEnum(key, value, FindProcessMode.values);
      return _plan(
        mode.name,
        _clashApply((state) => state.copyWith(findProcessMode: mode)),
      );
    }(),
    'clash.logLevel' => () {
      final level = _settingEnum(key, value, LogLevel.values);
      return _plan(
        level.name,
        _clashApply((state) => state.copyWith(logLevel: level)),
      );
    }(),
    'clash.ipv6' => _generalOverrideBoolPlan(
      key,
      value,
      GeneralOverrideKey.ipv6,
      (state, v) => state.copyWith(ipv6: v),
    ),
    'clash.unifiedDelay' => _generalOverrideBoolPlan(
      key,
      value,
      GeneralOverrideKey.unifiedDelay,
      (state, v) => state.copyWith(unifiedDelay: v),
    ),
    'clash.tcpConcurrent' => _generalOverrideBoolPlan(
      key,
      value,
      GeneralOverrideKey.tcpConcurrent,
      (state, v) => state.copyWith(tcpConcurrent: v),
    ),
    'clash.testUrl' => () {
      final url = _settingString(key, value);
      if (!url.isUrl) throw McpToolError('$key 不是有效的链接');
      return _plan(
        url,
        _clashApply(
          (state) => state.copyWith(
            testUrl: url,
            generalOverrideKeys: {
              ...state.generalOverrideKeys,
              GeneralOverrideKey.testUrl,
            },
          ),
        ),
        deferred: true,
      );
    }(),
    'clash.hosts' => () {
      final hosts = _settingStringMap(key, value);
      return _plan(
        hosts,
        _clashApply((state) => state.copyWith(hosts: hosts)),
        deferred: true,
      );
    }(),
    'clash.globalUa' => () {
      final ua = _settingNullableString(key, value);
      if (ua != null && (ua.length > 512 || ua.contains(RegExp(r'[\r\n]')))) {
        throw McpToolError('$key 最长 512 字且只能单行');
      }
      return _plan(
        ua,
        _clashApply((state) => state.copyWith(globalUa: ua)),
        deferred: true,
      );
    }(),
    _ => null,
  };

  _SettingPlan? _clashSettingPlan2(String key, Object? value, bool confirm) =>
      switch (key) {
    'clash.geoAutoUpdate' => _clashBoolPlan(
      key,
      value,
      (state, v) => state.copyWith(geoAutoUpdate: v),
    ),
    'clash.geoUpdateInterval' => () {
      final interval = _settingInt(key, value, min: 1, max: 8760);
      return _plan(
        interval,
        _clashApply((state) => state.copyWith(geoUpdateInterval: interval)),
      );
    }(),
    'clash.externalController' => () {
      final enabled = switch (value) {
        final bool v => v,
        'open' => true,
        'close' => false,
        _ => throw McpToolError('$key 只能是 true/false 或 open/close'),
      };
      if (enabled) _settingConfirm(confirm, '开启外部控制器');
      return _plan(
        enabled,
        _clashApply(
          (state) => state
              .copyWith(
                externalController: enabled
                    ? ExternalControllerStatus.open
                    : ExternalControllerStatus.close,
              )
              .ensureControllerSecret(),
        ),
        deferred: true,
      );
    }(),
    'clash.externalControllerCors' => _clashBoolPlan(
      key,
      value,
      (state, v) => state.copyWith(externalControllerCors: v),
      deferred: true,
    ),
    'clash.interfaceNameMode' => () {
      final mode = _settingEnum(key, value, InterfaceNameMode.values);
      return _plan(
        mode.name,
        _clashApply((state) => state.copyWith(interfaceNameMode: mode)),
        deferred: true,
      );
    }(),
    'clash.interfaceName' => () {
      final name = _settingString(key, value);
      return _plan(
        name,
        _clashApply((state) => state.copyWith(interfaceName: name)),
        deferred: true,
      );
    }(),
    'clash.disableKeepAlive' => _clashBoolPlan(
      key,
      value,
      (state, v) => state.copyWith(disableKeepAlive: v),
      deferred: true,
    ),
    'clash.keepAliveIdle' => () {
      final seconds = _settingInt(key, value, min: 0, max: 0xFFFFFFFF);
      return _plan(
        seconds,
        _clashApply((state) => state.copyWith(keepAliveIdle: seconds)),
        deferred: true,
      );
    }(),
    'clash.keepAliveInterval' => () {
      final seconds = _settingInt(key, value, min: 0, max: 0xFFFFFFFF);
      return _plan(
        seconds,
        _clashApply((state) => state.copyWith(keepAliveInterval: seconds)),
        deferred: true,
      );
    }(),
    'clash.routingMark' => () {
      final mark = _settingInt(key, value, min: 0, max: 0xFFFFFFFF);
      return _plan(
        mark,
        _clashApply((state) => state.copyWith(routingMark: mark)),
        deferred: true,
      );
    }(),
    'clash.appendSystemDns' || 'network.appendSystemDns' => _networkBoolPlan(
      key,
      value,
      (state, v) => state.copyWith(appendSystemDns: v),
    ),
    _ => null,
  };

  _SettingPlan? _networkVpnSettingPlan(String key, Object? value, bool confirm) =>
      switch (key) {
    'network.systemProxy' => _networkBoolPlan(
      key,
      value,
      (state, v) => state.copyWith(systemProxy: v),
    ),
    'network.bypassDomain' => () {
      final domains = _settingStringList(key, value);
      return _plan(
        domains,
        _networkApply((state) => state.copyWith(bypassDomain: domains)),
        deferred: true,
      );
    }(),
    'network.bypassPrivateRoute' => _networkBoolPlan(
      key,
      value,
      (state, v) => state.copyWith(bypassPrivateRoute: v),
    ),
    'network.pacMode' => _networkBoolPlan(
      key,
      value,
      (state, v) => state.copyWith(pacMode: v),
    ),
    'network.pacScript' => () {
      final script = _settingString(key, value);
      if (script.isNotEmpty && script != defaultPacScript) {
        _settingConfirm(confirm, '写入 PAC 脚本');
      }
      final effective = script.isEmpty ? defaultPacScript : script;
      return _plan(
        effective,
        _networkApply((state) => state.copyWith(pacScript: effective)),
        deferred: true,
      );
    }(),
    'vpn.systemProxy' => _vpnBoolPlan(
      key,
      value,
      (state, v) => state.copyWith(systemProxy: v),
    ),
    'vpn.allowBypass' => _vpnBoolPlan(
      key,
      value,
      (state, v) => state.copyWith(allowBypass: v),
    ),
    'vpn.ipv6' => _vpnBoolPlan(
      key,
      value,
      (state, v) => state.copyWith(ipv6: v),
    ),
    'vpn.dnsHijacking' => _vpnBoolPlan(
      key,
      value,
      (state, v) => state.copyWith(dnsHijacking: v),
    ),
    'vpn.inet4Address' => _vpnAddressPlan(key, value, ipv6: false),
    'vpn.inet6Address' => _vpnAddressPlan(key, value, ipv6: true),
    _ => null,
  };

  _SettingPlan? _themeSettingPlan(String key, Object? value, bool confirm) =>
      switch (key) {
    'theme.themeMode' => _themeEnumPlan(key, value, 'themeMode', const [
      'system',
      'light',
      'dark',
    ]),
    'theme.pureBlack' => _themeBoolPlan(
      key,
      value,
      (state, v) => state.copyWith(pureBlack: v),
    ),
    'theme.primaryColor' => _primaryColorPlan(key, value),
    'theme.colorStyle' => _themeEnumPlan(key, value, 'colorStyle', const [
      'vivid',
      'tinted',
      'soft',
      'monochrome',
    ]),
    'theme.liquidGlass' => () {
      final mode = _settingEnum(key, value, LiquidGlassMode.values);
      return _plan(
        mode.name,
        _themeApply((state) => state.copyWith(liquidGlass: mode)),
      );
    }(),
    'theme.sidebarBlur' => _themeBoolPlan(
      key,
      value,
      (state, v) => state.copyWith(sidebarBlur: v),
    ),
    'theme.filledPrefixIcons' => _themeBoolPlan(
      key,
      value,
      (state, v) => state.copyWith(filledPrefixIcons: v),
    ),
    'theme.fontFamily' => () {
      final family = _settingNullableString(key, value);
      return _plan(
        family,
        _themeApply((state) => state.copyWith(fontFamily: family)),
      );
    }(),
    'theme.textScale' => _textScalePlan(key, value),
    _ => null,
  };

  _SettingPlan? _proxySettingPlan(String key, Object? value, bool confirm) =>
      switch (key) {
    'proxy.sortMode' => () {
      final mode = _settingEnum(key, value, ModSortMode.values);
      return _plan(mode.name, () async {
        await ModStore.setSortMode(mode);
        _container.read(smartSortVersionProvider.notifier).bump();
        _container
            .read(proxiesStyleSettingProvider.notifier)
            .update(
              (state) => state.copyWith(
                sortType: switch (mode) {
                  ModSortMode.delay => ProxiesSortType.delay,
                  ModSortMode.name => ProxiesSortType.name,
                  _ => ProxiesSortType.none,
                },
              ),
            );
        _container.read(proxiesActionProvider.notifier).updateGroupsDebounce();
      });
    }(),
    'proxy.autoTestIntervalSeconds' => () {
      final seconds = _settingInt(
        key,
        value,
        options: const [0, 30, 60, 300, 600, 1800],
      );
      final profileId = _currentProfileIdOrThrow();
      return _plan(seconds, () async {
        await ModStore.setAutoTestIntervalSeconds(profileId, seconds);
        _container.read(autoTestIntervalVersionProvider.notifier).bump();
      });
    }(),
    'proxy.delayTestUrl' => () {
      final text = _settingString(key, value);
      final option = delayTestUrlOptions
          .where((item) => item.id == text || item.url == text)
          .firstOrNull;
      if (option == null) {
        throw McpToolError(
          '$key 只能是 ${delayTestUrlOptions.map((item) => item.id).join(' / ')}'
          '（自定义链接用 clash.testUrl）',
        );
      }
      return _plan(option.id, () async {
        await _container
            .read(proxiesActionProvider.notifier)
            .setDelayTestUrl(option);
        _container.read(delayTestUrlVersionProvider.notifier).bump();
      }, deferred: true);
    }(),
    'proxy.speedTestSourceId' => () {
      final id = _settingChoice(key, value, [
        for (final source in speedTestSources) source.id,
      ]);
      return _plan(id, () async {
        await ModStore.setSpeedTestSourceId(id);
        _container.read(speedTestSourceVersionProvider.notifier).bump();
      });
    }(),
    'proxy.speedTestSeconds' => () {
      final seconds = _settingInt(
        key,
        value,
        options: speedTestDurationOptions,
      );
      final profileId = _currentProfileIdOrThrow();
      return _plan(seconds, () async {
        await ModStore.setSpeedTestSeconds(profileId, seconds);
        _container.read(speedTestDurationVersionProvider.notifier).bump();
      });
    }(),
    'proxy.smartSelect' => () {
      final enabled = _settingBool(key, value);
      return _plan(enabled, () async {
        await _container
            .read(proxiesActionProvider.notifier)
            .setSmartSelect(enabled);
        _container.read(smartSelectVersionProvider.notifier).bump();
      }, deferred: true);
    }(),
    'proxy.autoFlagEnabled' => () {
      final enabled = _settingBool(key, value);
      final profileId = _currentProfileIdOrThrow();
      return _plan(enabled, () async {
        await ModStore.setAutoFlagEnabled(profileId, enabled);
        _container.read(proxyFlagsVersionProvider.notifier).bump();
      });
    }(),
    'proxy.hideTimeoutProxies' => () {
      final enabled = _settingBool(key, value);
      return _plan(enabled, () async {
        _container
            .read(proxiesStyleSettingProvider.notifier)
            .update((state) => state.copyWith(hideTimeoutProxies: enabled));
      });
    }(),
    'proxy.localNodeSortMode' => () {
      final mode = _settingEnum(key, value, LocalNodeSortMode.values);
      return _plan(mode.name, () => ModStore.setLocalNodeSortMode(mode));
    }(),
    _ => null,
  };

  _SettingPlan? _backupSettingPlan(String key, Object? value, bool confirm) =>
      switch (key) {
    'backup.webdavAutoDays' => () {
      final days = _settingInt(key, value, options: const [0, 1, 7]);
      return _plan(
        days,
        () => _container.read(webdavAutoDaysProvider.notifier).set(days),
      );
    }(),
    'backup.backupFileName' => () {
      if (_container.read(davSettingProvider) == null) {
        throw const McpToolError('WebDAV 没配置，先在备份设置里填');
      }
      final name = _settingString(key, value);
      if (name.isEmpty ||
          name == '.' ||
          name == '..' ||
          name.length > 255 ||
          name.contains(RegExp(r'[/\\]'))) {
        throw McpToolError('$key 不能为空、不能是 . 或 ..、不能带路径分隔符、最长 255 字');
      }
      return _plan(name, () async {
        _container
            .read(davSettingProvider.notifier)
            .update((state) => state?.copyWith(fileName: name));
      });
    }(),
    _ => null,
  };

  _SettingPlan _vpnAddressPlan(
    String key,
    Object? value, {
    required bool ipv6,
  }) {
    final address = _settingString(key, value);
    final error = vpnAddressError(address, ipv6: ipv6);
    if (error != null) {
      throw McpToolError(
        error == VpnAddressError.noRoom
            ? '$key 的网段太小，容不下网关地址'
            : '$key 不是有效的 ${ipv6 ? 'IPv6' : 'IPv4'} CIDR 地址（空字符串恢复默认）',
      );
    }
    return _plan(
      address,
      _vpnApply(
        (state) => ipv6
            ? state.copyWith(inet6Address: address)
            : state.copyWith(inet4Address: address),
      ),
      deferred: true,
    );
  }

  _OverrideField<M> _boolField<M>(
    String label,
    bool Function(M model) read,
    M Function(M model, bool value) write,
  ) => (
    read: read,
    write: (model, value) => write(model, _settingBool(label, value)),
  );

  _OverrideField<M> _intField<M>(
    String label,
    int Function(M model) read,
    M Function(M model, int value) write, {
    int min = 0,
    int max = 0x7FFFFFFF,
  }) => (
    read: read,
    write: (model, value) =>
        write(model, _settingInt(label, value, min: min, max: max)),
  );

  _OverrideField<M> _stringField<M>(
    String label,
    String Function(M model) read,
    M Function(M model, String value) write, {
    bool nonEmpty = false,
  }) => (
    read: read,
    write: (model, value) {
      final text = _settingString(label, value);
      if (nonEmpty && text.isEmpty) throw McpToolError('$label 不能为空');
      return write(model, text);
    },
  );

  _OverrideField<M> _stringListField<M>(
    String label,
    List<String> Function(M model) read,
    M Function(M model, List<String> value) write, {
    bool cidr = false,
  }) => (
    read: read,
    write: (model, value) {
      final list = _settingStringList(label, value);
      if (cidr) {
        for (final item in list) {
          if (!isCidr(item)) throw McpToolError('$label 里有不是 CIDR 的：$item');
        }
      }
      return write(model, list);
    },
  );

  _OverrideField<M> _intListField<M>(
    String label,
    List<int> Function(M model) read,
    M Function(M model, List<int> value) write, {
    required int min,
    required int max,
  }) => (
    read: read,
    write: (model, value) =>
        write(model, _settingIntList(label, value, min: min, max: max)),
  );

  _OverrideField<M> _enumField<M, T extends Enum>(
    String label,
    T Function(M model) read,
    M Function(M model, T value) write,
    List<T> values,
  ) => (
    read: (model) => read(model).name,
    write: (model, value) => write(model, _settingEnum(label, value, values)),
  );

  _OverrideField<M> _choiceField<M>(
    String label,
    String Function(M model) read,
    M Function(M model, String value) write,
    List<String> options,
  ) => (
    read: read,
    write: (model, value) =>
        write(model, _settingChoice(label, value, options)),
  );

  _OverrideField<M> _mapField<M>(
    String label,
    Map<String, String> Function(M model) read,
    M Function(M model, Map<String, String> value) write,
  ) => (
    read: read,
    write: (model, value) => write(model, _settingStringMap(label, value)),
  );

  Map<String, _OverrideField<Dns>> get _dnsOverrideFields => {
    ..._dnsOverrideFieldsA,
    ..._dnsOverrideFieldsB,
  };

  Map<String, _OverrideField<Dns>> get _dnsOverrideFieldsA => {
    'enable': _boolField(
      'dns.enable',
      (dns) => dns.enable,
      (dns, v) => dns.copyWith(enable: v),
    ),
    'listen': (
      read: (dns) => dns.listen,
      write: (dns, value) {
        final listen = _settingString('dns.listen', value);
        final port = listen.contains(':')
            ? int.tryParse(listen.split(':').last)
            : null;
        if (listen.isNotEmpty && (port == null || port < 1 || port > 65535)) {
          throw const McpToolError('dns.listen 要写成 地址:端口，如 127.0.0.1:1053');
        }
        return dns.copyWith(listen: listen);
      },
    ),
    'listen-routing-mark': _intField(
      'dns.listen-routing-mark',
      (dns) => dns.listenRoutingMark,
      (dns, v) => dns.copyWith(listenRoutingMark: v),
    ),
    'use-hosts': _boolField(
      'dns.use-hosts',
      (dns) => dns.useHosts,
      (dns, v) => dns.copyWith(useHosts: v),
    ),
    'use-system-hosts': _boolField(
      'dns.use-system-hosts',
      (dns) => dns.useSystemHosts,
      (dns, v) => dns.copyWith(useSystemHosts: v),
    ),
    'ipv6': _boolField(
      'dns.ipv6',
      (dns) => dns.ipv6,
      (dns, v) => dns.copyWith(ipv6: v),
    ),
    'ipv6-timeout': _intField(
      'dns.ipv6-timeout',
      (dns) => dns.ipv6Timeout,
      (dns, v) => dns.copyWith(ipv6Timeout: v),
    ),
    'respect-rules': _boolField(
      'dns.respect-rules',
      (dns) => dns.respectRules,
      (dns, v) => dns.copyWith(respectRules: v),
    ),
    'prefer-h3': _boolField(
      'dns.prefer-h3',
      (dns) => dns.preferH3,
      (dns, v) => dns.copyWith(preferH3: v),
    ),
    'cache-algorithm': _enumField(
      'dns.cache-algorithm',
      (dns) => dns.cacheAlgorithm,
      (dns, v) => dns.copyWith(cacheAlgorithm: v),
      DnsCacheAlgorithm.values,
    ),
    'cache-max-size': _intField(
      'dns.cache-max-size',
      (dns) => dns.cacheMaxSize,
      (dns, v) => dns.copyWith(cacheMaxSize: v),
    ),
    'enhanced-mode': (
      read: (dns) => switch (dns.enhancedMode) {
        DnsMode.normal => 'normal',
        DnsMode.fakeIp => 'fake-ip',
        DnsMode.redirHost => 'redir-host',
        DnsMode.hosts => 'hosts',
      },
      write: (dns, value) => dns.copyWith(
        enhancedMode: switch (_settingString('dns.enhanced-mode', value)) {
          'normal' => DnsMode.normal,
          'fake-ip' || 'fakeIp' => DnsMode.fakeIp,
          'redir-host' || 'redirHost' => DnsMode.redirHost,
          'hosts' => DnsMode.hosts,
          _ => throw const McpToolError(
            'dns.enhanced-mode 只能是 normal / fake-ip / redir-host / hosts',
          ),
        },
      ),
    ),
    'fake-ip-range': _cidrField(
      'dns.fake-ip-range',
      (dns) => dns.fakeIpRange,
      (dns, v) => dns.copyWith(fakeIpRange: v),
    ),
    'fake-ip-range6': _cidrField(
      'dns.fake-ip-range6',
      (dns) => dns.fakeIpRange6,
      (dns, v) => dns.copyWith(fakeIpRange6: v),
    ),
    'fake-ip-filter': _stringListField(
      'dns.fake-ip-filter',
      (dns) => dns.fakeIpFilter,
      (dns, v) => dns.copyWith(fakeIpFilter: v),
    ),
    'fake-ip-filter-mode': _enumField(
      'dns.fake-ip-filter-mode',
      (dns) => dns.fakeIpFilterMode,
      (dns, v) => dns.copyWith(fakeIpFilterMode: v),
      FakeIpFilterMode.values,
    ),
  };
}
