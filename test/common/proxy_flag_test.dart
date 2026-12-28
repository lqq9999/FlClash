import 'dart:async';

import 'package:fl_clash/common/exit_geo.dart';
import 'package:fl_clash/common/proxy_flag.dart';
import 'package:test/test.dart';

void main() {
  group('detectRegionCode', () {
    test('Chinese, English, city and code names hit', () {
      expect(detectRegionCode('香港 01'), 'HK');
      expect(detectRegionCode('Tokyo-2'), 'JP');
      expect(detectRegionCode('US-West 3'), 'US');
      expect(detectRegionCode('[SG] 狮城'), 'SG');
      expect(detectRegionCode('罗马尼亚3'), 'RO');
      expect(detectRegionCode('法兰克福'), 'DE');
    });

    test('all countries present, chile included', () {
      expect(proxyRegions.length, 249);
      expect(detectRegionCode('智利 01'), 'CL');
      expect(detectRegionCode('Chile-Santiago'), 'CL');
      expect(detectRegionCode('[CL] node'), 'CL');
      expect(proxyRegionOf('CL')?.continent, '美洲');
      expect(proxyRegionContinents, ['亚洲', '美洲', '欧洲', '大洋洲', '非洲']);
      expect(commonProxyRegionCodes.length, 30);
    });

    test('lookalike names resolve to the longer name', () {
      expect(detectRegionCode('赤道几内亚1'), 'GQ');
      expect(detectRegionCode('几内亚比绍1'), 'GW');
      expect(detectRegionCode('几内亚1'), 'GN');
      expect(detectRegionCode('尼日利亚1'), 'NG');
      expect(detectRegionCode('尼日尔1'), 'NE');
      expect(detectRegionCode('南苏丹1'), 'SS');
      expect(detectRegionCode('苏丹1'), 'SD');
      expect(detectRegionCode('刚果民主共和国1'), 'CD');
      expect(detectRegionCode('刚果共和国1'), 'CG');
      expect(detectRegionCode('朝鲜1'), 'KP');
      expect(detectRegionCode('韩国1'), 'KR');
      expect(detectRegionCode('北爱尔兰1'), 'GB');
      expect(detectRegionCode('爱尔兰1'), 'IE');
      expect(detectRegionCode('印度尼西亚1'), 'ID');
      expect(detectRegionCode('印度1'), 'IN');
      expect(detectRegionCode('Equatorial Guinea'), 'GQ');
      expect(detectRegionCode('South Sudan'), 'SS');
      expect(detectRegionCode('North Korea'), 'KP');
      expect(detectRegionCode('Dominican Republic'), 'DO');
      expect(detectRegionCode('Dominica'), 'DM');
    });

    test('original thirty still detect by label', () {
      for (final code in commonProxyRegionCodes) {
        final region = proxyRegionOf(code)!;
        expect(detectRegionCode('${region.label}1'), code, reason: code);
      }
    });

    test('lowercase english-word codes do not match', () {
      expect(detectRegionCode('best in class'), isNull);
      expect(detectRegionCode('node it 01'), isNull);
      expect(detectRegionCode('[IN] node'), 'IN');
      expect(detectRegionCode('hk-01'), 'HK');
    });

    test('codes do not bite into unrelated words', () {
      expect(detectRegionCode('Australia-1'), 'AU');
      expect(detectRegionCode('TrustNode'), isNull);
      expect(detectRegionCode('SingaporeX'), 'SG');
      expect(detectRegionCode('Node-01'), isNull);
    });
  });

  group('proxyDisplayName', () {
    test('adds a flag only when the name has none', () {
      expect(proxyDisplayName('日本1'), '🇯🇵? 日本1');
      expect(proxyDisplayName('🇯🇵 日本1'), '🇯🇵 日本1');
      expect(proxyDisplayName('节点 🇺🇸 2'), '节点 🇺🇸 2');
      expect(proxyDisplayName('Node-01'), 'Node-01');
    });

    test('info entries never get a flag', () {
      expect(proxyDisplayName('剩余流量：100GB'), '剩余流量：100GB');
      expect(proxyDisplayName('到期时间 2027-01-01'), '到期时间 2027-01-01');
      expect(needsExitFlagLookup('官网 example.com'), isFalse);
    });

    test('manual pick wins, empty means no flag, auto is last', () {
      expect(proxyDisplayName('日本1', manualCode: 'US'), '🇺🇸👆 日本1');
      expect(proxyDisplayName('日本1', manualCode: ''), '日本1');
      // Exit-IP star, name-detected question mark, manual hand, embedded none.
      expect(proxyDisplayName('Node-01', autoCode: 'RO'), '🇷🇴★ Node-01');
      expect(
        proxyDisplayName('Node-01', manualCode: 'JP', autoCode: 'RO'),
        '🇯🇵👆 Node-01',
      );
      expect(
        proxyDisplayName('日本1', autoCode: 'RO'),
        '🇯🇵? 日本1',
      );
      // Restoring automatic recognition is manualCode back to null,
      // so an exit-IP answer shows its star again.
      expect(proxyDisplayName('日本1'), '🇯🇵? 日本1');
      expect(proxyDisplayName('Node-01', autoCode: 'CL'), '🇨🇱★ Node-01');
    });

    test('auto off hides automatic flags but keeps manual picks', () {
      expect(proxyDisplayName('日本1', autoEnabled: false), '日本1');
      expect(
        proxyDisplayName('Node-01', autoCode: 'RO', autoEnabled: false),
        'Node-01',
      );
      expect(
        proxyDisplayName('日本1', manualCode: 'US', autoEnabled: false),
        '🇺🇸👆 日本1',
      );
      expect(
        proxyDisplayName('日本1', manualCode: '', autoEnabled: false),
        '日本1',
      );
      expect(needsExitFlagLookup('Node-01', autoEnabled: false), isFalse);
      expect(needsExitFlagLookup('Node-01', autoEnabled: true), isTrue);
    });

    test('exit lookup only for unplaced real names', () {
      expect(needsExitFlagLookup('Node-01'), isTrue);
      expect(needsExitFlagLookup('日本1'), isFalse);
      expect(needsExitFlagLookup('🇯🇵 Node'), isFalse);
      expect(needsExitFlagLookup('Node-01', manualCode: ''), isFalse);
      expect(needsExitFlagLookup('Node-01', autoCode: 'JP'), isFalse);
    });
  });

  group('FlagLookupQueue', () {
    test('dedupes, answers once, records, never re-asks', () async {
      final auto = <String, String>{};
      final batches = <List<String>>[];
      final queue = FlagLookupQueue(
        needsLookup: (name) => needsExitFlagLookup(name, autoCode: auto[name]),
        lookupBatch: (names) async {
          batches.add(names);
          return {for (final name in names) name: 'JP'};
        },
        record: (name, code) async => auto[name] = code,
      );
      queue.enqueue(['Node-01', 'Node-01', '日本1', 'Node-02']);
      await Future<void>.delayed(Duration.zero);
      expect(batches, [
        ['Node-01', 'Node-02'],
      ]);
      expect(auto, {'Node-01': 'JP', 'Node-02': 'JP'});
      queue.enqueue(['Node-01', 'Node-02']);
      await Future<void>.delayed(Duration.zero);
      expect(batches.length, 1);
    });

    test('manual pick during lookup is not overwritten', () async {
      final manual = <String, String>{};
      final auto = <String, String>{};
      final gate = Completer<void>();
      final queue = FlagLookupQueue(
        needsLookup: (name) => needsExitFlagLookup(
          name,
          manualCode: manual[name],
          autoCode: auto[name],
        ),
        lookupBatch: (names) async {
          await gate.future;
          return {for (final name in names) name: 'JP'};
        },
        record: (name, code) async => auto[name] = code,
      );
      queue.enqueue(['Node-01']);
      manual['Node-01'] = 'US';
      gate.complete();
      await Future<void>.delayed(Duration.zero);
      expect(auto, isEmpty);
    });

    test('aborted batch retries later, failure is remembered', () async {
      var attempts = 0;
      final queue = FlagLookupQueue(
        needsLookup: (name) => needsExitFlagLookup(name),
        lookupBatch: (names) async {
          attempts++;
          if (attempts == 1) throw StateError('vpn off');
          return const {};
        },
        record: (name, code) async {},
      );
      queue.enqueue(['Node-01']);
      await Future<void>.delayed(Duration.zero);
      expect(queue.pending, ['Node-01']);
      queue.enqueue(['Node-01']);
      await Future<void>.delayed(Duration.zero);
      expect(attempts, 2);
      queue.enqueue(['Node-01']);
      await Future<void>.delayed(Duration.zero);
      expect(attempts, 2);
      queue.forget('Node-01');
      queue.enqueue(['Node-01']);
      await Future<void>.delayed(Duration.zero);
      expect(attempts, 3);
    });
  });
  group('proxyNodeSubtitle', () {
    test('tested speed shows, untested leaves no placeholder', () {
      expect(
        proxyNodeSubtitle(delay: 346, speed: 12.04, type: 'Vless'),
        '346 ms · 12.0MB/s · Vless',
      );
      expect(proxyNodeSubtitle(delay: 196, type: 'Vless'), '196 ms · Vless');
      expect(
        proxyNodeSubtitle(delay: -1, speed: 0, type: 'Trojan', extra: '配置自带'),
        '超时 · 测速失败 · Trojan · 配置自带',
      );
      expect(proxyNodeSubtitle(delay: 0), '未测延迟');
    });
  });

  group('ExitGeo json', () {
    test('round trips and renders place text', () {
      const geo = ExitGeo(
        ip: '203.0.113.7',
        country: 'United States',
        countryCode: 'US',
        region: 'California',
        city: 'Los Angeles',
        cleanliness: ExitCleanliness(CleanlinessGrade.fair, '机房 IP'),
      );
      final restored = ExitGeo.fromJson(geo.toJson());
      expect(restored?.countryCode, 'US');
      expect(restored?.cleanliness?.grade, CleanlinessGrade.fair);
      expect(restored?.placeText, contains('Los Angeles'));
      expect(restored?.placeText, contains('一般'));
      expect(ExitGeo.fromJson(null), isNull);
      expect(ExitGeo.fromJson({'country': 'x'}), isNull);
    });
  });
}
