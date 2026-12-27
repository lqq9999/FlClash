import 'package:fl_clash/common/local_node_sort.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final nodes = <Map<String, dynamic>>[
    {'name': '🇺🇸客户机美国', 'type': 'hysteria2'},
    {'name': 'aws香港', 'type': 'hysteria2'},
    {'name': '🇰🇷春川', 'type': 'anytls'},
    {'name': 'GetIP-台湾', 'type': 'wireguard'},
    {'name': '神秘节点', 'type': 'vless'},
    {'name': '🇸🇬Altare-SG', 'type': 'vless'},
  ];
  final delays = {
    '🇺🇸客户机美国': 281,
    'aws香港': 217,
    '🇰🇷春川': 160,
    'GetIP-台湾': -1,
    '🇸🇬Altare-SG': 342,
  };

  List<String> names(LocalNodeSortMode mode) => [
    for (final node in sortLocalNodes(nodes, mode, delays))
      node['name'].toString(),
  ];

  test('default keeps stored order and does not mutate input', () {
    expect(names(LocalNodeSortMode.none).first, '🇺🇸客户机美国');
    names(LocalNodeSortMode.delay);
    expect(nodes.first['name'], '🇺🇸客户机美国');
  });

  test('delay ascending, timeout and untested last', () {
    expect(names(LocalNodeSortMode.delay), [
      '🇰🇷春川',
      'aws香港',
      '🇺🇸客户机美国',
      '🇸🇬Altare-SG',
      'GetIP-台湾',
      '神秘节点',
    ]);
  });

  test('region by flag or name, unknown last', () {
    expect(names(LocalNodeSortMode.region), [
      'aws香港',
      'GetIP-台湾',
      '🇸🇬Altare-SG',
      '🇺🇸客户机美国',
      '🇰🇷春川',
      '神秘节点',
    ]);
  });

  test('name and type orders', () {
    expect(names(LocalNodeSortMode.name).first, 'aws香港');
    expect(names(LocalNodeSortMode.type), [
      '🇰🇷春川',
      'aws香港',
      '🇺🇸客户机美国',
      '神秘节点',
      '🇸🇬Altare-SG',
      'GetIP-台湾',
    ]);
  });
}
