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
    this.countryNote,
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

  /// How the sources voted on the country, null when only one answered.
  final String? countryNote;

  ExitGeo resolved({
    ExitCleanliness? cleanliness,
    String? country,
    String? countryCode,
    String? countryNote,
  }) => ExitGeo(
    ip: ip,
    country: country ?? this.country,
    countryCode: countryCode ?? this.countryCode,
    region: region,
    city: city,
    isp: isp,
    timezone: timezone,
    connectionType: connectionType,
    cleanliness: cleanliness,
    countryNote: countryNote,
  );

  Map<String, dynamic> toJson() => {
    'ip': ip,
    if (country != null) 'country': country,
    if (countryCode != null) 'countryCode': countryCode,
    if (region != null) 'region': region,
    if (city != null) 'city': city,
    if (isp != null) 'isp': isp,
    if (timezone != null) 'timezone': timezone,
    if (connectionType != null) 'connectionType': connectionType,
    if (cleanliness != null)
      'cleanliness': {
        'grade': cleanliness!.grade.name,
        'detail': cleanliness!.detail,
      },
    if (countryNote != null) 'countryNote': countryNote,
  };

  static ExitGeo? fromJson(Object? value) {
    if (value is! Map) return null;
    String? text(String key) {
      final raw = value[key];
      return raw is String && raw.isNotEmpty ? raw : null;
    }

    final ip = text('ip');
    if (ip == null) return null;
    ExitCleanliness? cleanliness;
    final rawCleanliness = value['cleanliness'];
    if (rawCleanliness is Map) {
      final grade = CleanlinessGrade.values
          .where((grade) => grade.name == rawCleanliness['grade'])
          .firstOrNull;
      final detail = rawCleanliness['detail'];
      if (grade != null && detail is String) {
        cleanliness = ExitCleanliness(grade, detail);
      }
    }
    return ExitGeo(
      ip: ip,
      country: text('country'),
      countryCode: text('countryCode'),
      region: text('region'),
      city: text('city'),
      isp: text('isp'),
      timezone: text('timezone'),
      connectionType: text('connectionType'),
      cleanliness: cleanliness,
      countryNote: text('countryNote'),
    );
  }

  /// Flag plus place, as shown on the node info sheet.
  String get placeText {
    final place = [
      country,
      region,
      city,
    ].nonNulls.where((part) => part.isNotEmpty).join(' · ');
    final flag = flagEmoji(countryCode);
    final head = [
      if (flag.isNotEmpty) flag,
      if (place.isNotEmpty) place else ip,
    ].join(' ');
    final grade = cleanliness?.label;
    return grade == null ? head : '$head（$grade）';
  }
}

/// One source's country call; a failed source simply abstains.
class CountryVote {
  const CountryVote(this.source, this.code, this.name);

  final String source;
  final String? code;
  final String? name;
}

class CountryResolution {
  const CountryResolution(this.code, this.name, this.note);

  final String? code;
  final String? name;
  final String? note;
}

String? _countryCode(String? code) {
  final value = code?.trim().toUpperCase() ?? '';
  if (value.length != 2 || value == 'ZZ') return null;
  return value.codeUnits.every((unit) => unit >= 0x41 && unit <= 0x5A)
      ? value
      : null;
}

/// Most votes win; a tie keeps the geo source's country.
CountryResolution resolveCountry(List<CountryVote> votes, String? fallback) {
  final valid = [
    for (final vote in votes)
      if (_countryCode(vote.code) != null)
        CountryVote(vote.source, _countryCode(vote.code), vote.name),
  ];
  if (valid.isEmpty) return const CountryResolution(null, null, null);
  final counts = <String, int>{};
  for (final vote in valid) {
    counts[vote.code!] = (counts[vote.code!] ?? 0) + 1;
  }
  final order = counts.keys.toList();
  final ranked = counts.entries.toList()
    ..sort((a, b) {
      final byCount = b.value.compareTo(a.value);
      return byCount != 0
          ? byCount
          : order.indexOf(a.key).compareTo(order.indexOf(b.key));
    });
  final tied = ranked.length > 1 && ranked[0].value == ranked[1].value;
  final winner = tied
      ? _countryCode(fallback) ?? ranked[0].key
      : ranked[0].key;
  String nameOf(String code) {
    for (final vote in valid) {
      if (vote.code == code && vote.name != null) return vote.name!;
    }
    return code;
  }
  final total = valid.length;
  if (total == 1) {
    return CountryResolution(winner, nameOf(winner), null);
  }
  if (ranked.length == 1) {
    return CountryResolution(winner, nameOf(winner), '$total 家一致');
  }
  if (tied) {
    final split = [
      for (final entry in ranked) '${nameOf(entry.key)} ${entry.value} 家',
    ].join('，');
    return CountryResolution(winner, nameOf(winner), '各家说法不一：$split');
  }
  final dissent = [
    for (final vote in valid)
      if (vote.code != winner) '${vote.source} 说是 ${nameOf(vote.code!)}',
  ].join('，');
  return CountryResolution(
    winner,
    nameOf(winner),
    '$total 家里 ${ranked[0].value} 家说是 ${nameOf(winner)}，$dissent',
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

/// Proxy needs a majority of at least two votes to convict and
/// datacenter a majority; no votes falls back to connection type.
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
  final datacenter = votes.datacenterVotes * 2 > votes.datacenterSources;
  final proxyMajority =
      votes.proxyVotes >= 2 && votes.proxyVotes * 2 > votes.proxySources;
  final grade = proxyMajority || (risk != null && risk >= 50)
      ? CleanlinessGrade.dirty
      : datacenter || votes.proxyVotes >= 1 || (risk != null && risk >= 20)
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

/// Six free sources in parallel by IP; failures abstain. ident.me only
/// answers for the caller, so its reply must name the same exit IP.
Future<(RiskVotes, List<CountryVote>)> _fetchRiskVotes(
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
      'http://ip-api.com/json/$encoded'
      '?fields=status,country,countryCode,proxy,hosting,mobile',
      isCancelled,
      timeout,
    ),
    _fetchJson(
      port,
      'https://api.ip2location.io/?ip=$encoded',
      isCancelled,
      timeout,
    ),
    _fetchJson(
      port,
      'https://iplocate.io/api/lookup/$encoded',
      isCancelled,
      timeout,
    ),
    _fetchJson(
      port,
      'https://proxycheck.io/v3/$encoded',
      isCancelled,
      timeout,
    ),
    _fetchJson(port, 'https://v4.ident.me/json', isCancelled, timeout),
  ]);
  var proxyVotes = 0;
  var proxySources = 0;
  var datacenterVotes = connectionType == 'hosting' ? 1 : 0;
  var datacenterSources = connectionType == null ? 0 : 1;
  int? riskScore;
  var isMobile = false;
  final countryVotes = <CountryVote>[];
  final ipQuery = results[0].$1;
  if (ipQuery != null) {
    final location = _object(ipQuery['location']);
    countryVotes.add(
      CountryVote(
        'ipquery.io',
        _text(location['country_code']),
        _text(location['country']),
      ),
    );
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
    countryVotes.add(
      CountryVote(
        'ip-api.com',
        _text(ipApi['countryCode']),
        _text(ipApi['country']),
      ),
    );
    proxySources++;
    datacenterSources++;
    if (_flag(ipApi['proxy'])) proxyVotes++;
    if (_flag(ipApi['hosting'])) datacenterVotes++;
    isMobile = isMobile || _flag(ipApi['mobile']);
  }
  final ip2Location = results[2].$1;
  if (ip2Location != null && ip2Location.containsKey('is_proxy')) {
    countryVotes.add(
      CountryVote(
        'ip2location.io',
        _text(ip2Location['country_code']),
        _text(ip2Location['country_name']),
      ),
    );
    proxySources++;
    if (_flag(ip2Location['is_proxy'])) proxyVotes++;
  }
  final ipLocate = results[3].$1;
  if (ipLocate != null && ipLocate['privacy'] is Map<String, dynamic>) {
    countryVotes.add(
      CountryVote(
        'iplocate.io',
        _text(ipLocate['country_code']),
        _text(ipLocate['country']),
      ),
    );
    final privacy = _object(ipLocate['privacy']);
    proxySources++;
    datacenterSources++;
    if (_flag(privacy['is_proxy']) ||
        _flag(privacy['is_vpn']) ||
        _flag(privacy['is_tor'])) {
      proxyVotes++;
    }
    if (_flag(privacy['is_hosting']) ||
        _object(ipLocate['asn'])['type'] == 'hosting') {
      datacenterVotes++;
    }
  }
  final proxyCheck = results[4].$1;
  if (proxyCheck != null &&
      (proxyCheck['status'] == 'ok' || proxyCheck['status'] == 'warning') &&
      proxyCheck[ip] is Map<String, dynamic>) {
    final result = _object(proxyCheck[ip]);
    final location = _object(result['location']);
    countryVotes.add(
      CountryVote(
        'proxycheck.io',
        _text(location['country_code']),
        _text(location['country_name']),
      ),
    );
    final detections = _object(result['detections']);
    final network = _object(result['network']);
    proxySources++;
    datacenterSources++;
    if (_flag(detections['proxy']) ||
        _flag(detections['vpn']) ||
        _flag(detections['tor'])) {
      proxyVotes++;
    }
    if (_flag(detections['hosting']) || network['type'] == 'Hosting') {
      datacenterVotes++;
    }
    isMobile = isMobile || network['type'] == 'Wireless';
  }
  final identMe = results[5].$1;
  if (identMe != null && identMe['ip'] == ip && identMe['type'] is String) {
    datacenterSources++;
    if (identMe['type'] == 'hosting') datacenterVotes++;
    isMobile = isMobile || identMe['type'] == 'mobile';
  }
  final votes = RiskVotes(
    proxyVotes: proxyVotes,
    proxySources: proxySources,
    datacenterVotes: datacenterVotes,
    datacenterSources: datacenterSources,
    riskScore: riskScore,
    isMobile: isMobile,
  );
  return (votes, countryVotes);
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
      final (votes, countryVotes) = await _fetchRiskVotes(
        port,
        geo.ip,
        geo.connectionType,
        isCancelled,
      );
      if (isCancelled()) return const ExitGeoResult.stopped();
      final allVotes = [
        if (!countryVotes.any((vote) => vote.source == name))
          CountryVote(name, geo.countryCode, geo.country),
        ...countryVotes,
      ];
      final country = resolveCountry(allVotes, geo.countryCode);
      return ExitGeoResult.success(
        geo.resolved(
          cleanliness: gradeCleanliness(votes, geo.connectionType),
          country: country.name,
          countryCode: country.code,
          countryNote: country.note,
        ),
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

/// Country code only, for the automatic flag fallback: one geo
/// source, no cleanliness voting, null when neither answers.
Future<String?> fetchExitCountryCode(
  int port, {
  required bool Function() isCancelled,
}) async {
  for (final (_, url, parse) in _geoSources) {
    if (isCancelled()) return null;
    final result = await _queryGeoSource(port, url, parse, isCancelled);
    final code = _countryCode(result.geo?.countryCode);
    if (code != null) return code;
    if (result.failure == null && result.geo == null) return null;
  }
  return null;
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
