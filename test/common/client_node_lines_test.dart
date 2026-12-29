import 'package:fl_clash/common/client_node_lines.dart';
import 'package:fl_clash/common/node_extract.dart';
import 'package:flutter_test/flutter_test.dart';

const _uuid = '52396e06-041a-4cc2-be5c-8525eb457809';

void main() {
  group('Quantumult X lines', () {
    test('shadowsocks with obfs', () {
      final proxy = parseClientNodeLine(
        'shadowsocks=example.com:80, method=chacha20-ietf-poly1305, '
        'password=<redacted>, obfs=http, obfs-host=bing.com, '
        'fast-open=false, udp-relay=true, tag=ss-01',
      );
      expect(proxy?['type'], 'ss');
      expect(proxy?['cipher'], 'chacha20-ietf-poly1305');
      expect(proxy?['plugin'], 'obfs');
      expect(proxy?['plugin-opts'], {'mode': 'http', 'host': 'bing.com'});
      expect(proxy?['udp'], isTrue);
      expect(proxy?['tfo'], isFalse);
      expect(proxy?['name'], 'ss-01');
    });

    test('shadowsocks websocket tls', () {
      final proxy = parseClientNodeLine(
        'shadowsocks=example.com:443, method=aes-128-gcm, password=<redacted>, '
        'obfs=wss, obfs-host=cdn.example.com, obfs-uri=/ws, tag=ss-ws',
      );
      expect(proxy?['plugin'], 'v2ray-plugin');
      expect((proxy?['plugin-opts'] as Map)['tls'], isTrue);
      expect((proxy?['plugin-opts'] as Map)['path'], '/ws');
    });

    test('shadowsocksr', () {
      final proxy = parseClientNodeLine(
        'shadowsocks=example.com:443, method=aes-256-cfb, password=<redacted>, '
        'ssr-protocol=auth_aes128_md5, ssr-protocol-param=9555:qx, '
        'obfs=tls1.2_ticket_auth, obfs-param=cdn.example.com, tag=ssr-01',
      );
      expect(proxy?['type'], 'ssr');
      expect(proxy?['protocol'], 'auth_aes128_md5');
      expect(proxy?['obfs'], 'tls1.2_ticket_auth');
    });

    test('vmess wss', () {
      final proxy = parseClientNodeLine(
        'vmess=example.com:8443, method=chacha20-poly1305, '
        'password=<redacted>, obfs=wss, obfs-host=cdn.example.com, '
        'obfs-uri=/ws, tls-verification=false, udp-relay=true, tag=vm-01',
      );
      expect(proxy?['type'], 'vmess');
      expect(proxy?['uuid'], _uuid);
      expect(proxy?['cipher'], 'chacha20-poly1305');
      expect(proxy?['alterId'], 0);
      expect(proxy?['tls'], isTrue);
      expect(proxy?['servername'], 'cdn.example.com');
      expect(proxy?['skip-cert-verify'], isTrue);
      expect(proxy?['network'], 'ws');
      expect((proxy?['ws-opts'] as Map)['path'], '/ws');
    });

    test('vless reality', () {
      final proxy = parseClientNodeLine(
        'vless=example.com:443, method=none, password=<redacted>, '
        'obfs=over-tls, obfs-host=www.example.com, '
        'reality-base64-pubkey=FakePublicKey, reality-hex-shortid=0123abcd, '
        'udp-relay=true, tag=vl-01',
      );
      expect(proxy?['type'], 'vless');
      expect(proxy?['tls'], isTrue);
      expect(proxy?['servername'], 'www.example.com');
      expect(proxy?['reality-opts'], {
        'public-key': 'FakePublicKey',
        'short-id': '0123abcd',
      });
    });

    test('trojan over tls', () {
      final proxy = parseClientNodeLine(
        'trojan=192.0.2.1:443, password=<redacted>, over-tls=true, '
        'tls-host=example.com, tls-verification=true, udp-relay=false, '
        'tag=tj-01',
      );
      expect(proxy?['sni'], 'example.com');
      expect(proxy?['skip-cert-verify'], isFalse);
      expect(proxy?['udp'], isFalse);
    });

    test('http and socks5 over tls', () {
      final http = parseClientNodeLine(
        'http=example.com:443, username=user, password=<redacted>, '
        'over-tls=true, tls-host=example.com, tag=http-01',
      );
      expect(http?['type'], 'http');
      expect(http?['tls'], isTrue);
      expect(http?['username'], 'user');
      final socks = parseClientNodeLine(
        'socks5=example.com:1080, username=user, password=<redacted>, '
        'over-tls=false, udp-relay=true, tag=socks-01',
      );
      expect(socks?['type'], 'socks5');
      expect(socks?['udp'], isTrue);
      expect(socks?.containsKey('tls'), isFalse);
    });

    test('anytls shadowrocket shape', () {
      final proxy = parseClientNodeLine(
        'anytls=example.com:20002, password=<redacted>, over-tls=true, '
        'tls-verification=false, tls-host=example.com, fast-open=false, '
        'udp-relay=true, tag=tw',
      );
      expect(proxy, {
        'name': 'tw',
        'type': 'anytls',
        'server': 'example.com',
        'port': 20002,
        'password': 'fake-pass',
        'udp': true,
        'tfo': false,
        'sni': 'example.com',
        'skip-cert-verify': true,
      });
    });
  });

  group('Surge lines', () {
    test('ss vmess trojan snell', () {
      final ss = parseClientNodeLine(
        'SS = ss, example.com, 8388, encrypt-method=aes-256-gcm, '
        'password=<redacted>, udp-relay=true',
      );
      expect(ss?['cipher'], 'aes-256-gcm');
      final vmess = parseClientNodeLine(
        'VM = vmess, example.com, 8443, username=$_uuid, tls=true, '
        'vmess-aead=true, ws=true, ws-path=/ws, sni=cdn.example.com, '
        'ws-headers=Host:cdn.example.com, skip-cert-verify=false',
      );
      expect(vmess?['uuid'], _uuid);
      expect(vmess?['tls'], isTrue);
      expect(vmess?['network'], 'ws');
      expect((vmess?['ws-opts'] as Map)['headers'], {
        'Host': 'cdn.example.com',
      });
      final trojan = parseClientNodeLine(
        'TJ = trojan, example.com, 443, password=<redacted>, sni=example.com',
      );
      expect(trojan?['password'], 'fake-pass');
      final snell = parseClientNodeLine(
        'SN = snell, example.com, 8000, psk=fake-psk, version=4, reuse=true',
      );
      expect(snell?['psk'], 'fake-psk');
      expect(snell?['version'], 4);
    });

    test('tuic hysteria2 anytls http socks5', () {
      final tuic = parseClientNodeLine(
        'TU = tuic, example.com, 443, token=fake-token, alpn=h3',
      );
      expect(tuic?['token'], 'fake-token');
      expect(tuic?['alpn'], ['h3']);
      final tuic5 = parseClientNodeLine(
        'TU5 = tuic-v5, example.com, 443, uuid=$_uuid, password=<redacted>',
      );
      expect(tuic5?['uuid'], _uuid);
      final hy2 = parseClientNodeLine(
        'HY = hysteria2, example.com, 443, password=<redacted>, '
        'download-bandwidth=100, port-hopping=20000-20100, sni=example.com',
      );
      expect(hy2?['down'], '100 Mbps');
      expect(hy2?['ports'], '20000-20100');
      final anytls = parseClientNodeLine(
        'AT = anytls, example.com, 443, password=<redacted>, '
        'skip-cert-verify=true',
      );
      expect(anytls?['skip-cert-verify'], isTrue);
      final http = parseClientNodeLine(
        'HP = https, example.com, 443, user, fake-pass',
      );
      expect(http?['tls'], isTrue);
      expect(http?['username'], 'user');
      final socks = parseClientNodeLine(
        'SK = socks5-tls, example.com, 443, user, fake-pass, '
        'skip-cert-verify=true',
      );
      expect(socks?['tls'], isTrue);
    });

    test('wireguard section', () {
      final proxies = parseSurgeWireGuardSections(
        '[Proxy]\nDirect = direct\n'
        '[WireGuard Home]\n'
        'private-key = FakePrivateKey=\n'
        'self-ip = 192.168.2.2\n'
        'dns-server = 192.168.2.1\n'
        'mtu = 1280\n'
        'peer = (public-key = FakePublicKey=, endpoint = wg.example.com:51820, '
        'allowed-ips = "0.0.0.0/0, ::/0", keepalive = 45)\n',
      );
      expect(proxies, hasLength(1));
      expect(proxies.single['name'], 'Home');
      expect(proxies.single['server'], 'wg.example.com');
      expect(proxies.single['ip'], '192.168.2.2');
      expect(proxies.single['private-key'], 'FakePrivateKey=');
    });
  });

  group('Loon lines', () {
    test('shadowsocks and ssr positional', () {
      final ss = parseClientNodeLine(
        'ss1 = Shadowsocks,example.com,443,aes-128-gcm,"fake,pass",'
        'obfs-name=http,obfs-host=www.example.com,fast-open=true,udp=true',
      );
      expect(ss?['password'], 'fake,pass');
      expect(ss?['plugin'], 'obfs');
      final ssr = parseClientNodeLine(
        'ssr1 = ShadowsocksR,example.com,443,aes-256-cfb,"fake-pass",'
        'protocol=auth_aes128_md5,protocol-param=9555:loon,'
        'obfs=tls1.2_ticket_auth,obfs-param=cdn.example.com,udp=true',
      );
      expect(ssr?['type'], 'ssr');
      expect(ssr?['protocol'], 'auth_aes128_md5');
      expect(ssr?['obfs'], 'tls1.2_ticket_auth');
    });

    test('vmess vless trojan transports', () {
      final vmess = parseClientNodeLine(
        'vm1 = vmess,example.com,443,aes-128-gcm,"$_uuid",transport=ws,'
        'alterId=0,path=/ws,host=cdn.example.com,over-tls=true,'
        'tls-name=example.com,skip-cert-verify=true,udp=true',
      );
      expect(vmess?['network'], 'ws');
      expect(vmess?['servername'], 'example.com');
      expect((vmess?['ws-opts'] as Map)['headers'], {
        'Host': 'cdn.example.com',
      });
      final vless = parseClientNodeLine(
        'vl1 = VLESS,example.com,443,"$_uuid",transport=tcp,'
        'flow=xtls-rprx-vision,public-key="FakePublicKey",short-id=0123abcd,'
        'over-tls=true,tls-name=www.example.com,udp=true',
      );
      expect(vless?['flow'], 'xtls-rprx-vision');
      expect((vless?['reality-opts'] as Map)['public-key'], 'FakePublicKey');
      final trojan = parseClientNodeLine(
        'tj1 = trojan,example.com,443,"fake-pass",transport=grpc,'
        'grpc-service-name="trojan-grpc",tls-name=example.com,udp=true',
      );
      expect(trojan?['network'], 'grpc');
      expect((trojan?['grpc-opts'] as Map)['grpc-service-name'], 'trojan-grpc');
    });

    test('hysteria2 anytls snell mieru wireguard', () {
      final hy2 = parseClientNodeLine(
        'hy1 = Hysteria2,example.com,443,"fake-pass",sni=example.com,'
        'salamander-password=fake-obfs,server-ports="20000:20100",'
        'hop-interval=30,download-bandwidth=100,udp=true',
      );
      expect(hy2?['obfs'], 'salamander');
      expect(hy2?['ports'], '20000-20100');
      expect(hy2?['hop-interval'], 30);
      final anytls = parseClientNodeLine(
        'at1 = AnyTLS,example.com,443,"fake-pass",sni=example.com,udp=true',
      );
      expect(anytls?['type'], 'anytls');
      final snell = parseClientNodeLine(
        'sn1 = Snell,example.com,6160,"fake-psk",version=5,udp=true',
      );
      expect(snell?['version'], 5);
      final mieru = parseClientNodeLine(
        'mi1 = mieru,example.com,8443,"alice","fake-pass",udp=true',
      );
      expect(mieru?['username'], 'alice');
      final wg = parseClientNodeLine(
        'wg1 = WireGuard,interface-ip=192.168.2.2,'
        'private-key="FakePrivateKey=",mtu=1280,keepalive=45,'
        'peers=[{public-key="FakePublicKey=",reserved=[1,2,3],'
        'allowed-ips="0.0.0.0/0,::/0",endpoint=wg.example.com:51820}],udp=true',
      );
      expect(wg?['server'], 'wg.example.com');
      expect(wg?['port'], 51820);
      expect(wg?['reserved'], [1, 2, 3]);
      expect(wg?['allowed-ips'], ['0.0.0.0/0', '::/0']);
    });

    test('http socks5 tuic', () {
      final http = parseClientNodeLine(
        'hp1 = https,example.com,443,"user","fake-pass",'
        'tls-name=example.com,skip-cert-verify=false',
      );
      expect(http?['tls'], isTrue);
      expect(http?['sni'], 'example.com');
      final socks = parseClientNodeLine(
        'sk1 = socks5,example.com,443,"user","fake-pass",over-tls=true,'
        'tls-name=example.com,udp=true',
      );
      expect(socks?['tls'], isTrue);
      final tuic = parseClientNodeLine(
        'tu1 = tuic,example.com,443,$_uuid,"fake-pass",alpn=h3,'
        'tls-name=example.com,skip-cert-verify=true',
      );
      expect(tuic?['uuid'], _uuid);
      expect(tuic?['password'], 'fake-pass');
    });
  });

  group('extractNodes mixed formats', () {
    test('three clients plus a share link', () {
      final result = extractNodes(
        '[server_local]\n'
        'trojan=a.example.com:443, password=<redacted>, tag=A\n'
        '[Proxy]\n'
        'B = ss, b.example.com, 8388, encrypt-method=aes-256-gcm, '
        'password=<redacted>\n'
        'C = vmess,c.example.com,443,auto,"$_uuid",transport=tcp,alterId=0\n'
        'ss://a@1.2.3.4:8388#HK\n',
      );
      expect(result.proxies.map((p) => p['name']), ['A', 'B', 'C']);
      expect(result.links, hasLength(1));
    });

    test('not node lines', () {
      expect(parseClientNodeLine('ss://a@1.2.3.4:8388#HK'), isNull);
      expect(parseClientNodeLine('Direct = direct'), isNull);
      expect(parseClientNodeLine('Group = select, A, B'), isNull);
      expect(parseClientNodeLine('hello world'), isNull);
      expect(
        parseClientNodeLine('trojan=example.com:notaport, password=<redacted>'),
        isNull,
      );
      expect(parseClientNodeLine('X = trojan, example.com, 443'), isNull);
    });
  });
}
