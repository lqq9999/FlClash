import 'dart:convert';

/// WireGuard share links (`wireguard://` / `wg://`), which the Core's link
/// decoder does not read, parsed into a Clash proxy definition here.
///
/// The mainstream shape (NekoBox, v2rayN, Hiddify) is
/// `wireguard://<private-key>@<host>:<port>?publickey=…&address=…#name`;
/// parameter aliases from the other generators are accepted too.
Map<String, dynamic>? parseWireGuardLink(String link) {
  final uri = Uri.tryParse(link.trim());
  if (uri == null || (uri.scheme != 'wireguard' && uri.scheme != 'wg')) {
    return null;
  }
  final query = <String, String>{};
  for (final pair in uri.query.split('&')) {
    final split = pair.indexOf('=');
    if (split <= 0) continue;
    query[pair.substring(0, split).toLowerCase()] =
        _decoded(pair.substring(split + 1)) ?? '';
  }
  String? param(List<String> names) {
    for (final name in names) {
      final value = query[name]?.trim();
      if (value != null && value.isNotEmpty) return value;
    }
    return null;
  }

  final privateKey =
      _decoded(uri.userInfo) ??
      param(['privatekey', 'private-key', 'private_key']);
  final publicKey = param(['publickey', 'public-key', 'public_key']);
  if (privateKey == null || publicKey == null || uri.host.isEmpty) {
    return null;
  }
  final proxy = <String, dynamic>{
    'name': _decoded(uri.fragment) ?? 'WireGuard',
    'type': 'wireguard',
    'server': uri.host,
    'port': uri.hasPort ? uri.port : 51820,
    'private-key': privateKey,
    'public-key': publicKey,
    'udp': true,
  };
  final preSharedKey = param([
    'presharedkey',
    'pre-shared-key',
    'preshared-key',
    'psk',
  ]);
  if (preSharedKey != null) proxy['pre-shared-key'] = preSharedKey;
  final addresses = _list(
    param([
      'address',
      'addresses',
      'local-address',
      'interface-address',
      'ip',
      'ips',
      'ipv4',
    ]),
  );
  for (final address in addresses) {
    proxy[address.contains(':') ? 'ipv6' : 'ip'] = address;
  }
  final ipv6 = param(['ipv6']);
  if (ipv6 != null) proxy['ipv6'] = ipv6;
  final mtu = int.tryParse(param(['mtu']) ?? '');
  if (mtu != null) proxy['mtu'] = mtu;
  final keepalive = int.tryParse(
    param(['persistent-keepalive', 'keepalive', 'persistentkeepalive']) ?? '',
  );
  if (keepalive != null) proxy['persistent-keepalive'] = keepalive;
  final reserved = _reserved(param(['reserved']));
  if (reserved != null) proxy['reserved'] = reserved;
  final allowedIps = _list(param(['allowedips', 'allowed-ips']));
  if (allowedIps.isNotEmpty) proxy['allowed-ips'] = allowedIps;
  final dns = _list(param(['dns']));
  if (dns.isNotEmpty) {
    proxy['dns'] = dns;
    proxy['remote-dns-resolve'] = true;
  }
  final amnezia = <String, dynamic>{};
  for (final key in [
    'jc',
    'jmin',
    'jmax',
    's1',
    's2',
    's3',
    's4',
    'h1',
    'h2',
    'h3',
    'h4',
    'i1',
    'i2',
    'i3',
    'i4',
    'i5',
  ]) {
    final value = param([key]);
    if (value != null) amnezia[key] = int.tryParse(value) ?? value;
  }
  if (amnezia.isNotEmpty) proxy['amnezia-wg-option'] = amnezia;
  return proxy;
}

/// [proxy] with a WireGuard address written into the wrong field moved to
/// the right one: the Core reads `ip` as IPv4 and `ipv6` as IPv6, and a
/// node carrying an IPv6 address in `ip` (as some generators emit) is
/// warned about and dropped. A correctly placed address wins over a
/// misplaced duplicate; other types and fields pass through untouched.
Map<String, dynamic> normalizeWireGuardProxy(Map<String, dynamic> proxy) {
  if (proxy['type'] != 'wireguard') return proxy;
  String text(Object? value) => value is String ? value.trim() : '';
  List<String> addresses(Object? value) => switch (value) {
    String s => s.split(RegExp(r'[,\s]+')).where((e) => e.isNotEmpty).toList(),
    List l => [for (final e in l) ...addresses(e)],
    _ => const [],
  };
  const aliases = [
    'address',
    'addresses',
    'local-address',
    'interface-address',
    'ipv4',
  ];
  final alias = [for (final key in aliases) ...addresses(proxy[key])];
  var ip = text(proxy['ip']);
  var ipv6 = text(proxy['ipv6']);
  if (ip.isEmpty && addresses(proxy['ip']).isNotEmpty) {
    ip = addresses(proxy['ip']).first;
  }
  if (ipv6.isEmpty && addresses(proxy['ipv6']).isNotEmpty) {
    ipv6 = addresses(proxy['ipv6']).first;
  }
  if (ip.isEmpty) {
    ip = alias.firstWhere((e) => !e.contains(':'), orElse: () => '');
  }
  if (ipv6.isEmpty) {
    ipv6 = alias.firstWhere((e) => e.contains(':'), orElse: () => '');
  }
  final ipIsV6 = ip.contains(':');
  final ipv6IsV4 = ipv6.contains('.') && !ipv6.contains(':');
  final crossed = ipIsV6 || ipv6IsV4;
  final filled =
      (ip.isNotEmpty && proxy['ip'] != ip) ||
      (ipv6.isNotEmpty && proxy['ipv6'] != ipv6);
  if (!crossed && !filled && alias.isEmpty) return proxy;
  final next = {...proxy};
  for (final key in aliases) {
    next.remove(key);
  }
  if (ipIsV6 && ipv6IsV4) {
    next['ip'] = ipv6;
    next['ipv6'] = ip;
  } else if (ipIsV6) {
    if (ipv6.isEmpty) next['ipv6'] = ip;
    next.remove('ip');
  } else if (ipv6IsV4) {
    if (ip.isEmpty) next['ip'] = ipv6;
    next.remove('ipv6');
  } else {
    if (ip.isNotEmpty) next['ip'] = ip;
    if (ipv6.isNotEmpty) next['ipv6'] = ipv6;
  }
  return next;
}

/// The share link for a WireGuard [proxy], or null for other types.
String? encodeWireGuardLink(Map<String, dynamic> rawProxy) {
  final proxy = normalizeWireGuardProxy(rawProxy);
  if (proxy['type'] != 'wireguard') return null;
  final privateKey = proxy['private-key']?.toString();
  final server = proxy['server']?.toString();
  final publicKey = proxy['public-key']?.toString();
  if (privateKey == null || server == null || publicKey == null) return null;
  final query = <String, String>{'publickey': publicKey};
  void add(String key, Object? value) {
    if (value != null) query[key] = value.toString();
  }

  add('presharedkey', proxy['pre-shared-key']);
  final addresses = [proxy['ip'], proxy['ipv6']]
      .whereType<Object>()
      .join(',');
  if (addresses.isNotEmpty) query['address'] = addresses;
  add('mtu', proxy['mtu']);
  add('keepalive', proxy['persistent-keepalive']);
  if (proxy['reserved'] case final List reserved) {
    query['reserved'] = reserved.join(',');
  }
  if (proxy['allowed-ips'] case final List allowedIps) {
    query['allowedips'] = allowedIps.join(',');
  }
  if (proxy['dns'] case final List dns) query['dns'] = dns.join(',');
  if (proxy['amnezia-wg-option'] case final Map amnezia) {
    for (final entry in amnezia.entries) {
      query[entry.key.toString()] = entry.value.toString();
    }
  }
  final host = server.contains(':') ? '[$server]' : server;
  final name = Uri.encodeComponent(proxy['name']?.toString() ?? 'WireGuard');
  final params = query.entries
      .map((e) => '${e.key}=${Uri.encodeComponent(e.value)}')
      .join('&');
  return 'wireguard://${Uri.encodeComponent(privateKey)}'
      '@$host:${proxy['port'] ?? 51820}?$params#$name';
}

String? _decoded(String value) {
  if (value.isEmpty) return null;
  try {
    final decoded = Uri.decodeComponent(value).trim();
    return decoded.isEmpty ? null : decoded;
  } catch (_) {
    return value;
  }
}

List<String> _list(String? value) => [
  if (value != null)
    for (final part in value.split(','))
      if (part.trim().isNotEmpty) part.trim(),
];

List<int>? _reserved(String? value) {
  if (value == null) return null;
  final numbers = [
    for (final part in value.split(',')) ?int.tryParse(part.trim()),
  ];
  if (numbers.isNotEmpty) return numbers;
  try {
    final bytes = base64Decode(base64.normalize(value));
    return bytes.isEmpty ? null : bytes;
  } catch (_) {
    return null;
  }
}
