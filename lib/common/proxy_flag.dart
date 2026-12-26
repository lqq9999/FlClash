import 'dart:async';

import 'exit_geo.dart';

/// One region a proxy name can be recognised as, for the flag shown
/// in front of its display name. Patterns follow the upstream filter
/// style: Chinese and English names and cities as plain words, the
/// two-letter code only between non-letters so it cannot bite into
/// an unrelated word.
class ProxyRegion {
  const ProxyRegion(this.code, this.label, this.pattern);

  final String code;
  final String label;
  final String pattern;

  RegExp get regex => RegExp(pattern, caseSensitive: false);

  String get flag => flagEmoji(code);
}

const proxyRegions = <ProxyRegion>[
  ProxyRegion('HK', '香港', r'港|(?<![a-z])hk(?![a-z])|hong\s*kong'),
  ProxyRegion(
    'TW',
    '台湾',
    r'台湾|台灣|台北|新北|彰化|(?<![a-z])tw(?![a-z])|taiwan|taipei',
  ),
  ProxyRegion(
    'JP',
    '日本',
    r'日本|东京|東京|大阪|埼玉|(?<![a-z])jp(?![a-z])|japan|tokyo|osaka',
  ),
  ProxyRegion('SG', '新加坡', r'新加坡|狮城|獅城|(?<![a-z])sg(?![a-z])|singapore'),
  ProxyRegion(
    'US',
    '美国',
    r'美国|美國|美西|美东|美東|洛杉矶|洛杉磯|圣何塞|聖何塞|西雅图|西雅圖'
        r'|硅谷|矽谷|纽约|紐約|芝加哥|达拉斯|達拉斯|(?<![a-z])usa?(?![a-z])'
        r'|united\s*states|los\s*angeles|san\s*jose|seattle|new\s*york',
  ),
  ProxyRegion('KR', '韩国', r'韩国|韓國|首尔|首爾|(?<![a-z])kr(?![a-z])|korea|seoul'),
  ProxyRegion(
    'GB',
    '英国',
    r'英国|英國|伦敦|倫敦|(?<![a-z])(uk|gb)(?![a-z])'
        r'|united\s*kingdom|britain|london',
  ),
  ProxyRegion(
    'DE',
    '德国',
    r'德国|德國|法兰克福|法蘭克福|(?<![a-z])de(?![a-z])|germany|frankfurt',
  ),
  ProxyRegion('FR', '法国', r'法国|法國|巴黎|(?<![a-z])fr(?![a-z])|france|paris'),
  ProxyRegion(
    'NL',
    '荷兰',
    r'荷兰|荷蘭|阿姆斯特丹|(?<![a-z])nl(?![a-z])|netherlands|amsterdam',
  ),
  ProxyRegion(
    'CA',
    '加拿大',
    r'加拿大|多伦多|多倫多|温哥华|溫哥華|(?<![a-z])ca(?![a-z])'
        r'|canada|toronto|vancouver',
  ),
  ProxyRegion(
    'AU',
    '澳大利亚',
    r'澳大利亚|澳大利亞|澳洲|悉尼|墨尔本|墨爾本|(?<![a-z])au(?![a-z])'
        r'|australia|sydney|melbourne',
  ),
  ProxyRegion('RU', '俄罗斯', r'俄罗斯|俄羅斯|莫斯科|(?<![a-z])ru(?![a-z])|russia|moscow'),
  ProxyRegion('IN', '印度', r'印度|孟买|孟買|(?<![a-z])in(?![a-z])|india|mumbai'),
  ProxyRegion('TH', '泰国', r'泰国|泰國|曼谷|(?<![a-z])th(?![a-z])|thailand|bangkok'),
  ProxyRegion('VN', '越南', r'越南|胡志明|(?<![a-z])vn(?![a-z])|vietnam'),
  ProxyRegion(
    'MY',
    '马来西亚',
    r'马来西亚|馬來西亞|大马|大馬|吉隆坡|(?<![a-z])my(?![a-z])|malaysia',
  ),
  ProxyRegion(
    'PH',
    '菲律宾',
    r'菲律宾|菲律賓|马尼拉|馬尼拉|(?<![a-z])ph(?![a-z])|philippines|manila',
  ),
  ProxyRegion(
    'ID',
    '印度尼西亚',
    r'印度尼西亚|印度尼西亞|印尼|雅加达|雅加達|(?<![a-z])id(?![a-z])'
        r'|indonesia|jakarta',
  ),
  ProxyRegion(
    'TR',
    '土耳其',
    r'土耳其|伊斯坦布尔|伊斯坦堡|(?<![a-z])tr(?![a-z])|turkey|istanbul',
  ),
  ProxyRegion('BR', '巴西', r'巴西|圣保罗|聖保羅|(?<![a-z])br(?![a-z])|brazil'),
  ProxyRegion('AR', '阿根廷', r'阿根廷|(?<![a-z])ar(?![a-z])|argentina'),
  ProxyRegion(
    'CH',
    '瑞士',
    r'瑞士|苏黎世|蘇黎世|(?<![a-z])ch(?![a-z])|switzerland|zurich',
  ),
  ProxyRegion(
    'SE',
    '瑞典',
    r'瑞典|斯德哥尔摩|斯德哥爾摩|(?<![a-z])se(?![a-z])|sweden|stockholm',
  ),
  ProxyRegion('ES', '西班牙', r'西班牙|马德里|馬德里|(?<![a-z])es(?![a-z])|spain|madrid'),
  ProxyRegion('IT', '意大利', r'意大利|米兰|米蘭|(?<![a-z])it(?![a-z])|italy|milan'),
  ProxyRegion('PL', '波兰', r'波兰|波蘭|华沙|華沙|(?<![a-z])pl(?![a-z])|poland|warsaw'),
  ProxyRegion(
    'UA',
    '乌克兰',
    r'乌克兰|烏克蘭|基辅|基輔|(?<![a-z])ua(?![a-z])|ukraine|kyiv|kiev',
  ),
  ProxyRegion(
    'RO',
    '罗马尼亚',
    r'罗马尼亚|羅馬尼亞|布加勒斯特|(?<![a-z])ro(?![a-z])|romania|bucharest',
  ),
  ProxyRegion('CN', '中国', r'中国|中國|上海|北京|深圳|广州|廣州|(?<![a-z])cn(?![a-z])|china'),
];

ProxyRegion? proxyRegionOf(String? code) {
  if (code == null) return null;
  for (final region in proxyRegions) {
    if (region.code == code) return region;
  }
  return null;
}

/// A regional-indicator pair anywhere in the name counts as flagged.
final _flagPattern = RegExp(r'[\u{1F1E6}-\u{1F1FF}]{2}', unicode: true);

bool hasFlagEmoji(String name) => _flagPattern.hasMatch(name);

/// Subscription bookkeeping entries, never real exits.
final _infoPattern = RegExp(
  r'剩余|剩餘|已用|流量\s*[:：]|到期|过期|過期|有效期|重置|官网|官網|网址|網址'
  r'|域名|公告|套餐|客服|群组|群組|频道|頻道|traffic|remaining|expir|reset'
  r'|website|telegram|(?<![a-z])tg(?![a-z])',
  caseSensitive: false,
);

bool isInfoProxyName(String name) => _infoPattern.hasMatch(name);

/// Region code read off the name itself, null when nothing matches.
/// Info entries and already-flagged names are the caller's concern.
String? detectRegionCode(String name) {
  for (final region in proxyRegions) {
    if (region.regex.hasMatch(name)) return region.code;
  }
  return null;
}

/// Display name with its flag. The real name never changes: a manual
/// pick wins ([manualCode] '' means no flag at all), then the name's
/// own flag, then name detection, then the exit-IP result in
/// [autoCode]. Info entries never get a flag.
String proxyDisplayName(
  String name, {
  String? manualCode,
  String? autoCode,
  bool autoEnabled = true,
}) {
  if (manualCode != null) {
    final flag = flagEmoji(manualCode);
    return flag.isEmpty ? name : '$flag $name';
  }
  if (!autoEnabled) return name;
  if (hasFlagEmoji(name) || isInfoProxyName(name)) return name;
  final code = detectRegionCode(name) ?? autoCode;
  final flag = flagEmoji(code);
  return flag.isEmpty ? name : '$flag $name';
}

/// Whether the exit-IP fallback still owes this name an answer.
bool needsExitFlagLookup(
  String name, {
  String? manualCode,
  String? autoCode,
  bool autoEnabled = true,
}) {
  return autoEnabled &&
      manualCode == null &&
      autoCode == null &&
      !hasFlagEmoji(name) &&
      !isInfoProxyName(name) &&
      detectRegionCode(name) == null;
}

/// Sequential exit-IP flag lookups for one batch at a time. Names
/// queue deduplicated; a name that answered or failed is not asked
/// again this session unless [forget] clears it (manual restore).
/// [lookupBatch] receives the whole pending batch so the caller can
/// inject every listener in one config apply, then answer one by
/// one; it returns the codes it found, keyed by name.
class FlagLookupQueue {
  FlagLookupQueue({
    required this.needsLookup,
    required this.lookupBatch,
    required this.record,
  });

  final bool Function(String name) needsLookup;
  final Future<Map<String, String>> Function(List<String> names) lookupBatch;
  final Future<void> Function(String name, String code) record;

  final _pending = <String>[];
  final _attempted = <String>{};
  var _running = false;

  bool get isRunning => _running;
  List<String> get pending => List.unmodifiable(_pending);

  void forget(String name) => _attempted.remove(name);

  void enqueue(Iterable<String> names) {
    for (final name in names) {
      if (_attempted.contains(name) || _pending.contains(name)) continue;
      if (!needsLookup(name)) continue;
      _pending.add(name);
    }
    if (_pending.isNotEmpty) unawaited(_drain());
  }

  Future<void> _drain() async {
    if (_running) return;
    _running = true;
    try {
      while (_pending.isNotEmpty) {
        final batch = [
          for (final name in _pending)
            if (needsLookup(name)) name,
        ].take(30).toList();
        _pending.removeWhere(batch.contains);
        if (batch.isEmpty) break;
        _attempted.addAll(batch);
        Map<String, String> found;
        try {
          found = await lookupBatch(batch);
        } catch (_) {
          // Aborted (VPN off, profile switched, busy): not an
          // answer, so the batch goes back for a later retry.
          _attempted.removeAll(batch);
          _pending.insertAll(0, batch);
          break;
        }
        for (final entry in found.entries) {
          if (batch.contains(entry.key) && needsLookup(entry.key)) {
            await record(entry.key, entry.value);
          }
        }
      }
    } finally {
      _running = false;
    }
  }
}

/// Node list subtitle: delay, speed when tested, protocol. An
/// untested speed leaves no placeholder behind.
String proxyNodeSubtitle({
  required int delay,
  double? speed,
  String? type,
  String? extra,
}) {
  return [
    delay > 0
        ? '$delay ms'
        : delay < 0
        ? '超时'
        : '未测延迟',
    if (speed != null)
      speed > 0 ? '${speed.toStringAsFixed(1)}MB/s' : '测速失败',
    if (type != null && type.isNotEmpty) type,
    if (extra != null && extra.isNotEmpty) extra,
  ].join(' · ');
}
