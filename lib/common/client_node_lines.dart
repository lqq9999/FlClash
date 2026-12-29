/// Node lines from Quantumult X, Surge and Loon, which the Core's link
/// decoder does not read, parsed into Clash proxy definitions here.
///
/// Quantumult X: `trojan=<host>:<port>, password=…, tag=…`.
/// Surge and Loon: `Name = trojan, <host>, <port>, …`, where Loon puts
/// credentials positionally and Surge names them. Unknown parameters are
/// ignored, not fatal.
const _protocolTypes = {
  'shadowsocks': 'ss',
  'ss': 'ss',
  'shadowsocksr': 'ssr',
  'ssr': 'ssr',
  'vmess': 'vmess',
  'vless': 'vless',
  'trojan': 'trojan',
  'anytls': 'anytls',
  'hysteria2': 'hysteria2',
  'hy2': 'hysteria2',
  'hysteria': 'hysteria',
  'tuic': 'tuic',
  'tuic-v5': 'tuic',
  'snell': 'snell',
  'http': 'http',
  'https': 'http',
  'socks5': 'socks5',
  'socks5-tls': 'socks5',
  'wireguard': 'wireguard',
  'wg': 'wireguard',
  'mieru': 'mieru',
  'ssh': 'ssh',
};

Map<String, dynamic>? parseClientNodeLine(String line) {
  final text = line.trim();
  if (text.isEmpty ||
      text.startsWith('#') ||
      text.startsWith(';') ||
      text.startsWith('//') ||
      text.startsWith('[')) {
    return null;
  }
  final segments = _splitTopLevel(text);
  if (segments.length < 2) return null;
  final head = segments.first;
  final split = head.indexOf('=');
  if (split <= 0) return null;
  final left = head.substring(0, split).trim();
  final right = head.substring(split + 1).trim();
  final leftType = _protocolTypes[left.toLowerCase()];
  final rightType = _protocolTypes[right.toLowerCase()];
  String? name;
  String type;
  String? server;
  int? port;
  List<String> rest;
  if (leftType != null && right.contains(':')) {
    type = leftType;
    final hostPort = _splitHostPort(right);
    if (hostPort == null) return null;
    (server, port) = hostPort;
    rest = segments.skip(1).toList();
  } else if (rightType != null) {
    type = rightType;
    name = left;
    if (type == 'wireguard') {
      rest = segments.skip(1).toList();
    } else {
      if (segments.length < 3) return null;
      server = _unquote(segments[1]);
      if (server.startsWith('[') && server.endsWith(']')) {
        server = server.substring(1, server.length - 1);
      }
      port = int.tryParse(segments[2].trim());
      rest = segments.skip(3).toList();
    }
  } else {
    return null;
  }
  if (type != 'wireguard' &&
      (server == null ||
          server.isEmpty ||
          port == null ||
          port <= 0 ||
          port > 65535)) {
    return null;
  }
  final positional = <String>[];
  final params = <String, String>{};
  for (final segment in rest) {
    final eq = segment.indexOf('=');
    if (eq > 0 && _isParamKey(segment.substring(0, eq).trim())) {
      params[segment.substring(0, eq).trim().toLowerCase()] = _unquote(
        segment.substring(eq + 1),
      );
    } else {
      positional.add(_unquote(segment));
    }
  }
  final p = _Params(params, positional);
  name = p.text(['tag', 'name', 'remark']) ?? name ?? server;
  if (name == null || name.isEmpty) return null;
  final proxy = <String, dynamic>{
    'name': name,
    'type': type,
    'server': ?server,
    'port': ?port,
  };
  if (type == 'ss' && params.containsKey('ssr-protocol')) {
    type = 'ssr';
    proxy['type'] = 'ssr';
  }
  final ok = switch (type) {
    'ss' => _buildSs(proxy, p),
    'ssr' => _buildSsr(proxy, p),
    'vmess' => _buildVmess(proxy, p),
    'vless' => _buildVless(proxy, p),
    'trojan' => _buildPassword(proxy, p),
    'anytls' => _buildPassword(proxy, p),
    'hysteria2' => _buildHysteria2(proxy, p),
    'hysteria' => _buildHysteria(proxy, p),
    'tuic' => _buildTuic(proxy, p),
    'snell' => _buildSnell(proxy, p),
    'http' => _buildHttpSocks(proxy, p, right.toLowerCase() == 'https'),
    'socks5' => _buildHttpSocks(proxy, p, right.toLowerCase() == 'socks5-tls'),
    'wireguard' => _buildWireGuard(proxy, p),
    'mieru' => _buildMieru(proxy, p),
    'ssh' => _buildSsh(proxy, p),
    _ => false,
  };
  return ok ? proxy : null;
}

/// Surge keeps WireGuard in its own section instead of a proxy line.
List<Map<String, dynamic>> parseSurgeWireGuardSections(String text) {
  final proxies = <Map<String, dynamic>>[];
  String? name;
  var fields = <String, String>{};
  void flush() {
    if (name == null) return;
    final proxy = _surgeWireGuard(name!, fields);
    if (proxy != null) proxies.add(proxy);
    name = null;
    fields = {};
  }

  for (final rawLine in text.split('\n')) {
    final line = rawLine.trim();
    final section = RegExp(
      r'^\[WireGuard\s+(.+)\]$',
      caseSensitive: false,
    ).firstMatch(line);
    if (section != null) {
      flush();
      name = section.group(1)!.trim();
      continue;
    }
    if (line.startsWith('[')) {
      flush();
      continue;
    }
    if (name == null || line.isEmpty) continue;
    final eq = line.indexOf('=');
    if (eq > 0) {
      fields[line.substring(0, eq).trim().toLowerCase()] = line
          .substring(eq + 1)
          .trim();
    }
  }
  flush();
  return proxies;
}

Map<String, dynamic>? _surgeWireGuard(String name, Map<String, String> f) {
  final privateKey = f['private-key'];
  final peer = f['peer'];
  if (privateKey == null || peer == null) return null;
  final peerParams = <String, String>{};
  for (final part in _splitTopLevel(peer.replaceAll(RegExp(r'^\(|\)$'), ''))) {
    final eq = part.indexOf('=');
    if (eq > 0) {
      peerParams[part.substring(0, eq).trim().toLowerCase()] = _unquote(
        part.substring(eq + 1),
      );
    }
  }
  final endpoint = peerParams['endpoint'];
  final publicKey = peerParams['public-key'];
  if (endpoint == null || publicKey == null) return null;
  final hostPort = _splitHostPort(endpoint);
  if (hostPort == null) return null;
  final proxy = <String, dynamic>{
    'name': name,
    'type': 'wireguard',
    'server': hostPort.$1,
    'port': hostPort.$2,
    'private-key': privateKey,
    'public-key': publicKey,
    'udp': true,
  };
  _put(proxy, 'ip', _stripPrefix(f['self-ip']));
  _put(proxy, 'ipv6', _stripPrefix(f['self-ip-v6'] ?? f['self-ipv6']));
  _put(proxy, 'pre-shared-key', peerParams['preshared-key']);
  _put(proxy, 'mtu', int.tryParse(f['mtu'] ?? ''));
  _put(proxy, 'persistent-keepalive', int.tryParse(f['keepalive'] ?? ''));
  final reserved = peerParams['reserved'];
  if (reserved != null) {
    proxy['reserved'] = [
      for (final part in reserved.replaceAll(RegExp(r'[\[\]]'), '').split(','))
        ?int.tryParse(part.trim()),
    ];
  }
  final dns = f['dns-server'];
  if (dns != null && dns.isNotEmpty) {
    proxy['dns'] = [for (final part in dns.split(',')) part.trim()];
    proxy['remote-dns-resolve'] = true;
  }
  return proxy;
}

bool _buildSs(Map<String, dynamic> proxy, _Params p) {
  final cipher =
      p.text(['method', 'encrypt-method', 'encryption-method']) ??
      p.positionalAt(0);
  final password = p.text(['password']) ?? p.positionalAt(1);
  if (cipher == null || password == null) return false;
  proxy['cipher'] = _ssCipher(cipher);
  proxy['password'] = password;
  _common(proxy, p);
  _put(proxy, 'udp-over-tcp', p.flag(['udp-over-tcp']));
  final obfs = p.text(['obfs', 'obfs-name'])?.toLowerCase();
  if (obfs == 'http' || obfs == 'tls') {
    proxy['plugin'] = 'obfs';
    proxy['plugin-opts'] = {
      'mode': obfs,
      'host': ?p.text(['obfs-host']),
    };
  } else if (obfs == 'ws' || obfs == 'wss') {
    proxy['plugin'] = 'v2ray-plugin';
    proxy['plugin-opts'] = {
      'mode': 'websocket',
      'tls': obfs == 'wss',
      'host': ?p.text(['obfs-host']),
      'path': ?p.text(['obfs-uri', 'path']),
      'skip-cert-verify': ?_skipVerify(p),
    };
  } else if (obfs == 'over-tls') {
    return false;
  }
  final shadowPassword = p.text(['shadow-tls-password']);
  if (shadowPassword != null) {
    proxy['plugin'] = 'shadow-tls';
    proxy['plugin-opts'] = {
      'host': p.text(['shadow-tls-sni', 'obfs-host']) ?? proxy['server'],
      'password': shadowPassword,
      'version': int.tryParse(p.text(['shadow-tls-version']) ?? '') ?? 3,
    };
  }
  return true;
}

bool _buildSsr(Map<String, dynamic> proxy, _Params p) {
  final cipher = p.text(['method', 'encrypt-method']) ?? p.positionalAt(0);
  final password = p.text(['password']) ?? p.positionalAt(1);
  if (cipher == null || password == null) return false;
  proxy['cipher'] = cipher.toLowerCase();
  proxy['password'] = password;
  _common(proxy, p);
  _put(proxy, 'protocol', p.text(['ssr-protocol', 'protocol']));
  _put(
    proxy,
    'protocol-param',
    p.text(['ssr-protocol-param', 'protocol-param']),
  );
  _put(proxy, 'obfs', p.text(['obfs']));
  _put(proxy, 'obfs-param', p.text(['obfs-param']));
  return true;
}

bool _buildVmess(Map<String, dynamic> proxy, _Params p) {
  final uuid = p.text(['uuid', 'username', 'password']) ?? p.positionalAt(1);
  if (uuid == null) return false;
  proxy['uuid'] = uuid;
  final cipher =
      p.text(['method', 'encrypt-method', 'encryption-method']) ??
      p.positionalAt(0);
  if (cipher != null) proxy['cipher'] = _vmessCipher(cipher);
  final alterId = int.tryParse(p.text(['alterid', 'alter-id', 'aid']) ?? '');
  proxy['alterId'] =
      alterId ?? (p.flag(['aead', 'vmess-aead']) == false ? 1 : 0);
  _common(proxy, p);
  _tls(proxy, p, sniKey: 'servername');
  _transport(proxy, p);
  return true;
}

bool _buildVless(Map<String, dynamic> proxy, _Params p) {
  final uuid = p.text(['uuid', 'username', 'password']) ?? p.positionalAt(0);
  if (uuid == null) return false;
  proxy['uuid'] = uuid;
  _put(proxy, 'flow', p.text(['flow']));
  final encryption = p.text(['encryption']);
  if (encryption != null && encryption != 'none') {
    proxy['encryption'] = encryption;
  }
  _common(proxy, p);
  _tls(proxy, p, sniKey: 'servername');
  _transport(proxy, p);
  return true;
}

bool _buildPassword(Map<String, dynamic> proxy, _Params p) {
  final password = p.text(['password']) ?? p.positionalAt(0);
  if (password == null) return false;
  proxy['password'] = password;
  _common(proxy, p);
  _tls(proxy, p, sniKey: 'sni');
  if (proxy['type'] == 'trojan') _transport(proxy, p);
  if (proxy['type'] == 'anytls') {
    _put(
      proxy,
      'idle-session-timeout',
      int.tryParse(p.text(['idle-session-timeout']) ?? ''),
    );
  }
  return true;
}

bool _buildHysteria2(Map<String, dynamic> proxy, _Params p) {
  final password = p.text(['password', 'auth']) ?? p.positionalAt(0);
  if (password == null) return false;
  proxy['password'] = password;
  _tls(proxy, p, sniKey: 'sni');
  final salamander = p.text(['salamander-password']);
  final gecko = p.text(['gecko-password']);
  final obfs = p.text(['obfs'])?.toLowerCase();
  if (gecko != null || obfs == 'gecko') {
    proxy['obfs'] = 'gecko';
    _put(proxy, 'obfs-password', gecko ?? p.text(['obfs-password']));
  } else if (salamander != null || obfs == 'salamander') {
    proxy['obfs'] = 'salamander';
    _put(proxy, 'obfs-password', salamander ?? p.text(['obfs-password']));
  }
  _put(
    proxy,
    'ports',
    _ports(p.text(['server-ports', 'port-hopping', 'mport'])),
  );
  _put(proxy, 'hop-interval', int.tryParse(p.text(['hop-interval']) ?? ''));
  _put(proxy, 'down', _bandwidth(p.text(['download-bandwidth', 'down'])));
  _put(proxy, 'up', _bandwidth(p.text(['upload-bandwidth', 'up'])));
  return true;
}

bool _buildHysteria(Map<String, dynamic> proxy, _Params p) {
  final auth = p.text(['auth-str', 'auth', 'password']) ?? p.positionalAt(0);
  if (auth != null) proxy['auth-str'] = auth;
  _tls(proxy, p, sniKey: 'sni');
  _put(proxy, 'protocol', p.text(['protocol']));
  _put(proxy, 'obfs', p.text(['obfs']));
  _put(
    proxy,
    'ports',
    _ports(p.text(['server-ports', 'port-hopping', 'mport'])),
  );
  _put(proxy, 'down', _bandwidth(p.text(['download-bandwidth', 'down'])));
  _put(proxy, 'up', _bandwidth(p.text(['upload-bandwidth', 'up'])));
  _put(proxy, 'fast-open', p.flag(['fast-open']));
  return true;
}

bool _buildTuic(Map<String, dynamic> proxy, _Params p) {
  final token = p.text(['token']);
  var uuid = p.text(['uuid', 'username']);
  var password = p.text(['password']);
  if (uuid == null && p.positional.length >= 2) {
    uuid = p.positionalAt(0);
    password ??= p.positionalAt(1);
  }
  if (token == null && uuid == null) return false;
  _put(proxy, 'token', token);
  _put(proxy, 'uuid', uuid);
  _put(proxy, 'password', password);
  _tls(proxy, p, sniKey: 'sni');
  if (p.text(['sni', 'tls-name'])?.toLowerCase() == 'off') {
    proxy.remove('sni');
    proxy['disable-sni'] = true;
  }
  _put(proxy, 'congestion-controller', p.text(['congestion-controller']));
  _put(proxy, 'udp-relay-mode', p.text(['udp-relay-mode']));
  _put(proxy, 'reduce-rtt', p.flag(['reduce-rtt']));
  _put(
    proxy,
    'heartbeat-interval',
    int.tryParse(p.text(['heartbeat-interval']) ?? ''),
  );
  _put(proxy, 'fast-open', p.flag(['fast-open']));
  return true;
}

bool _buildSnell(Map<String, dynamic> proxy, _Params p) {
  final psk = p.text(['psk', 'password']) ?? p.positionalAt(0);
  if (psk == null) return false;
  proxy['psk'] = psk;
  proxy['version'] = int.tryParse(p.text(['version']) ?? '') ?? 4;
  _common(proxy, p);
  _put(proxy, 'reuse', p.flag(['reuse']));
  final obfs = p.text(['obfs', 'obfs-name'])?.toLowerCase();
  if (obfs == 'http' || obfs == 'tls') {
    proxy['obfs-opts'] = {
      'mode': obfs,
      'host': ?p.text(['obfs-host']),
    };
  }
  final shadowPassword = p.text(['shadow-tls-password']);
  if (shadowPassword != null) {
    proxy['obfs-opts'] = {
      'mode': 'shadow-tls',
      'host': p.text(['shadow-tls-sni', 'obfs-host']) ?? proxy['server'],
      'password': shadowPassword,
      'version': int.tryParse(p.text(['shadow-tls-version']) ?? '') ?? 3,
    };
  }
  return true;
}

bool _buildHttpSocks(Map<String, dynamic> proxy, _Params p, bool tlsType) {
  final username = p.text(['username']) ?? p.positionalAt(0);
  final password = p.text(['password']) ?? p.positionalAt(1);
  _put(proxy, 'username', username);
  _put(proxy, 'password', password);
  if (proxy['type'] == 'socks5') {
    _put(proxy, 'udp', p.flag(['udp', 'udp-relay']));
  }
  _put(proxy, 'tfo', p.flag(['fast-open', 'tfo']));
  final overTls = p.flag(['over-tls', 'tls']);
  if (tlsType || overTls == true) {
    proxy['tls'] = true;
    _put(proxy, 'sni', p.text(['sni', 'tls-name', 'tls-host']));
    _put(proxy, 'skip-cert-verify', _skipVerify(p));
    _put(proxy, 'fingerprint', _fingerprint(p));
  }
  return true;
}

bool _buildWireGuard(Map<String, dynamic> proxy, _Params p) {
  final privateKey = p.text(['private-key']);
  final peers = p.text(['peers']);
  if (privateKey == null || peers == null) return false;
  final peer = _firstPeer(peers);
  if (peer == null) return false;
  final endpoint = peer['endpoint'];
  final publicKey = peer['public-key'];
  if (endpoint == null || publicKey == null) return false;
  final hostPort = _splitHostPort(endpoint);
  if (hostPort == null) return false;
  proxy['server'] = hostPort.$1;
  proxy['port'] = hostPort.$2;
  proxy['private-key'] = privateKey;
  proxy['public-key'] = publicKey;
  proxy['udp'] = p.flag(['udp']) ?? true;
  _put(proxy, 'ip', _stripPrefix(p.text(['interface-ip', 'self-ip'])));
  _put(proxy, 'ipv6', _stripPrefix(p.text(['interface-ipv6', 'self-ip-v6'])));
  _put(proxy, 'pre-shared-key', peer['preshared-key']);
  _put(proxy, 'mtu', int.tryParse(p.text(['mtu']) ?? ''));
  _put(
    proxy,
    'persistent-keepalive',
    int.tryParse(p.text(['keepalive', 'persistent-keepalive']) ?? ''),
  );
  final reserved = peer['reserved'];
  if (reserved != null) {
    proxy['reserved'] = [
      for (final part in reserved.replaceAll(RegExp(r'[\[\]]'), '').split(','))
        ?int.tryParse(part.trim()),
    ];
  }
  final allowed = peer['allowed-ips'];
  if (allowed != null && allowed.isNotEmpty) {
    proxy['allowed-ips'] = [for (final part in allowed.split(',')) part.trim()];
  }
  final dns = p.text(['dns']);
  if (dns != null) {
    proxy['dns'] = [
      dns,
      ?p.text(['dnsv6']),
    ];
    proxy['remote-dns-resolve'] = true;
  }
  return true;
}

bool _buildMieru(Map<String, dynamic> proxy, _Params p) {
  final username = p.text(['username']) ?? p.positionalAt(0);
  final password = p.text(['password']) ?? p.positionalAt(1);
  if (username == null || password == null) return false;
  proxy['username'] = username;
  proxy['password'] = password;
  proxy['transport'] = 'TCP';
  _put(proxy, 'udp', p.flag(['udp']));
  _put(proxy, 'traffic-pattern', p.text(['traffic-pattern']));
  return true;
}

bool _buildSsh(Map<String, dynamic> proxy, _Params p) {
  _put(proxy, 'username', p.text(['username']) ?? p.positionalAt(0));
  _put(proxy, 'password', p.text(['password']) ?? p.positionalAt(1));
  _put(proxy, 'private-key', p.text(['private-key']));
  return proxy.containsKey('username');
}

void _common(Map<String, dynamic> proxy, _Params p) {
  _put(proxy, 'udp', p.flag(['udp-relay', 'udp']));
  _put(proxy, 'tfo', p.flag(['fast-open', 'tfo']));
}

void _tls(Map<String, dynamic> proxy, _Params p, {required String sniKey}) {
  final obfs = p.text(['obfs'])?.toLowerCase();
  final realityKey = p.text(['public-key', 'reality-base64-pubkey', 'pbk']);
  final overTls = p.flag(['over-tls', 'tls']);
  if (sniKey == 'servername' &&
      (overTls == true ||
          obfs == 'wss' ||
          obfs == 'over-tls' ||
          realityKey != null)) {
    proxy['tls'] = true;
  }
  final sni =
      p.text(['sni', 'tls-name', 'tls-host', 'servername', 'peer']) ??
      (obfs == 'wss' || obfs == 'over-tls' ? p.text(['obfs-host']) : null);
  if (sni != null && sni.toLowerCase() != 'off') proxy[sniKey] = sni;
  _put(proxy, 'skip-cert-verify', _skipVerify(p));
  final alpn = p.text(['alpn']);
  if (alpn != null) {
    proxy['alpn'] = [
      for (final part in alpn.split(RegExp(r'[;,]')))
        if (part.trim().isNotEmpty) part.trim(),
    ];
  }
  _put(proxy, 'fingerprint', _fingerprint(p));
  final fingerprint = p.text(['client-fingerprint', 'fp', 'tls-profile']);
  if (fingerprint != null) {
    const known = {
      'chrome',
      'firefox',
      'safari',
      'ios',
      'android',
      'edge',
      'random',
      'randomized',
    };
    final value = fingerprint.toLowerCase();
    if (known.contains(value)) proxy['client-fingerprint'] = value;
  }
  if (realityKey != null) {
    proxy['reality-opts'] = {
      'public-key': realityKey,
      'short-id': ?p.text(['short-id', 'reality-hex-shortid', 'sid']),
    };
  }
  final shadowPassword = p.text(['shadow-tls-password']);
  if (shadowPassword != null && proxy['type'] != 'ss') {
    proxy['shadow-tls-opts'] = {
      'host': p.text(['shadow-tls-sni']) ?? proxy['server'],
      'password': shadowPassword,
      'version': int.tryParse(p.text(['shadow-tls-version']) ?? '') ?? 3,
    };
  }
}

void _transport(Map<String, dynamic> proxy, _Params p) {
  final obfs = p.text(['obfs'])?.toLowerCase();
  var network = p.text(['transport', 'network'])?.toLowerCase();
  if (p.flag(['ws']) == true) network = 'ws';
  network ??= switch (obfs) {
    'ws' || 'wss' => 'ws',
    'http' => 'http',
    _ => null,
  };
  if (network == null || network == 'tcp') return;
  proxy['network'] = network;
  final path = p.text(['path', 'ws-path', 'obfs-uri']) ?? '/';
  final host =
      p.text(['host', 'ws-host', 'obfs-host']) ??
      _headerHost(p.text(['ws-headers']));
  switch (network) {
    case 'ws':
      proxy['ws-opts'] = {
        'path': path,
        if (host != null) 'headers': {'Host': host},
        'max-early-data': ?int.tryParse(p.text(['max-early-data', 'ed']) ?? ''),
      };
    case 'http':
      proxy['http-opts'] = {
        'path': [path],
        if (host != null)
          'headers': {
            'Host': [host],
          },
      };
    case 'h2':
      proxy['h2-opts'] = {
        'path': path,
        if (host != null) 'host': [host],
      };
    case 'grpc':
      proxy['grpc-opts'] = {
        'grpc-service-name': ?p.text([
          'grpc-service-name',
          'service-name',
          'servicename',
        ]),
      };
    case 'xhttp':
      proxy['xhttp-opts'] = {
        'path': path,
        'host': ?host,
        'mode': ?p.text(['xhttp-mode', 'mode']),
      };
  }
}

bool? _skipVerify(_Params p) {
  final direct = p.flag([
    'skip-cert-verify',
    'allowinsecure',
    'allow-insecure',
    'insecure',
  ]);
  if (direct != null) return direct;
  final verify = p.flag(['tls-verification', 'tls-verify']);
  return verify == null ? null : !verify;
}

String? _fingerprint(_Params p) {
  final value = p.text([
    'tls-cert-sha256',
    'server-cert-fingerprint-sha256',
    'pinsha256',
    'pcs',
  ]);
  return value?.replaceAll(':', '').toLowerCase();
}

String? _headerHost(String? headers) {
  if (headers == null) return null;
  for (final part in headers.split(RegExp(r'[;|]'))) {
    final colon = part.indexOf(':');
    if (colon > 0 && part.substring(0, colon).trim().toLowerCase() == 'host') {
      return part.substring(colon + 1).trim();
    }
  }
  return null;
}

String _ssCipher(String cipher) {
  final value = cipher.trim().toLowerCase();
  return value == 'chacha20-poly1305' ? 'chacha20-ietf-poly1305' : value;
}

String _vmessCipher(String cipher) {
  final value = cipher.trim().toLowerCase();
  return value == 'chacha20-ietf-poly1305' ? 'chacha20-poly1305' : value;
}

String? _ports(String? value) {
  if (value == null) return null;
  return value.replaceAllMapped(
    RegExp(r'(\d+):(\d+)'),
    (match) => '${match.group(1)}-${match.group(2)}',
  );
}

String? _bandwidth(String? value) {
  if (value == null) return null;
  return RegExp(r'^\d+(\.\d+)?$').hasMatch(value) ? '$value Mbps' : value;
}

String? _stripPrefix(String? value) => value?.split('/').first.trim();

void _put(Map<String, dynamic> proxy, String key, Object? value) {
  if (value != null) proxy[key] = value;
}

bool _isParamKey(String key) =>
    RegExp(r'^[A-Za-z][A-Za-z0-9_-]*$').hasMatch(key);

(String, int)? _splitHostPort(String value) {
  final text = value.trim();
  final colon = text.lastIndexOf(':');
  if (colon <= 0) return null;
  var server = text.substring(0, colon).trim();
  if (server.startsWith('[') && server.endsWith(']')) {
    server = server.substring(1, server.length - 1);
  }
  final port = int.tryParse(text.substring(colon + 1).trim());
  if (server.isEmpty || port == null || port <= 0 || port > 65535) {
    return null;
  }
  return (server, port);
}

Map<String, String>? _firstPeer(String peers) {
  final start = peers.indexOf('{');
  final end = peers.indexOf('}', start + 1);
  if (start < 0 || end < 0) return null;
  final result = <String, String>{};
  for (final part in _splitTopLevel(peers.substring(start + 1, end))) {
    final eq = part.indexOf('=');
    if (eq > 0) {
      result[part.substring(0, eq).trim().toLowerCase()] = _unquote(
        part.substring(eq + 1),
      );
    }
  }
  return result;
}

List<String> _splitTopLevel(String text) {
  final parts = <String>[];
  final buffer = StringBuffer();
  var depth = 0;
  var quoted = false;
  for (var i = 0; i < text.length; i++) {
    final char = text[i];
    if (char == '"') quoted = !quoted;
    if (!quoted) {
      if (char == '[' || char == '{' || char == '(') depth++;
      if (char == ']' || char == '}' || char == ')') depth--;
      if (char == ',' && depth == 0) {
        final part = buffer.toString().trim();
        if (part.isNotEmpty) parts.add(part);
        buffer.clear();
        continue;
      }
    }
    buffer.write(char);
  }
  final last = buffer.toString().trim();
  if (last.isNotEmpty) parts.add(last);
  return parts;
}

String _unquote(String value) {
  var result = value.trim();
  if (result.length >= 2 && result.startsWith('"') && result.endsWith('"')) {
    result = result.substring(1, result.length - 1);
  }
  return result.trim();
}

class _Params {
  const _Params(this.values, this.positional);

  final Map<String, String> values;
  final List<String> positional;

  String? text(List<String> keys) {
    for (final key in keys) {
      final value = values[key]?.trim();
      if (value != null && value.isNotEmpty) return value;
    }
    return null;
  }

  bool? flag(List<String> keys) {
    for (final key in keys) {
      final value = values[key]?.trim().toLowerCase();
      if (value == 'true' || value == '1') return true;
      if (value == 'false' || value == '0') return false;
    }
    return null;
  }

  String? positionalAt(int index) {
    if (index >= positional.length) return null;
    final value = positional[index].trim();
    return value.isEmpty ? null : value;
  }
}
