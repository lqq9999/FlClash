part of 'mcp.dart';

extension _McpSettingsTools3 on _McpBackend {
  Map<String, _OverrideField<Dns>> get _dnsOverrideFieldsB => {
    'fake-ip-ttl': _intField(
      'dns.fake-ip-ttl',
      (dns) => dns.fakeIpTtl,
      (dns, v) => dns.copyWith(fakeIpTtl: v),
    ),
    'default-nameserver': _stringListField(
      'dns.default-nameserver',
      (dns) => dns.defaultNameserver,
      (dns, v) => dns.copyWith(defaultNameserver: v),
    ),
    'nameserver-policy': _mapField(
      'dns.nameserver-policy',
      (dns) => dns.nameserverPolicy,
      (dns, v) => dns.copyWith(nameserverPolicy: v),
    ),
    'nameserver': _stringListField(
      'dns.nameserver',
      (dns) => dns.nameserver,
      (dns, v) => dns.copyWith(nameserver: v),
    ),
    'fallback': _stringListField(
      'dns.fallback',
      (dns) => dns.fallback,
      (dns, v) => dns.copyWith(fallback: v),
    ),
    'fallback-lazy-query': _boolField(
      'dns.fallback-lazy-query',
      (dns) => dns.fallbackLazyQuery,
      (dns, v) => dns.copyWith(fallbackLazyQuery: v),
    ),
    'proxy-server-nameserver': _stringListField(
      'dns.proxy-server-nameserver',
      (dns) => dns.proxyServerNameserver,
      (dns, v) => dns.copyWith(proxyServerNameserver: v),
    ),
    'proxy-server-nameserver-policy': _mapField(
      'dns.proxy-server-nameserver-policy',
      (dns) => dns.proxyServerNameserverPolicy,
      (dns, v) => dns.copyWith(proxyServerNameserverPolicy: v),
    ),
    'direct-nameserver': _stringListField(
      'dns.direct-nameserver',
      (dns) => dns.directNameserver,
      (dns, v) => dns.copyWith(directNameserver: v),
    ),
    'direct-nameserver-follow-policy': _boolField(
      'dns.direct-nameserver-follow-policy',
      (dns) => dns.directNameserverFollowPolicy,
      (dns, v) => dns.copyWith(directNameserverFollowPolicy: v),
    ),
    'fallback-filter.geoip': _boolField(
      'dns.fallback-filter.geoip',
      (dns) => dns.fallbackFilter.geoip,
      (dns, v) => dns.copyWith.fallbackFilter(geoip: v),
    ),
    'fallback-filter.geoip-code': _stringField(
      'dns.fallback-filter.geoip-code',
      (dns) => dns.fallbackFilter.geoipCode,
      (dns, v) => dns.copyWith.fallbackFilter(geoipCode: v),
    ),
    'fallback-filter.geosite': _stringListField(
      'dns.fallback-filter.geosite',
      (dns) => dns.fallbackFilter.geosite,
      (dns, v) => dns.copyWith.fallbackFilter(geosite: v),
    ),
    'fallback-filter.ipcidr': _stringListField(
      'dns.fallback-filter.ipcidr',
      (dns) => dns.fallbackFilter.ipcidr,
      (dns, v) => dns.copyWith.fallbackFilter(ipcidr: v),
      cidr: true,
    ),
    'fallback-filter.domain': _stringListField(
      'dns.fallback-filter.domain',
      (dns) => dns.fallbackFilter.domain,
      (dns, v) => dns.copyWith.fallbackFilter(domain: v),
    ),
  };

  _OverrideField<M> _cidrField<M>(
    String label,
    String Function(M model) read,
    M Function(M model, String value) write,
  ) => (
    read: read,
    write: (model, value) {
      final text = _settingString(label, value);
      if (text.isNotEmpty && !isCidr(text)) {
        throw McpToolError('$label 不是有效的 CIDR：$text');
      }
      return write(model, text);
    },
  );

  Map<String, _OverrideField<ProfileTun>> get _tunOverrideFields => {
    'mtu': _intField(
      'tun.mtu',
      (tun) => tun.mtu,
      (tun, v) => tun.copyWith(mtu: v),
      min: minTunMtu,
      max: maxTunMtu,
    ),
    'congestion-controller': _choiceField(
      'tun.congestion-controller',
      (tun) => tun.congestionController,
      (tun, v) => tun.copyWith(congestionController: v),
      congestionControllers,
    ),
    'strict-route': _boolField(
      'tun.strict-route',
      (tun) => tun.strictRoute,
      (tun, v) => tun.copyWith(strictRoute: v),
    ),
    'route-address': _stringListField(
      'tun.route-address',
      (tun) => tun.routeAddress,
      (tun, v) => tun.copyWith(routeAddress: v),
      cidr: true,
    ),
    'route-exclude-address': _stringListField(
      'tun.route-exclude-address',
      (tun) => tun.routeExcludeAddress,
      (tun, v) => tun.copyWith(routeExcludeAddress: v),
      cidr: true,
    ),
    'dns-hijack': _stringListField(
      'tun.dns-hijack',
      (tun) => tun.dnsHijack,
      (tun, v) => tun.copyWith(dnsHijack: v),
    ),
    'udp-timeout': _intField(
      'tun.udp-timeout',
      (tun) => tun.udpTimeout,
      (tun, v) => tun.copyWith(udpTimeout: v),
      min: 1,
    ),
    'disable-icmp-forwarding': _boolField(
      'tun.disable-icmp-forwarding',
      (tun) => tun.disableIcmpForwarding,
      (tun, v) => tun.copyWith(disableIcmpForwarding: v),
    ),
    'include-interface': _stringListField(
      'tun.include-interface',
      (tun) => tun.includeInterface,
      (tun, v) => tun.copyWith(includeInterface: v),
    ),
    'exclude-interface': _stringListField(
      'tun.exclude-interface',
      (tun) => tun.excludeInterface,
      (tun, v) => tun.copyWith(excludeInterface: v),
    ),
    'include-uid': _intListField(
      'tun.include-uid',
      (tun) => tun.includeUid,
      (tun, v) => tun.copyWith(includeUid: v),
      min: 0,
      max: 0xFFFFFFFF,
    ),
    'exclude-uid': _intListField(
      'tun.exclude-uid',
      (tun) => tun.excludeUid,
      (tun, v) => tun.copyWith(excludeUid: v),
      min: 0,
      max: 0xFFFFFFFF,
    ),
    'exclude-src-port': _intListField(
      'tun.exclude-src-port',
      (tun) => tun.excludeSrcPort,
      (tun, v) => tun.copyWith(excludeSrcPort: v),
      min: 1,
      max: 65535,
    ),
    'exclude-dst-port': _intListField(
      'tun.exclude-dst-port',
      (tun) => tun.excludeDstPort,
      (tun, v) => tun.copyWith(excludeDstPort: v),
      min: 1,
      max: 65535,
    ),
  };

  Map<String, _OverrideField<Ntp>> get _ntpOverrideFields => {
    'enable': _boolField(
      'ntp.enable',
      (ntp) => ntp.enable,
      (ntp, v) => ntp.copyWith(enable: v),
    ),
    'server': _stringField(
      'ntp.server',
      (ntp) => ntp.server,
      (ntp, v) => ntp.copyWith(server: v),
      nonEmpty: true,
    ),
    'port': _intField(
      'ntp.port',
      (ntp) => ntp.port,
      (ntp, v) => ntp.copyWith(port: v),
      min: 1,
      max: 65535,
    ),
    'interval': _intField(
      'ntp.interval',
      (ntp) => ntp.interval,
      (ntp, v) => ntp.copyWith(interval: v),
      min: 1,
    ),
    'dialer-proxy': _stringField(
      'ntp.dialer-proxy',
      (ntp) => ntp.dialerProxy,
      (ntp, v) => ntp.copyWith(dialerProxy: v),
    ),
    'write-to-system': _boolField(
      'ntp.write-to-system',
      (ntp) => ntp.writeToSystem,
      (ntp, v) => ntp.copyWith(writeToSystem: v),
    ),
  };

  _OverrideField<Sniffer> _sniffField(SnifferOverrideKey key) => (
    read: (sniffer) {
      final config = sniffer.sniffOf(key);
      return {'ports': config.ports, 'overrideDest': config.overrideDest};
    },
    write: (sniffer, value) {
      final label = 'sniffer.${key.path}';
      final List<String> ports;
      bool? overrideDest;
      if (value is List) {
        ports = _settingStringList(label, value);
      } else if (value is Map) {
        ports = value['ports'] == null
            ? const []
            : _settingStringList('$label.ports', value['ports']);
        final raw = value['overrideDest'] ?? value['override-destination'];
        if (raw != null) overrideDest = _settingBool(label, raw);
      } else {
        throw McpToolError('$label 只能是端口数组或 {ports, overrideDest}');
      }
      return sniffer.withSniff(
        key,
        SnifferConfig(ports: ports, overrideDest: overrideDest),
      );
    },
  );

  Map<String, _OverrideField<Sniffer>> get _snifferOverrideFields => {
    'enable': _boolField(
      'sniffer.enable',
      (sniffer) => sniffer.enable,
      (sniffer, v) => sniffer.copyWith(enable: v),
    ),
    'override-destination': _boolField(
      'sniffer.override-destination',
      (sniffer) => sniffer.overrideDest,
      (sniffer, v) => sniffer.copyWith(overrideDest: v),
    ),
    'force-dns-mapping': _boolField(
      'sniffer.force-dns-mapping',
      (sniffer) => sniffer.forceDnsMapping,
      (sniffer, v) => sniffer.copyWith(forceDnsMapping: v),
    ),
    'parse-pure-ip': _boolField(
      'sniffer.parse-pure-ip',
      (sniffer) => sniffer.parsePureIp,
      (sniffer, v) => sniffer.copyWith(parsePureIp: v),
    ),
    'force-domain': _stringListField(
      'sniffer.force-domain',
      (sniffer) => sniffer.forceDomain,
      (sniffer, v) => sniffer.copyWith(forceDomain: v),
    ),
    'skip-domain': _stringListField(
      'sniffer.skip-domain',
      (sniffer) => sniffer.skipDomain,
      (sniffer, v) => sniffer.copyWith(skipDomain: v),
    ),
    'skip-src-address': _stringListField(
      'sniffer.skip-src-address',
      (sniffer) => sniffer.skipSrcAddress,
      (sniffer, v) => sniffer.copyWith(skipSrcAddress: v),
    ),
    'skip-dst-address': _stringListField(
      'sniffer.skip-dst-address',
      (sniffer) => sniffer.skipDstAddress,
      (sniffer, v) => sniffer.copyWith(skipDstAddress: v),
    ),
    'sniff.HTTP': _sniffField(SnifferOverrideKey.sniffHttp),
    'sniff.TLS': _sniffField(SnifferOverrideKey.sniffTls),
    'sniff.QUIC': _sniffField(SnifferOverrideKey.sniffQuic),
  };

  Map<String, _OverrideField<PatchClashConfig>> get _generalOverrideFields => {
    'test-url': (
      read: (config) => config.testUrl,
      write: (config, value) {
        final url = _settingString('general.test-url', value);
        if (!url.isUrl) {
          throw const McpToolError('general.test-url 不是有效的链接');
        }
        return config.copyWith(testUrl: url);
      },
    ),
    'unified-delay': _boolField(
      'general.unified-delay',
      (config) => config.unifiedDelay,
      (config, v) => config.copyWith(unifiedDelay: v),
    ),
    'tcp-concurrent': _boolField(
      'general.tcp-concurrent',
      (config) => config.tcpConcurrent,
      (config, v) => config.copyWith(tcpConcurrent: v),
    ),
    'ipv6': _boolField(
      'general.ipv6',
      (config) => config.ipv6,
      (config, v) => config.copyWith(ipv6: v),
    ),
  };

  _OverrideAccess<M> _patchOverrideAccess<M, K extends OverrideKey>({
    required M Function(PatchClashConfig config) getModel,
    required Set<K> Function(PatchClashConfig config) getKeys,
    required PatchClashConfig Function(
      PatchClashConfig config,
      M model,
      Set<K> keys,
    )
    set,
    required List<K> values,
  }) => (
    readModel: () => getModel(_container.read(patchClashConfigProvider)),
    readKeys: () => {
      for (final key in getKeys(_container.read(patchClashConfigProvider)))
        key.path,
    },
    update: (transform, keysTransform) {
      _container.read(patchClashConfigProvider.notifier).update((config) {
        final paths = keysTransform({
          for (final key in getKeys(config)) key.path,
        });
        return set(config, transform(getModel(config)), {
          for (final key in values)
            if (paths.contains(key.path)) key,
        });
      });
    },
  );

  _OverrideAccess<M> _profileOverrideAccess<M, K extends OverrideKey>({
    required M Function(ProfileOverrides overrides) getModel,
    required Set<K> Function(ProfileOverrides overrides) getKeys,
    required ProfileOverrides Function(
      ProfileOverrides overrides,
      M model,
      Set<K> keys,
    )
    set,
    required List<K> values,
  }) {
    final profileId = _currentProfileIdOrThrow();
    ProfileOverrides overridesOf() =>
        _container
            .read(profilesProvider)
            .where((profile) => profile.id == profileId)
            .firstOrNull
            ?.overrides ??
        const ProfileOverrides();
    return (
      readModel: () => getModel(overridesOf()),
      readKeys: () => {for (final key in getKeys(overridesOf())) key.path},
      update: (transform, keysTransform) {
        _container.read(profilesProvider.notifier).updateProfile(
          profileId,
          (profile) {
            final paths = keysTransform({
              for (final key in getKeys(profile.overrides)) key.path,
            });
            return profile.copyWith(
              overrides: set(
                profile.overrides,
                transform(getModel(profile.overrides)),
                {
                  for (final key in values)
                    if (paths.contains(key.path)) key,
                },
              ),
            );
          },
        );
      },
    );
  }

  List<String> get _tunAvailableKeys => [
    for (final key in TunOverrideKey.values)
      if (switch (key) {
        TunOverrideKey.strictRoute => system.isLinux || system.isWindows,
        TunOverrideKey.includeInterface ||
        TunOverrideKey.excludeInterface ||
        TunOverrideKey.includeUid ||
        TunOverrideKey.excludeUid ||
        TunOverrideKey.excludeSrcPort ||
        TunOverrideKey.excludeDstPort => system.isLinux,
        _ => true,
      })
        key.path,
  ];

  String _overrideSection(Map<String, Object?> args) {
    final section = _arg(args, 'section').toLowerCase();
    if (!const ['dns', 'tun', 'ntp', 'sniffer', 'general'].contains(section)) {
      throw const McpToolError('section 只能是 dns / tun / ntp / sniffer / general');
    }
    return section;
  }

  void _requireCurrentCustom(String scope) {
    if (scope != 'current') return;
    final profile = _container.read(currentProfileProvider);
    if (profile == null) throw const McpToolError('没有当前订阅');
    if (profile.type != ProfileType.custom) {
      throw McpToolError(
        '当前订阅「${profile.realLabel}」不是自定义配置，current 覆写不生效，'
        '改用 scope: global',
      );
    }
  }

  Map<String, String> _overrideAliases<K extends OverrideKey>(
    List<K> values,
  ) => {for (final item in values) item.name: item.path};

  _OverrideAccess<Dns> _dnsAccess(String scope) => scope == 'global'
      ? _patchOverrideAccess(
          getModel: (config) => config.dns,
          getKeys: (config) => config.dnsOverrideKeys,
          set: (config, model, keys) =>
              config.copyWith(dns: model, dnsOverrideKeys: keys),
          values: DnsOverrideKey.values,
        )
      : _profileOverrideAccess(
          getModel: (overrides) => overrides.dns,
          getKeys: (overrides) => overrides.dnsOverrideKeys,
          set: (overrides, model, keys) =>
              overrides.copyWith(dns: model, dnsOverrideKeys: keys),
          values: DnsOverrideKey.values,
        );

  _OverrideAccess<ProfileTun> _tunAccess(String scope) => scope == 'global'
      ? _patchOverrideAccess(
          getModel: (config) => config.tunOverride,
          getKeys: (config) => config.tunOverrideKeys,
          set: (config, model, keys) =>
              config.copyWith(tunOverride: model, tunOverrideKeys: keys),
          values: TunOverrideKey.values,
        )
      : _profileOverrideAccess(
          getModel: (overrides) => overrides.tun,
          getKeys: (overrides) => overrides.tunOverrideKeys,
          set: (overrides, model, keys) =>
              overrides.copyWith(tun: model, tunOverrideKeys: keys),
          values: TunOverrideKey.values,
        );

  _OverrideAccess<Ntp> _ntpAccess() => _profileOverrideAccess(
    getModel: (overrides) => overrides.ntp,
    getKeys: (overrides) => overrides.ntpOverrideKeys,
    set: (overrides, model, keys) =>
        overrides.copyWith(ntp: model, ntpOverrideKeys: keys),
    values: NtpOverrideKey.values,
  );

  _OverrideAccess<Sniffer> _snifferAccess() => _profileOverrideAccess(
    getModel: (overrides) => overrides.sniffer,
    getKeys: (overrides) => overrides.snifferOverrideKeys,
    set: (overrides, model, keys) =>
        overrides.copyWith(sniffer: model, snifferOverrideKeys: keys),
    values: SnifferOverrideKey.values,
  );

  _OverrideAccess<PatchClashConfig> _generalAccess() => _patchOverrideAccess(
    getModel: (config) => config,
    getKeys: (config) => config.generalOverrideKeys,
    set: (config, model, keys) => model.copyWith(generalOverrideKeys: keys),
    values: GeneralOverrideKey.values,
  );

  List<String> _dnsKeys(String scope) => [
    for (final item
        in scope == 'global'
            ? DnsOverrideKey.normalProfileKeys
            : DnsOverrideKey.values)
      item.path,
  ];

  Map<String, Object?> _getOverride(Map<String, Object?> args) {
    final scope = _scope(args);
    final section = _overrideSection(args);
    final key = _arg(args, 'key');
    _requireCurrentCustom(scope);
    return switch ((scope, section)) {
      (_, 'dns') => _readOverride(
        scope,
        section,
        _dnsAccess(scope),
        _dnsOverrideFields,
        _dnsKeys(scope),
        _overrideAliases(DnsOverrideKey.values),
        key,
      ),
      (_, 'tun') => _readOverride(
        scope,
        section,
        _tunAccess(scope),
        _tunOverrideFields,
        _tunAvailableKeys,
        _overrideAliases(TunOverrideKey.values),
        key,
      ),
      ('current', 'ntp') => _readOverride(
        scope,
        section,
        _ntpAccess(),
        _ntpOverrideFields,
        [for (final item in NtpOverrideKey.values) item.path],
        _overrideAliases(NtpOverrideKey.values),
        key,
      ),
      ('current', 'sniffer') => _readOverride(
        scope,
        section,
        _snifferAccess(),
        _snifferOverrideFields,
        [for (final item in SnifferOverrideKey.values) item.path],
        _overrideAliases(SnifferOverrideKey.values),
        key,
      ),
      ('global', 'general') => _readOverride(
        scope,
        section,
        _generalAccess(),
        _generalOverrideFields,
        [for (final item in GeneralOverrideKey.values) item.path],
        _overrideAliases(GeneralOverrideKey.values),
        key,
      ),
      ('global', 'ntp' || 'sniffer') => throw McpToolError(
        '全局没有 $section 覆写，只有当前订阅有（scope 用 current）',
      ),
      _ => throw const McpToolError(
        'general 覆写只有全局有（scope 用 global）',
      ),
    };
  }

  String _resolveOverrideKey(
    String section,
    Map<String, String> aliases,
    List<String> available,
    String key,
  ) {
    final path = available.contains(key) ? key : aliases[key];
    if (path == null || !available.contains(path)) {
      throw McpToolError(
        '$section 没有这个覆写项：$key，可用的是 ${available.join(' / ')}',
      );
    }
    return path;
  }

  Map<String, Object?> _readOverride<M>(
    String scope,
    String section,
    _OverrideAccess<M> access,
    Map<String, _OverrideField<M>> fields,
    List<String> available,
    Map<String, String> aliases,
    String key,
  ) {
    final model = access.readModel();
    final picked = access.readKeys();
    if (key.isNotEmpty) {
      final path = _resolveOverrideKey(section, aliases, available, key);
      return {
        'scope': scope,
        'section': section,
        'key': path,
        'overridden': picked.contains(path),
        'value': fields[path]!.read(model),
      };
    }
    return {
      'scope': scope,
      'section': section,
      'availableKeys': available,
      'overriddenKeys': [
        for (final path in available)
          if (picked.contains(path)) path,
      ],
      'values': {
        for (final path in available) path: fields[path]!.read(model),
      },
      'overrides': {
        for (final path in available)
          if (picked.contains(path)) path: fields[path]!.read(model),
      },
    };
  }

  bool _isLoopbackListen(String listen) {
    var host = listen.trim();
    if (host.startsWith('[')) {
      final close = host.indexOf(']');
      host = close < 0 ? host : host.substring(1, close);
    } else if (host.contains(':')) {
      host = host.substring(0, host.lastIndexOf(':'));
    }
    host = host.toLowerCase();
    return host == 'localhost' ||
        host == '::1' ||
        host.startsWith('127.');
  }

  McpToolOutcome _setOverride(Map<String, Object?> args) {
    final scope = _scope(args);
    final section = _overrideSection(args);
    final key = _arg(args, 'key');
    if (key.isEmpty) throw const McpToolError('key 不能为空');
    if (!args.containsKey('value')) {
      throw const McpToolError('缺少 value（传 null 表示移除覆写项恢复默认）');
    }
    final value = args['value'];
    _requireCurrentCustom(scope);
    if (section == 'dns' &&
        (key == 'listen' || key == DnsOverrideKey.listen.name) &&
        value is String &&
        value.trim().isNotEmpty &&
        !_isLoopbackListen(value)) {
      _settingConfirm(args['confirm'] == true, '把 dns.listen 开到非回环地址');
    }
    return switch ((scope, section)) {
      (_, 'dns') => _writeOverride(
        scope,
        section,
        _dnsAccess(scope),
        _dnsOverrideFields,
        _dnsKeys(scope),
        _overrideAliases(DnsOverrideKey.values),
        defaultDns,
        key,
        value,
      ),
      (_, 'tun') => _writeOverride(
        scope,
        section,
        _tunAccess(scope),
        _tunOverrideFields,
        _tunAvailableKeys,
        _overrideAliases(TunOverrideKey.values),
        defaultProfileTun,
        key,
        value,
      ),
      ('current', 'ntp') => _writeOverride(
        scope,
        section,
        _ntpAccess(),
        _ntpOverrideFields,
        [for (final item in NtpOverrideKey.values) item.path],
        _overrideAliases(NtpOverrideKey.values),
        defaultNtp,
        key,
        value,
      ),
      ('current', 'sniffer') => _writeOverride(
        scope,
        section,
        _snifferAccess(),
        _snifferOverrideFields,
        [for (final item in SnifferOverrideKey.values) item.path],
        _overrideAliases(SnifferOverrideKey.values),
        defaultSniffer,
        key,
        value,
      ),
      ('global', 'general') => _writeOverride(
        scope,
        section,
        _generalAccess(),
        _generalOverrideFields,
        [for (final item in GeneralOverrideKey.values) item.path],
        _overrideAliases(GeneralOverrideKey.values),
        defaultClashConfig,
        key,
        value,
      ),
      ('global', 'ntp' || 'sniffer') => throw McpToolError(
        '全局没有 $section 覆写，只有当前订阅有（scope 用 current）',
      ),
      _ => throw const McpToolError(
        'general 覆写只有全局有（scope 用 global）',
      ),
    };
  }
}
