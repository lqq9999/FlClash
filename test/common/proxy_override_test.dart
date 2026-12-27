import 'package:fl_clash/common/proxy_override.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final pulled = <Map<String, dynamic>>[
    {
      'name': 'HK-1',
      'type': 'hysteria2',
      'server': 'hk.example.com',
      'port': 443,
      'password': 'old',
    },
    {'name': 'JP-1', 'type': 'trojan', 'server': 'jp.example.com', 'port': 8443},
  ];

  test('edited node is replaced, untouched node keeps pulled values', () {
    final result = applyProxyOverrides(pulled, {
      'HK-1': {
        'name': 'HK-1',
        'type': 'hysteria2',
        'server': 'hk.example.com',
        'port': 8443,
        'password': 'new',
      },
    });
    expect(result[0]['port'], 8443);
    expect(result[0]['password'], 'new');
    expect(result[1], pulled[1]);
  });

  test('refresh pulling the same name gets the edit again', () {
    final refreshed = <Map<String, dynamic>>[
      {...pulled[0], 'port': 443, 'password': 'rotated'},
    ];
    final result = applyProxyOverrides(refreshed, {
      'HK-1': {...pulled[0], 'port': 8443, 'password': 'new'},
    });
    expect(result.single['port'], 8443);
    expect(result.single['password'], 'new');
  });

  test('no override restores the pulled definition as-is', () {
    expect(applyProxyOverrides(pulled, const {}), pulled);
  });

  test('override for a name the refresh dropped injects nothing', () {
    final result = applyProxyOverrides([pulled[1]], {
      'HK-1': {...pulled[0], 'port': 8443},
    });
    expect(result, [pulled[1]]);
  });

  test('the name can never be renamed by an override', () {
    final result = applyProxyOverrides(pulled, {
      'HK-1': {...pulled[0], 'name': 'renamed'},
    });
    expect(result[0]['name'], 'HK-1');
  });

  test('provider exprs assign edited fields and delete dropped ones', () {
    final exprs = providerOverrideExprs(
      name: 'HK "1"',
      original: {
        'name': 'HK "1"',
        'type': 'vless',
        'server': 'old.example.com',
        'port': 443,
        'skip-cert-verify': true,
        'ws-opts': {'path': '/old'},
      },
      edited: {
        'name': 'HK "1"',
        'type': 'vless',
        'server': 'new.example.com',
        'port': 8443,
        'ws-opts': {'path': '/new', 'headers': {'Host': 'a.example.com'}},
      },
    );
    expect(exprs, [
      '(select(.name == "HK \\"1\\"") | .type) = "vless"',
      '(select(.name == "HK \\"1\\"") | .server) = "new.example.com"',
      '(select(.name == "HK \\"1\\"") | .port) = 8443',
      '(select(.name == "HK \\"1\\"") | ."ws-opts") = {"path":"/new","headers":{"Host":"a.example.com"}}',
      '(select(.name == "HK \\"1\\"") | del(."skip-cert-verify"))',
    ]);
  });

  test('extra node display names recover the source name', () {
    expect(extraNodeOriginalName('HK-1'), 'HK-1');
    expect(extraNodeOriginalName('HK-1（额外）'), 'HK-1');
    expect(extraNodeOriginalName('HK-1（额外2）'), 'HK-1');
    expect(extraNodeOriginalName('HK（额外）-1'), 'HK（额外）-1');
  });

  test('extra node candidate index follows the suffix', () {
    expect(extraNodeCandidateIndex('HK-1', 2), 0);
    expect(extraNodeCandidateIndex('HK-1（额外）', 2), 1);
    expect(extraNodeCandidateIndex('HK-1（额外2）', 3), 2);
    expect(extraNodeCandidateIndex('HK-1（额外）', 1), 0);
  });
}
