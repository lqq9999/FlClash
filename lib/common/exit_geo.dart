import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'speed_test.dart';

enum CleanlinessGrade { clean, fair, dirty }

/// Voted cleanliness of an exit IP, with the basis shown to the user.
class ExitCleanliness {
  const ExitCleanliness(this.grade, this.detail);

  final CleanlinessGrade grade;
  final String detail;

  String get label => switch (grade) {
    CleanlinessGrade.clean => '干净',
    CleanlinessGrade.fair => '一般',
    CleanlinessGrade.dirty => '不干净',
  };
}

/// Where a node's traffic actually exits, as a geo service sees it.
class ExitGeo {
  const ExitGeo({
    required this.ip,
    this.country,
    this.countryCode,
    this.region,
    this.city,
    this.isp,
    this.timezone,
    this.connectionType,
    this.cleanliness,
  });

  final String ip;
  final String? country;
  final String? countryCode;
  final String? region;
  final String? city;
  final String? isp;
  final String? timezone;
  final String? connectionType;
  final ExitCleanliness? cleanliness;

  ExitGeo withCleanliness(ExitCleanliness? value) => ExitGeo(
    ip: ip,
    country: country,
    countryCode: countryCode,
    region: region,
    city: city,
    isp: isp,
    timezone: timezone,
    connectionType: connectionType,
    cleanliness: value,
  );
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
    countryCode: _text(json['country_code']),
    region: _text(json['region']),
    city: _text(json['city']),
    isp: _text(connection['isp']) ?? _text(connection['org']),
    timezone: _text(timezone['id']),
    connectionType: _text(connection['type']),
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
    countryCode: _text(location['country_code']),
    region: _text(location['state']),
    city: _text(location['city']),
    isp: _text(isp['isp']) ?? _text(isp['org']),
    timezone: _text(location['timezone']),
  );
}

/// Tallied risk votes; a source that failed simply abstains.
class RiskVotes {
  const RiskVotes({
    this.proxyVotes = 0,
    this.proxySources = 0,
    this.datacenterVotes = 0,
    this.datacenterSources = 0,
    this.riskScore,
    this.isMobile = false,
  });

  final int proxyVotes;
  final int proxySources;
  final int datacenterVotes;
  final int datacenterSources;
  final int? riskScore;
  final bool isMobile;
}

/// One source alone misjudges often, so proxy needs two votes to convict
/// and datacenter needs two of three; no votes at all falls back to the
/// ipwho.is connection type, and no basis at all hides the line.
ExitCleanliness? gradeCleanliness(RiskVotes votes, String? connectionType) {
  final risk = votes.riskScore;
  if (votes.proxySources == 0 && risk == null) {
    return switch (connectionType) {
      'hosting' => const ExitCleanliness(CleanlinessGrade.fair, '机房 IP'),
      'isp' => const ExitCleanliness(CleanlinessGrade.clean, '住宅 IP'),
      'business' => const ExitCleanliness(CleanlinessGrade.fair, '商业 IP'),
      _ => null,
    };
  }
  final datacenter =
      votes.datacenterVotes >= 2 ||
      (votes.datacenterSources == 1 && votes.datacenterVotes == 1);
  final grade = votes.proxyVotes >= 2 || (risk != null && risk >= 50)
      ? CleanlinessGrade.dirty
      : datacenter || votes.proxyVotes == 1 || (risk != null && risk >= 20)
          ? CleanlinessGrade.fair
          : CleanlinessGrade.clean;
  final marked = votes.proxyVotes > 0
      ? '${votes.proxySources} 家里 ${votes.proxyVotes} 家标记代理'
      : '${votes.proxySources} 家均未标记';
  final parts = grade == CleanlinessGrade.dirty
      ? [
          if (votes.proxyVotes > 0) marked,
          if (risk != null) '风险分 $risk',
        ]
      : [
          datacenter
              ? '机房 IP'
              : votes.isMobile
                  ? '移动网络'
                  : '住宅 IP',
          if (risk != null) '风险分 $risk',
          marked,
        ];
  return ExitCleanliness(grade, parts.join('，'));
}

const _geoSources = [
  ('ipwho.is', 'https://ipwho.is/', _fromIpWho),
  ('ipquery.io', 'https://api.ipquery.io/?format=json', _fromIpQuery),
];

/// (json, failure); both null means cancelled.
Future<(Map<String, dynamic>?, String?)> _fetchJson(
  int port,
  String url,
  bool Function() isCancelled,
  Duration timeout,
) async {
  final client = HttpClient()
    ..connectionTimeout = timeout
    ..findProxy = (_) => 'PROXY 127.0.0.1:$port';
  final guard = Timer.periodic(const Duration(milliseconds: 100), (_) {
    if (isCancelled()) client.close(force: true);
  });
  try {
    final request = await client.getUrl(Uri.parse(url)).timeout(timeout);
    request.headers.set(
      HttpHeaders.userAgentHeader,
      'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/126.0 Mobile Safari/537.36',
    );
    final response = await request.close().timeout(timeout);
    if (response.statusCode != HttpStatus.ok) {
      return (null, 'HTTP ${response.statusCode}');
    }
    final body = await response
        .transform(utf8.decoder)
        .join()
        .timeout(timeout);
    final json = jsonDecode(body);
    if (json is! Map<String, dynamic>) return (null, '接口没返回结果');
    return (json, null);
  } catch (error) {
    if (isCancelled()) return (null, null);
    return (null, probeFailureReason(error));
  } finally {
    guard.cancel();
    client.close(force: true);
  }
}

Future<ExitGeoResult> _queryGeoSource(
  int port,
  String url,
  ExitGeo? Function(Map<String, dynamic>) parse,
  bool Function() isCancelled,
) async {
  final (json, failure) = await _fetchJson(
    port,
    url,
    isCancelled,
    const Duration(seconds: 10),
  );
  if (json == null) {
    return failure == null
        ? const ExitGeoResult.stopped()
        : ExitGeoResult.failed(failure);
  }
  final geo = parse(json);
  if (geo == null) return const ExitGeoResult.failed('接口没返回结果');
  return ExitGeoResult.success(geo);
}

bool _flag(Object? value) => value == true || value == 'true';

/// Three free risk sources in parallel, queried by IP so an exit that
/// rotates mid-check cannot change the subject; failures abstain.
Future<RiskVotes> _fetchRiskVotes(
  int port,
  String ip,
  String? connectionType,
  bool Function() isCancelled,
) async {
  const timeout = Duration(seconds: 4);
  final encoded = Uri.encodeQueryComponent(ip);
  final results = await Future.wait([
    _fetchJson(
      port,
      'https://api.ipquery.io/$encoded?format=json',
      isCancelled,
      timeout,
    ),
    _fetchJson(
      port,
      'http://ip-api.com/json/$encoded?fields=status,proxy,hosting,mobile',
      isCancelled,
      timeout,
    ),
    _fetchJson(
      port,
      'https://api.ip2location.io/?ip=$encoded',
      isCancelled,
      timeout,
    ),
  ]);
  var proxyVotes = 0;
  var proxySources = 0;
  var datacenterVotes = connectionType == 'hosting' ? 1 : 0;
  var datacenterSources = connectionType == null ? 0 : 1;
  int? riskScore;
  var isMobile = false;
  final ipQuery = results[0].$1;
  if (ipQuery != null) {
    final risk = _object(ipQuery['risk']);
    if (risk.isNotEmpty) {
      proxySources++;
      datacenterSources++;
      if (_flag(risk['is_proxy']) ||
          _flag(risk['is_vpn']) ||
          _flag(risk['is_tor'])) {
        proxyVotes++;
      }
      if (_flag(risk['is_datacenter'])) datacenterVotes++;
      isMobile = _flag(risk['is_mobile']);
      final score = risk['risk_score'];
      if (score is num) riskScore = score.round();
    }
  }
  final ipApi = results[1].$1;
  if (ipApi != null && ipApi['status'] == 'success') {
    proxySources++;
    datacenterSources++;
    if (_flag(ipApi['proxy'])) proxyVotes++;
    if (_flag(ipApi['hosting'])) datacenterVotes++;
    isMobile = isMobile || _flag(ipApi['mobile']);
  }
  final ip2Location = results[2].$1;
  if (ip2Location != null && ip2Location.containsKey('is_proxy')) {
    proxySources++;
    if (_flag(ip2Location['is_proxy'])) proxyVotes++;
  }
  return RiskVotes(
    proxyVotes: proxyVotes,
    proxySources: proxySources,
    datacenterVotes: datacenterVotes,
    datacenterSources: datacenterSources,
    riskScore: riskScore,
    isMobile: isMobile,
  );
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
    if (result.failure == null && result.geo == null) return result;
    if (result.geo != null) {
      final geo = result.geo!;
      if (isCancelled()) return const ExitGeoResult.stopped();
      final votes = await _fetchRiskVotes(
        port,
        geo.ip,
        geo.connectionType,
        isCancelled,
      );
      if (isCancelled()) return const ExitGeoResult.stopped();
      return ExitGeoResult.success(
        geo.withCleanliness(gradeCleanliness(votes, geo.connectionType)),
      );
    }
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

/// Regional-indicator flag for an ISO country code, '' when unusable.
String flagEmoji(String? countryCode) {
  final code = countryCode?.trim().toUpperCase() ?? '';
  if (code.length != 2) return '';
  final units = code.codeUnits;
  if (units.any((unit) => unit < 0x41 || unit > 0x5A)) return '';
  return String.fromCharCodes([
    for (final unit in units) 0x1F1E6 + unit - 0x41,
  ]);
}
