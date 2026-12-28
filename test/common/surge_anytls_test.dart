import 'package:fl_clash/common/node_extract.dart';
import 'package:fl_clash/common/surge_anytls.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('parseSurgeAnytlsLine', () {
    test('shadowrocket shape maps every field', () {
      final proxy = parseSurgeAnytlsLine(
        'anytls=example.com:20002, password=fake-pass, over-tls=true, '
        'tls-verification=false, tls-host=example.com, fast-open=false, '
        'udp-relay=true, tag=台湾[0.1]',
      );
      expect(proxy, {
        'name': '台湾[0.1]',
        'type': 'anytls',
        'server': 'example.com',
        'port': 20002,
        'password': 'fake-pass',
        'sni': 'example.com',
        'skip-cert-verify': true,
        'udp': true,
        'tfo': false,
      });
    });

    test('surge profile shape, verification on', () {
      final proxy = parseSurgeAnytlsLine(
        'HK Node = anytls, hk.example.com, 443, password=fake, '
        'tls-verification=true, udp-relay=false',
      );
      expect(proxy?['name'], 'HK Node');
      expect(proxy?['server'], 'hk.example.com');
      expect(proxy?['port'], 443);
      expect(proxy?['skip-cert-verify'], isFalse);
      expect(proxy?['udp'], isFalse);
    });

    test('no tag falls back to server, unknown params ignored', () {
      final proxy = parseSurgeAnytlsLine(
        'anytls=1.2.3.4:8443, password=fake, whatever=1, alpn=h2;http/1.1',
      );
      expect(proxy?['name'], '1.2.3.4');
      expect(proxy?['alpn'], ['h2', 'http/1.1']);
      expect(proxy?.containsKey('whatever'), isFalse);
    });

    test('not a surge anytls line', () {
      expect(parseSurgeAnytlsLine('ss://a@1.2.3.4:8388#HK'), isNull);
      expect(parseSurgeAnytlsLine('anytls=example.com:443'), isNull);
      expect(
        parseSurgeAnytlsLine('anytls=example.com:notaport, password=x'),
        isNull,
      );
      expect(parseSurgeAnytlsLine('hello world'), isNull);
    });
  });

  group('extractNodes with surge lines', () {
    test('several surge lines, mixed with a share link', () {
      final result = extractNodes(
        'anytls=a.example.com:443, password=fake1, tag=A\n'
        'anytls=b.example.com:8443, password=fake2, tag=B\n'
        'ss://a@1.2.3.4:8388#HK',
      );
      expect(result.proxies, hasLength(2));
      expect(result.proxies.map((p) => p['name']), ['A', 'B']);
      expect(result.links, hasLength(1));
    });
  });
}
