import 'proxy_flag.dart';

/// How the extra-node manage page orders its rows. Display only: the
/// stored node list itself never changes.
enum LocalNodeSortMode { none, delay, region, name, type }

extension LocalNodeSortModeLabel on LocalNodeSortMode {
  String get label => switch (this) {
    LocalNodeSortMode.none => '默认',
    LocalNodeSortMode.delay => '延迟',
    LocalNodeSortMode.region => '地区',
    LocalNodeSortMode.name => '名称',
    LocalNodeSortMode.type => '协议',
  };
}

/// Region code from a flag emoji in the name, else from the name
/// itself; null when neither says anything.
String? localNodeRegionCode(String name) {
  final runes = name.runes.toList();
  for (var i = 0; i + 1 < runes.length; i++) {
    final a = runes[i];
    final b = runes[i + 1];
    if (a >= 0x1F1E6 && a <= 0x1F1FF && b >= 0x1F1E6 && b <= 0x1F1FF) {
      return String.fromCharCodes([a - 0x1F1E6 + 0x41, b - 0x1F1E6 + 0x41]);
    }
  }
  return detectRegionCode(name);
}

int _delayRank(int? delay) => delay != null && delay > 0 ? delay : 1 << 30;

int _byDelayThenName(
  (int, Map<String, dynamic>) a,
  (int, Map<String, dynamic>) b,
  Map<String, int> delays,
) {
  final byDelay = _delayRank(
    delays[a.$2['name'].toString()],
  ).compareTo(_delayRank(delays[b.$2['name'].toString()]));
  if (byDelay != 0) return byDelay;
  final byName = a.$2['name'].toString().toLowerCase().compareTo(
    b.$2['name'].toString().toLowerCase(),
  );
  return byName != 0 ? byName : a.$1.compareTo(b.$1);
}

/// [nodes] in display order for [mode]; the input list is untouched.
/// Timed-out and untested nodes sink in delay and region order, and
/// nodes whose region is unknown sink in region order.
List<Map<String, dynamic>> sortLocalNodes(
  List<Map<String, dynamic>> nodes,
  LocalNodeSortMode mode,
  Map<String, int> delays,
) {
  if (mode == LocalNodeSortMode.none) return nodes;
  final indexed = [for (final (i, node) in nodes.indexed) (i, node)];
  int byName((int, Map<String, dynamic>) a, (int, Map<String, dynamic>) b) {
    final byName = a.$2['name'].toString().toLowerCase().compareTo(
      b.$2['name'].toString().toLowerCase(),
    );
    return byName != 0 ? byName : a.$1.compareTo(b.$1);
  }

  switch (mode) {
    case LocalNodeSortMode.none:
      break;
    case LocalNodeSortMode.delay:
      indexed.sort((a, b) => _byDelayThenName(a, b, delays));
    case LocalNodeSortMode.name:
      indexed.sort(byName);
    case LocalNodeSortMode.type:
      indexed.sort((a, b) {
        final byType = a.$2['type'].toString().toLowerCase().compareTo(
          b.$2['type'].toString().toLowerCase(),
        );
        return byType != 0 ? byType : byName(a, b);
      });
    case LocalNodeSortMode.region:
      int rank(Map<String, dynamic> node) {
        final code = localNodeRegionCode(node['name'].toString());
        final index = proxyRegions.indexWhere((r) => r.code == code);
        return index < 0 ? proxyRegions.length : index;
      }

      indexed.sort((a, b) {
        final byRegion = rank(a.$2).compareTo(rank(b.$2));
        return byRegion != 0 ? byRegion : _byDelayThenName(a, b, delays);
      });
  }
  return [for (final entry in indexed) entry.$2];
}
