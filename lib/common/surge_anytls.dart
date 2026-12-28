/// Surge-style AnyTLS lines, which the Core's link decoder does not
/// read, parsed into a Clash proxy definition here.
///
/// Two shapes circulate: `anytls=<host>:<port>, password=…, tag=…`
/// (Shadowrocket export) and `Name = anytls, <host>, <port>, …`
/// (Surge profile). Unknown parameters are ignored, not fatal.
Map<String, dynamic>? parseSurgeAnytlsLine(String line) {
  final segments = <String>[];
  for (final part in line.trim().split(',')) {
    final segment = part.trim();
    if (segment.isEmpty) continue;
    if (!segment.contains('=') &&
        segments.isNotEmpty &&
        RegExp(
          r'^(tag|name|remark|password)\s*=',
          caseSensitive: false,
        ).hasMatch(segments.last)) {
      segments[segments.length - 1] = '${segments.last},$segment';
    } else {
      segments.add(segment);
    }
  }
  if (segments.length < 2) return null;
  final head = segments.first;
  String? name;
  String? server;
  int? port;
  var paramsFrom = 1;
  final headSplit = head.indexOf('=');
  if (headSplit > 0 &&
      head.substring(0, headSplit).trim().toLowerCase() == 'anytls') {
    final hostPort = head.substring(headSplit + 1).trim();
    final colon = hostPort.lastIndexOf(':');
    if (colon <= 0) return null;
    server = hostPort.substring(0, colon).trim();
    port = int.tryParse(hostPort.substring(colon + 1).trim());
  } else if (segments.length >= 3 &&
      headSplit > 0 &&
      head.substring(headSplit + 1).trim().toLowerCase() == 'anytls') {
    name = head.substring(0, headSplit).trim();
    server = segments[1].trim();
    port = int.tryParse(segments[2].trim());
    paramsFrom = 3;
  } else {
    return null;
  }
  if (server.startsWith('[') && server.endsWith(']')) {
    server = server.substring(1, server.length - 1);
  }
  if (server.isEmpty || port == null || port <= 0 || port > 65535) {
    return null;
  }
  final params = <String, String>{};
  for (final segment in segments.skip(paramsFrom)) {
    final split = segment.indexOf('=');
    if (split <= 0) continue;
    params[segment.substring(0, split).trim().toLowerCase()] = segment
        .substring(split + 1)
        .trim();
  }
  final password = params['password'];
  if (password == null || password.isEmpty) return null;
  bool? flag(List<String> keys) {
    for (final key in keys) {
      final value = params[key]?.toLowerCase();
      if (value == 'true' || value == '1') return true;
      if (value == 'false' || value == '0') return false;
    }
    return null;
  }

  String? text(List<String> keys) {
    for (final key in keys) {
      final value = params[key]?.trim();
      if (value != null && value.isNotEmpty) return value;
    }
    return null;
  }

  final proxy = <String, dynamic>{
    'name': text(['tag', 'name', 'remark']) ?? name ?? server,
    'type': 'anytls',
    'server': server,
    'port': port,
    'password': password,
  };
  final sni = text(['tls-host', 'sni', 'host', 'servername']);
  if (sni != null) proxy['sni'] = sni;
  final verify = flag(['tls-verification', 'tls-verify']);
  final skipVerify =
      flag(['skip-cert-verify', 'allowinsecure', 'insecure']) ??
      (verify == null ? null : !verify);
  if (skipVerify != null) proxy['skip-cert-verify'] = skipVerify;
  final udp = flag(['udp-relay', 'udp']);
  if (udp != null) proxy['udp'] = udp;
  final fastOpen = flag(['fast-open', 'tfo']);
  if (fastOpen != null) proxy['tfo'] = fastOpen;
  final alpn = text(['alpn']);
  if (alpn != null) {
    proxy['alpn'] = [
      for (final part in alpn.split(';'))
        if (part.trim().isNotEmpty) part.trim(),
    ];
  }
  final fingerprint = text(['client-fingerprint', 'fp']);
  if (fingerprint != null) proxy['client-fingerprint'] = fingerprint;
  return proxy;
}
