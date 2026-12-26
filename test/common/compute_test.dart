import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:freezed_annotation/freezed_annotation.dart'
    show EqualUnmodifiableListView;
import 'package:test/test.dart';

void main() {
  group('computeRealSelectedProxyState', () {
    test('returns state unchanged when proxyName is empty', () {
      final state = computeRealSelectedProxyState(
        '',
        groups: [],
        selectedMap: {},
      );
      expect(state.proxyName, '');
      expect(state.group, false);
    });

    test('resolves to leaf proxy not in any group', () {
      final state = computeRealSelectedProxyState(
        'proxy-a',
        groups: [],
        selectedMap: {},
      );
      expect(state.proxyName, 'proxy-a');
      expect(state.group, true);
    });

    test('resolves single-hop chain via selectedMap', () {
      final groups = [
        const Group(
          name: 'auto',
          type: GroupType.URLTest,
          all: [
            Proxy(name: 'proxy-a', type: 'ss'),
            Proxy(name: 'proxy-b', type: 'ss'),
          ],
        ),
      ];
      final selectedMap = {'auto': 'proxy-a'};
      final state = computeRealSelectedProxyState(
        'auto',
        groups: groups,
        selectedMap: selectedMap,
      );
      expect(state.proxyName, 'proxy-a');
      expect(state.group, true);
      expect(state.testUrl, isNull);
    });

    test('resolves multi-hop chain', () {
      final groups = [
        const Group(
          name: 'group-a',
          type: GroupType.Selector,
          testUrl: 'http://test-a.com',
          all: [
            Proxy(name: 'group-b', type: 'ss'),
            Proxy(name: 'proxy-x', type: 'ss'),
          ],
        ),
        const Group(
          name: 'group-b',
          type: GroupType.URLTest,
          testUrl: 'http://test-b.com',
          all: [Proxy(name: 'proxy-leaf', type: 'ss')],
        ),
      ];
      final selectedMap = {'group-a': 'group-b', 'group-b': 'proxy-leaf'};
      final state = computeRealSelectedProxyState(
        'group-a',
        groups: groups,
        selectedMap: selectedMap,
      );
      expect(state.proxyName, 'proxy-leaf');
      expect(state.group, true);
      expect(state.testUrl, 'http://test-b.com');
    });

    test('stops at group when selectedMap has no entry', () {
      final groups = [
        const Group(
          name: 'group-a',
          type: GroupType.Selector,
          all: [Proxy(name: 'proxy-a', type: 'ss')],
        ),
      ];
      final state = computeRealSelectedProxyState(
        'group-a',
        groups: groups,
        selectedMap: {},
      );
      expect(state.proxyName, 'group-a');
      expect(state.group, true);
    });

    test('URLTest group prefers realNow over selectedMap value', () {
      final groups = [
        const Group(
          name: 'auto',
          type: GroupType.URLTest,
          now: 'proxy-fast',
          all: [
            Proxy(name: 'proxy-fast', type: 'ss'),
            Proxy(name: 'proxy-slow', type: 'ss'),
          ],
        ),
      ];
      final state = computeRealSelectedProxyState(
        'auto',
        groups: groups,
        selectedMap: {'auto': 'proxy-slow'},
      );
      expect(state.proxyName, 'proxy-fast');
    });

    test('Selector group prefers selectedMap value over realNow', () {
      final groups = [
        const Group(
          name: 'selector',
          type: GroupType.Selector,
          now: 'proxy-a',
          all: [
            Proxy(name: 'proxy-a', type: 'ss'),
            Proxy(name: 'proxy-b', type: 'ss'),
          ],
        ),
      ];
      final state = computeRealSelectedProxyState(
        'selector',
        groups: groups,
        selectedMap: {'selector': 'proxy-b'},
      );
      expect(state.proxyName, 'proxy-b');
    });
  });

  group('computeProxyDelayState', () {
    test('returns delay from delayMap for resolved proxy', () {
      final groups = [
        const Group(
          name: 'auto',
          type: GroupType.URLTest,
          all: [Proxy(name: 'proxy-a', type: 'ss')],
        ),
      ];
      final delayMap = <String, Map<String, int?>>{
        'http://test.com': {'proxy-a': 120},
      };
      final state = computeProxyDelayState(
        proxyName: 'auto',
        testUrl: 'http://test.com',
        groups: groups,
        selectedMap: {'auto': 'proxy-a'},
        delayMap: delayMap,
      );
      expect(state.delay, 120);
      expect(state.group, true);
    });

    test('returns delay 0 when proxy not found in delayMap', () {
      final state = computeProxyDelayState(
        proxyName: 'proxy-x',
        testUrl: 'http://test.com',
        groups: [],
        selectedMap: {},
        delayMap: {},
      );
      expect(state.delay, 0);
    });

    test('uses group testUrl over default when available', () {
      final groups = [
        const Group(
          name: 'auto',
          type: GroupType.URLTest,
          testUrl: 'http://group-test.com',
          all: [Proxy(name: 'proxy-a', type: 'ss')],
        ),
      ];
      final delayMap = <String, Map<String, int?>>{
        'http://group-test.com': {'proxy-a': 50},
      };
      final state = computeProxyDelayState(
        proxyName: 'auto',
        testUrl: 'http://default.com',
        groups: groups,
        selectedMap: {'auto': 'proxy-a'},
        delayMap: delayMap,
      );
      expect(state.delay, 50);
    });

    test('falls back to default testUrl when group has no testUrl', () {
      final groups = [
        const Group(
          name: 'auto',
          type: GroupType.URLTest,
          all: [Proxy(name: 'proxy-a', type: 'ss')],
        ),
      ];
      final delayMap = <String, Map<String, int?>>{
        'http://default.com': {'proxy-a': 80},
      };
      final state = computeProxyDelayState(
        proxyName: 'auto',
        testUrl: 'http://default.com',
        groups: groups,
        selectedMap: {'auto': 'proxy-a'},
        delayMap: delayMap,
      );
      expect(state.delay, 80);
    });
  });

  group('computeSort', () {
    late List<Group> groups;
    late DelayMap delayMap;

    setUp(() {
      groups = [
        const Group(
          name: 'proxies',
          type: GroupType.Selector,
          all: [
            Proxy(name: 'proxy-c', type: 'ss'),
            Proxy(name: 'proxy-a', type: 'ss'),
            Proxy(name: 'proxy-b', type: 'ss'),
          ],
        ),
      ];
      delayMap = <String, Map<String, int?>>{
        'http://test.com': {'proxy-a': 100, 'proxy-b': 50, 'proxy-c': 0},
      };
    });

    test('ProxiesSortType.none preserves original order', () {
      final result = computeSort(
        groups: groups,
        sortType: ProxiesSortType.none,
        delayMap: delayMap,
        selectedMap: {},
        defaultTestUrl: 'http://test.com',
      );
      expect(result[0].all.map((p) => p.name).toList(), [
        'proxy-c',
        'proxy-a',
        'proxy-b',
      ]);
    });

    test('ProxiesSortType.name sorts alphabetically', () {
      final result = computeSort(
        groups: groups,
        sortType: ProxiesSortType.name,
        delayMap: delayMap,
        selectedMap: {},
        defaultTestUrl: 'http://test.com',
      );
      expect(result[0].all.map((p) => p.name).toList(), [
        'proxy-a',
        'proxy-b',
        'proxy-c',
      ]);
    });

    test('ProxiesSortType.delay sorts by delay value', () {
      final result = computeSort(
        groups: groups,
        sortType: ProxiesSortType.delay,
        delayMap: delayMap,
        selectedMap: {},
        defaultTestUrl: 'http://test.com',
      );
      final names = result[0].all.map((p) => p.name).toList();
      expect(names, ['proxy-b', 'proxy-a', 'proxy-c']);
      expect(result[0].all, isA<EqualUnmodifiableListView<Proxy>>());
    });

    test('sortGroupsSmart estimates unknown speed as tier median', () {
      // proxy-b (50ms, unknown) estimates at proxy-a's 5.0 median, the
      // 10% band puts lower delay first; dead proxy-c stays last
      // despite its recorded speed.
      final result = sortGroupsSmart(
        groups: groups,
        delayMap: delayMap,
        speedMap: {'proxy-a': 5.0, 'proxy-c': 9.5},
        defaultTestUrl: 'http://test.com',
      );
      expect(result[0].all.map((p) => p.name).toList(), [
        'proxy-b',
        'proxy-a',
        'proxy-c',
      ]);
    });

    test('sortGroupsSmart keeps fast high-delay proxies behind tier', () {
      final result = sortGroupsSmart(
        groups: [
          const Group(
            name: 'proxies',
            type: GroupType.Selector,
            all: [
              Proxy(name: 'p1', type: 'ss'),
              Proxy(name: 'p2', type: 'ss'),
              Proxy(name: 'p3', type: 'ss'),
              Proxy(name: 'p4', type: 'ss'),
              Proxy(name: 'p5', type: 'ss'),
            ],
          ),
        ],
        delayMap: {
          'http://test.com': {'p1': 100, 'p2': 200, 'p3': 800, 'p4': 0},
        },
        speedMap: {'p1': 2.0, 'p2': 10.0, 'p3': 50.0, 'p4': 99.0},
        defaultTestUrl: 'http://test.com',
      );
      expect(result[0].all.map((p) => p.name).toList(), [
        'p2',
        'p1',
        'p3',
        'p4',
        'p5',
      ]);
    });

    test('sortGroupsSmart prefers delay within 10% speed band', () {
      final result = sortGroupsSmart(
        groups: [
          const Group(
            name: 'proxies',
            type: GroupType.Selector,
            all: [
              Proxy(name: 'p2', type: 'ss'),
              Proxy(name: 'p1', type: 'ss'),
            ],
          ),
        ],
        delayMap: {
          'http://test.com': {'p1': 100, 'p2': 200},
        },
        speedMap: {'p1': 9.5, 'p2': 10.0},
        defaultTestUrl: 'http://test.com',
      );
      expect(result[0].all.map((p) => p.name).toList(), ['p1', 'p2']);
    });

    test('sortGroupsSmart ranks unknown between known speeds', () {
      final result = sortGroupsSmart(
        groups: [
          const Group(
            name: 'proxies',
            type: GroupType.Selector,
            all: [
              Proxy(name: 'p3', type: 'ss'),
              Proxy(name: 'p2', type: 'ss'),
              Proxy(name: 'p1', type: 'ss'),
            ],
          ),
        ],
        delayMap: {
          'http://test.com': {'p1': 100, 'p2': 150, 'p3': 200},
        },
        speedMap: {'p1': 10.0, 'p3': 2.0},
        defaultTestUrl: 'http://test.com',
      );
      // Median of 10 and 2 estimates p2 at 6, between the two known.
      expect(result[0].all.map((p) => p.name).toList(), ['p1', 'p2', 'p3']);
    });

    test('sortGroupsSmart all unknown falls back to delay, keeps slots', () {
      final result = sortGroupsSmart(
        groups: [
          const Group(
            name: 'proxies',
            type: GroupType.Selector,
            all: [
              Proxy(name: 'sub', type: 'Selector'),
              Proxy(name: 'p2', type: 'ss'),
              Proxy(name: 'p1', type: 'ss'),
            ],
          ),
          const Group(
            name: 'sub',
            type: GroupType.Selector,
            all: [Proxy(name: 'p1', type: 'ss')],
          ),
        ],
        delayMap: {
          'http://test.com': {'p1': 50, 'p2': 100},
        },
        speedMap: {},
        defaultTestUrl: 'http://test.com',
      );
      expect(result[0].all.map((p) => p.name).toList(), ['sub', 'p1', 'p2']);
    });

    test('sortGroupsSmart puts pinned first in pin order, rest smart', () {
      final result = sortGroupsSmart(
        groups: [
          const Group(
            name: 'proxies',
            type: GroupType.Selector,
            all: [
              Proxy(name: 'p1', type: 'ss'),
              Proxy(name: 'p2', type: 'ss'),
              Proxy(name: 'p3', type: 'ss'),
              Proxy(name: 'p4', type: 'ss'),
            ],
          ),
        ],
        delayMap: {
          'http://test.com': {'p1': 100, 'p2': 100, 'p3': 100, 'p4': -1},
        },
        speedMap: {'p1': 10.0, 'p2': 5.0, 'p3': 1.0},
        defaultTestUrl: 'http://test.com',
        pinnedByGroup: {
          'proxies': ['p4', 'p3', 'gone'],
        },
      );
      // Pinned keep the given order even timed out; the rest smart-sort.
      expect(result[0].all.map((p) => p.name).toList(), [
        'p4',
        'p3',
        'p1',
        'p2',
      ]);
    });

    test('sortGroupsBySpeed layers fresh, stale, untested, failed', () {
      const now = 100 * 24 * 60 * 60 * 1000;
      const day = 24 * 60 * 60 * 1000;
      final result = sortGroupsBySpeed(
        groups: [
          const Group(
            name: 'proxies',
            type: GroupType.Selector,
            all: [
              Proxy(name: 'failed', type: 'ss'),
              Proxy(name: 'untested-slow', type: 'ss'),
              Proxy(name: 'stale-fast', type: 'ss'),
              Proxy(name: 'fresh-slow', type: 'ss'),
              Proxy(name: 'untested-dead', type: 'ss'),
              Proxy(name: 'fresh-fast', type: 'ss'),
              Proxy(name: 'untested-fast', type: 'ss'),
              Proxy(name: 'stale-slow', type: 'ss'),
            ],
          ),
        ],
        delayMap: {
          'http://test.com': {
            'fresh-fast': 200,
            'fresh-slow': 100,
            'untested-fast': 50,
            'untested-slow': 300,
            'untested-dead': -1,
            'failed': 40,
          },
        },
        speedEntries: {
          'fresh-fast': (20.0, now - day),
          'fresh-slow': (5.0, now - day),
          'stale-fast': (30.0, now - 8 * day),
          'stale-slow': (1.0, now - 8 * day),
          'failed': (0.0, now - day),
        },
        defaultTestUrl: 'http://test.com',
        nowMillis: now,
      );
      expect(result[0].all.map((p) => p.name).toList(), [
        'fresh-fast',
        'fresh-slow',
        'stale-fast',
        'stale-slow',
        'untested-fast',
        'untested-slow',
        'untested-dead',
        'failed',
      ]);
    });

    test('preserves group count in result', () {
      final multiGroups = [
        ...groups,
        const Group(
          name: 'other',
          type: GroupType.Selector,
          all: [Proxy(name: 'p1', type: 'ss')],
        ),
      ];
      final result = computeSort(
        groups: multiGroups,
        sortType: ProxiesSortType.none,
        delayMap: {},
        selectedMap: {},
        defaultTestUrl: '',
      );
      expect(result.length, 2);
    });
  });

  group('Group.getCurrentSelectedName', () {
    test('URLTest group returns realNow when non-empty', () {
      const group = Group(
        name: 'auto',
        type: GroupType.URLTest,
        now: 'proxy-fast',
      );
      expect(group.getCurrentSelectedName('proxy-input'), 'proxy-fast');
    });

    test('URLTest group falls back to proxyName when now is null', () {
      const group = Group(name: 'auto', type: GroupType.URLTest);
      expect(group.getCurrentSelectedName('proxy-input'), 'proxy-input');
    });

    test('URLTest group returns empty when both now and proxyName empty', () {
      const group = Group(name: 'auto', type: GroupType.URLTest);
      expect(group.getCurrentSelectedName(''), '');
    });

    test('Selector group returns proxyName when non-empty', () {
      const group = Group(
        name: 'sel',
        type: GroupType.Selector,
        now: 'proxy-now',
      );
      expect(group.getCurrentSelectedName('proxy-selected'), 'proxy-selected');
    });

    test('Selector group falls back to realNow when proxyName empty', () {
      const group = Group(
        name: 'sel',
        type: GroupType.Selector,
        now: 'proxy-now',
      );
      expect(group.getCurrentSelectedName(''), 'proxy-now');
    });

    test('Selector group falls back to realNow when the pick left it', () {
      const group = Group(
        name: 'sel',
        type: GroupType.Selector,
        now: 'proxy-renamed',
        all: [Proxy(name: 'proxy-renamed', type: 'ss')],
      );
      expect(group.getCurrentSelectedName('proxy-old'), 'proxy-renamed');
    });

    test('Selector group returns empty when both empty', () {
      const group = Group(name: 'sel', type: GroupType.Selector);
      expect(group.getCurrentSelectedName(''), '');
    });
  });

  group('computeHideTimeout', () {
    const defaultTestUrl = 'https://default.test';

    List<Group> hide({
      required List<Group> groups,
      required DelayMap delayMap,
      Map<String, String> selectedMap = const {},
      Map<String, List<String>> pinnedByGroup = const {},
      Map<(String, String), bool> hideDebounce = const {},
    }) {
      return computeHideTimeout(
        groups: groups,
        allGroups: groups,
        delayMap: delayMap,
        selectedMap: selectedMap,
        defaultTestUrl: defaultTestUrl,
        pinnedByGroup: pinnedByGroup,
        hideDebounce: hideDebounce,
      );
    }

    const group = Group(
      name: 'sel',
      type: GroupType.Selector,
      all: [
        Proxy(name: 'fast', type: 'ss'),
        Proxy(name: 'slow', type: 'ss'),
        Proxy(name: 'untested', type: 'ss'),
      ],
    );

    test('drops the proxies whose last probe timed out', () {
      final groups = hide(
        groups: [group],
        delayMap: {
          defaultTestUrl: {'fast': 120, 'slow': -1},
        },
      );
      expect(groups.single.all.map((proxy) => proxy.name), [
        'fast',
        'untested',
      ]);
    });

    test('hands back the group itself when it hides nothing', () {
      final groups = hide(
        groups: [group],
        delayMap: {
          defaultTestUrl: {'fast': 120},
        },
      );
      expect(groups.single, same(group));
    });

    test('keeps a timed-out proxy while it is the selected one', () {
      final groups = hide(
        groups: [group],
        delayMap: {
          defaultTestUrl: {'slow': -1},
        },
        selectedMap: {'sel': 'slow'},
      );
      expect(groups.single.all.map((proxy) => proxy.name), [
        'fast',
        'slow',
        'untested',
      ]);
    });

    test('keeps a timed-out pinned proxy, hides unpinned timeouts', () {
      final groups = hide(
        groups: [group],
        delayMap: {
          defaultTestUrl: {'fast': 120, 'slow': -1, 'untested': -1},
        },
        pinnedByGroup: {
          'sel': ['slow'],
        },
      );
      expect(groups.single.all.map((proxy) => proxy.name), ['fast', 'slow']);
    });

    test('keeps built-in adapters a delay probe cannot reach', () {
      const withBuiltins = Group(
        name: 'sel',
        type: GroupType.Selector,
        all: [
          Proxy(name: 'slow', type: 'ss'),
          Proxy(name: 'REJECT', type: 'Reject'),
          Proxy(name: 'PASS', type: 'Pass'),
          Proxy(name: 'blocked', type: 'Selector'),
        ],
      );
      const blocked = Group(
        name: 'blocked',
        type: GroupType.Selector,
        all: [Proxy(name: 'REJECT', type: 'Reject')],
      );
      final groups = hide(
        groups: [withBuiltins, blocked],
        delayMap: {
          defaultTestUrl: {'slow': -1, 'REJECT': -1, 'PASS': -1},
        },
      );
      expect(groups.first.all.map((proxy) => proxy.name), [
        'REJECT',
        'PASS',
        'blocked',
      ]);
    });

    test('keeps a nested group even when delayMap times out its name', () {
      const parent = Group(
        name: 'sel',
        type: GroupType.Selector,
        all: [
          Proxy(name: 'slow', type: 'ss'),
          Proxy(name: 'nested', type: 'Selector'),
        ],
      );
      const nested = Group(
        name: 'nested',
        type: GroupType.Selector,
        all: [Proxy(name: 'leaf', type: 'ss')],
      );
      final groups = hide(
        groups: [parent, nested],
        delayMap: {
          defaultTestUrl: {'slow': -1, 'nested': -1},
        },
      );
      expect(groups.first.all.map((proxy) => proxy.name), ['nested']);
    });

    test("reads a group's own test url", () {
      const withTestUrl = Group(
        name: 'sel',
        type: GroupType.Selector,
        testUrl: 'https://group.test',
        all: [
          Proxy(name: 'fast', type: 'ss'),
          Proxy(name: 'slow', type: 'ss'),
        ],
      );
      expect(
        hide(
          groups: [withTestUrl],
          delayMap: {
            defaultTestUrl: {'slow': -1},
          },
        ).single.all,
        hasLength(2),
      );
      expect(
        hide(
          groups: [withTestUrl],
          delayMap: {
            'https://group.test': {'slow': -1},
          },
        ).single.all.map((proxy) => proxy.name),
        ['fast'],
      );
    });

    test('keeps the whole group when every proxy timed out', () {
      final groups = hide(
        groups: [group],
        delayMap: {
          defaultTestUrl: {'fast': -1, 'slow': -1, 'untested': -1},
        },
      );
      expect(groups.single, same(group));
    });

    test('debounce keeps a recovering proxy hidden despite a success', () {
      final groups = hide(
        groups: [group],
        delayMap: {
          defaultTestUrl: {'fast': 120, 'slow': 130},
        },
        hideDebounce: {(defaultTestUrl, 'slow'): true},
      );
      expect(groups.single.all.map((proxy) => proxy.name), [
        'fast',
        'untested',
      ]);
    });

    test('debounce never hides a pinned proxy or a whole group', () {
      final pinned = hide(
        groups: [group],
        delayMap: {
          defaultTestUrl: {'slow': 130},
        },
        pinnedByGroup: {
          'sel': ['slow'],
        },
        hideDebounce: {(defaultTestUrl, 'slow'): true},
      );
      expect(pinned.single.all.map((proxy) => proxy.name), [
        'fast',
        'slow',
        'untested',
      ]);
      final whole = hide(
        groups: [group],
        delayMap: {
          defaultTestUrl: {'fast': 120, 'slow': 130, 'untested': 140},
        },
        hideDebounce: {
          (defaultTestUrl, 'fast'): true,
          (defaultTestUrl, 'slow'): true,
          (defaultTestUrl, 'untested'): true,
        },
      );
      expect(whole.single, same(group));
    });

    test('returns the input list when delayMap has no timed-out entries', () {
      final input = [group];
      expect(hide(groups: input, delayMap: const {}), same(input));
      expect(
        hide(
          groups: input,
          delayMap: const {
            defaultTestUrl: {'fast': 40, 'slow': 80},
          },
        ),
        same(input),
      );
    });
  });
}
