import 'dart:convert';

import 'package:fl_clash/common/node_extract.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('extractNodes', () {
    test('plain links, several on one line', () {
      final result = extractNodes(
        'ss://a@1.2.3.4:8388#HK trojan://pw@5.6.7.8:443#JP',
      );
      expect(result.links, hasLength(2));
      expect(result.proxies, isEmpty);
    });

    test('base64 wrapped links with an info line', () {
      final body = base64Encode(
        utf8.encode('vless://id@1.2.3.4:443#HK\nss://a@5.6.7.8:8388#JP'),
      );
      final result = extractNodes('剩余流量：100GB\n$body');
      expect(result.links, hasLength(2));
    });

    test('double base64', () {
      final once = base64Encode(utf8.encode('ss://a@1.2.3.4:8388#HK'));
      final twice = base64Encode(utf8.encode(once));
      expect(extractNodes(twice).links, hasLength(1));
    });

    test('clash yaml keeps only proxies, strips dialer-proxy', () {
      final result = extractNodes('''
proxies:
  - name: HK
    type: ss
    server: 1.2.3.4
    port: 8388
    cipher: aes-128-gcm
    password: pw
    dialer-proxy: 前置组
  - name: JP
    type: trojan
    server: 5.6.7.8
    port: 443
    password: pw
proxy-groups:
  - name: 节点选择
    type: select
    proxies: [HK, JP]
rules:
  - MATCH,节点选择
''');
      expect(result.links, isEmpty);
      expect(result.proxies, hasLength(2));
      expect(result.proxies.first['name'], 'HK');
      expect(result.proxies.first.containsKey('dialer-proxy'), isFalse);
    });

    test('yaml with only proxy-providers is flagged', () {
      final result = extractNodes('''
proxy-providers:
  airport:
    type: http
    url: https://example.com/sub
proxy-groups:
  - name: 节点选择
    type: select
    use: [airport]
''');
      expect(result.onlyProviders, isTrue);
      expect(result.proxies, isEmpty);
    });

    test('nothing readable yields empty', () {
      final result = extractNodes('<html>not a subscription</html>');
      expect(result.links, isEmpty);
      expect(result.proxies, isEmpty);
      expect(result.onlyProviders, isFalse);
    });
  });
}
