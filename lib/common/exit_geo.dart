import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'speed_test.dart';

/// Where a node's traffic actually exits, as a geo service sees it.
class ExitGeo {
  const ExitGeo({
    required this.ip,
    this.country,
    this.region,
    this.city,
    this.isp,
    this.timezone,
  });

  final String ip;
  final String? country;
  final String? region;
  final String? city;
  final String? isp;
  final String? timezone;
}

/// [failure] is null only when the lookup was cancelled.
class ExitGeoResult {
  const ExitGeoResult.success(this.geo) : failure = null;
  const ExitGeoResult.failed(this.failure) : geo = null;
  const ExitGeoResult.stopped() : geo = null, failure = null;

  final ExitGeo? geo;
  final String? failure;
}

String? _text(Object? value) {
  if (value is! String) return null;
  final text = value.trim();
  return text.isEmpty ? null : text;
}

Map<String, dynamic> _object(Object? value) {
  return value is Map<String, dynamic> ? value : const {};
}

ExitGeo? _fromIpWho(Map<String, dynamic> json) {
  final ip = _text(json['ip']);
  if (json['success'] != true || ip == null) return null;
  final connection = _object(json['connection']);
  final timezone = _object(json['timezone']);
  return ExitGeo(
    ip: ip,
    country: _text(json['country']),
    region: _text(json['region']),
    city: _text(json['city']),
    isp: _text(connection['isp']) ?? _text(connection['org']),
    timezone: _text(timezone['id']),
  );
}

ExitGeo? _fromIpQuery(Map<String, dynamic> json) {
  final ip = _text(json['ip']);
  if (ip == null) return null;
  final location = _object(json['location']);
  final isp = _object(json['isp']);
  return ExitGeo(
    ip: ip,
    country: _text(location['country']),
    region: _text(location['state']),
    city: _text(location['city']),
    isp: _text(isp['isp']) ?? _text(isp['org']),
    timezone: _text(location['timezone']),
  );
}

const _geoSources = [
  ('ipwho.is', 'https://ipwho.is/', _fromIpWho),
  ('ipquery.io', 'https://api.ipquery.io/?format=json', _fromIpQuery),
];

Future<ExitGeoResult> _queryGeoSource(
  int port,
  String url,
  ExitGeo? Function(Map<String, dynamic>) parse,
  bool Function() isCancelled,
) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 10)
    ..findProxy = (_) => 'PROXY 127.0.0.1:$port';
  final guard = Timer.periodic(const Duration(milliseconds: 100), (_) {
    if (isCancelled()) client.close(force: true);
  });
  try {
    final request = await client
        .getUrl(Uri.parse(url))
        .timeout(const Duration(seconds: 10));
    request.headers.set(
      HttpHeaders.userAgentHeader,
      'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/126.0 Mobile Safari/537.36',
    );
    final response = await request.close().timeout(
      const Duration(seconds: 10),
    );
    if (response.statusCode != HttpStatus.ok) {
      return ExitGeoResult.failed('HTTP ${response.statusCode}');
    }
    final body = await response
        .transform(utf8.decoder)
        .join()
        .timeout(const Duration(seconds: 10));
    final json = jsonDecode(body);
    final geo = json is Map<String, dynamic> ? parse(json) : null;
    if (geo == null) return const ExitGeoResult.failed('接口没返回结果');
    return ExitGeoResult.success(geo);
  } catch (error) {
    if (isCancelled()) return const ExitGeoResult.stopped();
    return ExitGeoResult.failed(probeFailureReason(error));
  } finally {
    guard.cancel();
    client.close(force: true);
  }
}

/// Exit geo through the loopback listener on [port]: ipwho.is first,
/// ipquery.io once when it fails.
Future<ExitGeoResult> fetchExitGeo(
  int port, {
  required bool Function() isCancelled,
}) async {
  String? firstFailure;
  for (final (name, url, parse) in _geoSources) {
    if (isCancelled()) return const ExitGeoResult.stopped();
    final result = await _queryGeoSource(port, url, parse, isCancelled);
    if (result.geo != null || result.failure == null) return result;
    if (firstFailure == null) {
      firstFailure = result.failure;
    } else {
      final second = result.failure!;
      return ExitGeoResult.failed(
        firstFailure == second
            ? '$firstFailure（两个接口都失败）'
            : 'ipwho.is：$firstFailure；$name：$second',
      );
    }
  }
  return ExitGeoResult.failed(firstFailure ?? '未知原因');
}
