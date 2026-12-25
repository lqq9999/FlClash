import 'package:fl_clash/common/node_extract.dart';
import 'package:fl_clash/common/wireguard_link.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('parseWireGuardLink', () {
    test('mainstream wireguard:// shape', () {
      final proxy = parseWireGuardLink(
        'wireguard://cHJpdmF0ZS1rZXktZXhhbXBsZS0wMDAwMDAwMDAwMDA%3D'
        '@wg.example.com:51820'
        '?publickey=cHVibGljLWtleS1leGFtcGxlLTAwMDAwMDAwMDAwMDA%3D'
        '&presharedkey=cHNrLWV4YW1wbGUtMDAwMDAwMDAwMDAwMDAwMDAwMDA%3D'
        '&address=172.16.0.2/32,fd01:5ca1:ab1e::2/128'
        '&mtu=1280&reserved=1,2,3&keepalive=25'
        '&allowedips=0.0.0.0/0,::/0&dns=1.1.1.1'
        '#%E6%97%A5%E6%9C%ACWG',
      );
      expect(proxy, isNotNull);
      expect(proxy!['name'], '日本WG');
      expect(proxy['type'], 'wireguard');
      expect(proxy['server'], 'wg.example.com');
      expect(proxy['port'], 51820);
      expect(
        proxy['private-key'],
        'cHJpdmF0ZS1rZXktZXhhbXBsZS0wMDAwMDAwMDAwMDA=',
      );
      expect(
        proxy['public-key'],
        'cHVibGljLWtleS1leGFtcGxlLTAwMDAwMDAwMDAwMDA=',
      );
      expect(
        proxy['pre-shared-key'],
        'cHNrLWV4YW1wbGUtMDAwMDAwMDAwMDAwMDAwMDAwMDA=',
      );
      expect(proxy['ip'], '172.16.0.2/32');
      expect(proxy['ipv6'], 'fd01:5ca1:ab1e::2/128');
      expect(proxy['mtu'], 1280);
      expect(proxy['reserved'], [1, 2, 3]);
      expect(proxy['persistent-keepalive'], 25);
      expect(proxy['allowed-ips'], ['0.0.0.0/0', '::/0']);
      expect(proxy['dns'], ['1.1.1.1']);
      expect(proxy['remote-dns-resolve'], isTrue);
      expect(proxy['udp'], isTrue);
    });

    test('wg:// with dashed aliases and amnezia params', () {
      final proxy = parseWireGuardLink(
        'wg://AAAA%2BBBBB%2FCCCC%3D@1.2.3.4'
        '?public-key=DDDD&address=10.0.0.2/32'
        '&jc=4&jmin=40&jmax=70&s1=10&h1=12345',
      );
      expect(proxy, isNotNull);
      expect(proxy!['port'], 51820);
      expect(proxy['private-key'], 'AAAA+BBBB/CCCC=');
      expect(proxy['public-key'], 'DDDD');
      expect(proxy['ip'], '10.0.0.2/32');
      expect(proxy['amnezia-wg-option'], {
        'jc': 4,
        'jmin': 40,
        'jmax': 70,
        's1': 10,
        'h1': 12345,
      });
    });

    test('missing keys or host is unreadable', () {
      expect(parseWireGuardLink('wireguard://@1.2.3.4:51820'), isNull);
      expect(
        parseWireGuardLink(
          'wireguard://AAAA@1.2.3.4:51820?address=10.0.0.2/32',
        ),
        isNull,
      );
      expect(parseWireGuardLink('vless://id@1.2.3.4:443'), isNull);
    });

    test('encode round-trips through parse', () {
      final link = encodeWireGuardLink({
        'name': '日本WG',
        'type': 'wireguard',
        'server': 'wg.example.com',
        'port': 51820,
        'private-key': 'AAAA+BBBB/CCCC=',
        'public-key': 'DDDD+EEEE/FFFF=',
        'ip': '172.16.0.2/32',
        'ipv6': 'fd01::2/128',
        'mtu': 1280,
        'reserved': [1, 2, 3],
      });
      final proxy = parseWireGuardLink(link!);
      expect(proxy!['name'], '日本WG');
      expect(proxy['private-key'], 'AAAA+BBBB/CCCC=');
      expect(proxy['public-key'], 'DDDD+EEEE/FFFF=');
      expect(proxy['ip'], '172.16.0.2/32');
      expect(proxy['ipv6'], 'fd01::2/128');
      expect(proxy['reserved'], [1, 2, 3]);
      expect(encodeWireGuardLink({'type': 'ss'}), isNull);
    });

    test('normalize moves an IPv6 address out of ip', () {
      final proxy = normalizeWireGuardProxy({
        'name': 'WG6',
        'type': 'wireguard',
        'server': 'wg.example.com',
        'port': 38047,
        'ip': 'fd01:5ca1:ab1e::2/128',
        'private-key': 'AAAA',
        'public-key': 'BBBB',
        'allowed-ips': ['::/0'],
        'udp': true,
        'mtu': 1280,
        'remote-dns-resolve': true,
        'dns': ['2001:db8::4', '2001:db8::6'],
      });
      expect(proxy.containsKey('ip'), isFalse);
      expect(proxy['ipv6'], 'fd01:5ca1:ab1e::2/128');
      expect(proxy['allowed-ips'], ['::/0']);
      expect(proxy['dns'], ['2001:db8::4', '2001:db8::6']);
      expect(proxy['mtu'], 1280);
      expect(proxy['private-key'], 'AAAA');
    });

    test('normalize swaps crossed fields and leaves correct ones', () {
      final crossed = normalizeWireGuardProxy({
        'type': 'wireguard',
        'ip': 'fd01::2/128',
        'ipv6': '172.16.0.2/32',
      });
      expect(crossed['ip'], '172.16.0.2/32');
      expect(crossed['ipv6'], 'fd01::2/128');
      final dual = {
        'type': 'wireguard',
        'ip': '172.16.0.2/32',
        'ipv6': 'fd01::2/128',
      };
      expect(normalizeWireGuardProxy(dual), same(dual));
      final v4Only = {'type': 'wireguard', 'ip': '172.16.0.2/32'};
      expect(normalizeWireGuardProxy(v4Only), same(v4Only));
      final other = {'type': 'ss', 'ip': 'fd01::2/128'};
      expect(normalizeWireGuardProxy(other), same(other));
      final odd = {'type': 'wireguard', 'ip': 123, 'ipv6': null};
      expect(normalizeWireGuardProxy(odd), same(odd));
    });

    test('normalize reads local address aliases', () {
      final proxy = normalizeWireGuardProxy({
        'type': 'wireguard',
        'address': ['172.16.0.2/32', 'fd01::2/128'],
      });
      expect(proxy['ip'], '172.16.0.2/32');
      expect(proxy['ipv6'], 'fd01::2/128');
      expect(proxy.containsKey('address'), isFalse);
      final local = normalizeWireGuardProxy({
        'type': 'wireguard',
        'local-address': '172.16.0.3/32',
      });
      expect(local['ip'], '172.16.0.3/32');
      final none = {'type': 'wireguard', 'server': 'wg.example.com'};
      expect(normalizeWireGuardProxy(none), same(none));
    });

    test('yaml extraction normalizes a wireguard node', () {
      final result = extractNodes('''
proxies:
  - name: WG6
    type: wireguard
    server: wg.example.com
    port: 38047
    ip: fd01:5ca1:ab1e::2/128
    private-key: AAAA
    public-key: BBBB
    allowed-ips: ['::/0']
''');
      expect(result.proxies, hasLength(1));
      expect(result.proxies.single.containsKey('ip'), isFalse);
      expect(result.proxies.single['ipv6'], 'fd01:5ca1:ab1e::2/128');
      expect(result.proxies.single['allowed-ips'], ['::/0']);
    });

    test('extraction recognises wireguard links in mixed text', () {
      final result = extractNodes(
        '节点：wireguard://AAAA@1.2.3.4:51820?publickey=BBBB#WG '
        'ss://a@5.6.7.8:8388#HK',
      );
      expect(result.links, hasLength(2));
      expect(result.links.first, startsWith('wireguard://'));
    });
  });
}
