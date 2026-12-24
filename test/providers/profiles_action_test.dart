import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/api/dto.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yaml/yaml.dart';

import '../helpers/app_paths.dart';
import '../helpers/core_mocks.dart';
import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory home;
  late CoreMocks mocks;
  late ProviderContainer container;

  setUpAll(() async {
    loadAppLocalizations(const Locale('en'));
    home = Directory.systemTemp.createTempSync('flclash-profiles-action-');
    await useAppPaths(home);
  });

  tearDownAll(() {
    if (home.existsSync()) home.deleteSync(recursive: true);
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await ModStore.ensureLoaded();
    await ModStore.setLocalNodesProfileId(null);
    mocks = coreMocks();
    when(
      () => mocks.api.checkFile(),
    ).thenAnswer((_) async => const ProfilePreview());
    container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(TestProfiles.new),
        coreHandlerProvider.overrideWithValue(mocks.controller),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;
  });

  void decodesTo(String link, List<Map<String, dynamic>> proxies) {
    when(
      () => mocks.api.decodeLinks([link]),
    ).thenAnswer((_) async => [proxies]);
  }

  Future<void> pumpHost(WidgetTester tester) async {
    const size = Size(1200, 1000);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    container.read(viewSizeProvider.notifier).value = size;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: SizedBox()),
      ),
    );
  }

  Future<List<Map>> savedProxies(Profile profile) async {
    final config = loadYaml(await (await profile.file).readAsString()) as Map;
    return [for (final proxy in config['proxies'] as List) proxy as Map];
  }

  group('addProfileFromLink with a share link', () {
    test('saves a file profile named after the proxy it holds', () async {
      const link = 'vless://id@hk.example.com:443#HK';
      decodesTo(link, [
        {'name': 'HK', 'type': 'vless', 'server': 'hk.example.com'},
      ]);

      await container
          .read(profilesActionProvider.notifier)
          .addProfileFromLink(link);

      final profile = container.read(profilesProvider).single;
      expect(profile.type, ProfileType.file);
      expect(profile.url, isEmpty);
      expect(profile.label, 'HK');
      expect(await savedProxies(profile), [
        {'name': 'HK', 'type': 'vless', 'server': 'hk.example.com'},
      ]);
      verify(() => mocks.api.checkFile()).called(1);
    });

    test('names an unnamed proxy after its server', () async {
      const link = 'ss://YWVzLTEyOC1nY206cGFzcw@ss.example.com:8388';
      decodesTo(link, [
        {'name': '', 'type': 'ss', 'server': 'ss.example.com'},
      ]);

      await container
          .read(profilesActionProvider.notifier)
          .addProfileFromLink(link, label: 'Mine');

      final profile = container.read(profilesProvider).single;
      expect(profile.label, 'Mine');
      expect((await savedProxies(profile)).single['name'], 'ss.example.com');
    });

    test('moves a proxy off a name mihomo reserves', () async {
      const link = 'trojan://pass@t.example.com:443#DIRECT';
      decodesTo(link, [
        {'name': 'DIRECT', 'type': 'trojan', 'server': 't.example.com'},
      ]);

      await container
          .read(profilesActionProvider.notifier)
          .addProfileFromLink(link);

      final profile = container.read(profilesProvider).single;
      expect((await savedProxies(profile)).single['name'], 'DIRECT-01');
    });

    testWidgets('reports a link no proxy can be read from and adds nothing', (
      tester,
    ) async {
      const link = 'vmess://not-base64';
      decodesTo(link, const []);
      await pumpHost(tester);

      await container
          .read(profilesActionProvider.notifier)
          .addProfileFromLink(link);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();

      expect(find.text(currentAppLocalizations.shareLinksInvalid), findsOne);
      expect(container.read(profilesProvider), isEmpty);
      verifyNever(() => mocks.api.checkFile());
    });
  });

  group('addProfilesFromLinks with share links', () {
    const links = [
      'vless://id@hk.example.com:443#HK',
      'trojan://pass@hk2.example.com:443#HK',
      'ss://YWVzLTEyOC1nY206cGFzcw@ss.example.com:8388',
    ];

    test('makes one profile of all their proxies', () async {
      when(() => mocks.api.decodeLinks(links)).thenAnswer(
        (_) async => [
          [
            {'name': 'HK', 'type': 'vless', 'server': 'hk.example.com'},
          ],
          [
            {'name': 'HK', 'type': 'trojan', 'server': 'hk2.example.com'},
          ],
          [
            {'name': '', 'type': 'ss', 'server': 'ss.example.com'},
          ],
        ],
      );

      await container
          .read(profilesActionProvider.notifier)
          .addProfilesFromLinks(links);

      final profile = container.read(profilesProvider).single;
      expect(profile.type, ProfileType.file);
      expect(
        profile.label,
        currentAppLocalizations.proxiesProfileLabel('HK', 3),
      );
      expect(
        [for (final proxy in await savedProxies(profile)) proxy['name']],
        ['HK', 'HK-01', 'ss.example.com'],
      );
      verify(() => mocks.api.decodeLinks(links)).called(1);
    });

    Future<void> expectBatchFailure(
      WidgetTester tester,
      List<String> links,
    ) async {
      final logs = <String>[];
      final previous = debugPrint;
      addTearDown(() => debugPrint = previous);
      debugPrint = (message, {wrapWidth}) => logs.add(message ?? '');
      await pumpHost(tester);

      await tester.runAsync(
        () => container
            .read(profilesActionProvider.notifier)
            .addProfilesFromLinks(links),
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();

      expect(logs.join(), contains('#1'));
    }

    testWidgets(
      'keeps the task number in the log and message when a subscription fails',
      (tester) async {
        globalState.packageInfo = PackageInfo(
          appName: 'FlClash',
          packageName: 'com.follow.clash',
          version: '1.0.0',
          buildNumber: '1',
        );
        await expectBatchFailure(tester, [
          'https://user:pass@a.test/sub?token=first-secret',
        ]);
        expect(find.textContaining('#1:'), findsOne);
      },
    );

    testWidgets('a malformed subscription shows the parse error', (
      tester,
    ) async {
      await expectBatchFailure(tester, [
        'https://user:pass@[bad/sub?token=first-secret',
      ]);
      expect(find.textContaining('FormatException'), findsOne);
    });

    testWidgets('a decoder failure reports its reason', (tester) async {
      when(
        () => mocks.api.decodeLinks(links),
      ).thenThrow(StateError('user:pass token=first-secret'));
      await expectBatchFailure(tester, links);
      expect(find.textContaining('user:pass token=first-secret'), findsOne);
    });

    testWidgets('names the unreadable link inside a numbered batch', (
      tester,
    ) async {
      const links = [
        'vless://user:pass@a.test:443?token=first-secret',
        'trojan://user:pass@b.test:443?token=second-secret',
      ];
      when(() => mocks.api.decodeLinks(links)).thenAnswer(
        (_) async => [
          [
            {'name': 'HK', 'type': 'vless', 'server': 'hk.example.com'},
          ],
          const [],
        ],
      );
      await expectBatchFailure(tester, links);
      final l10n = currentAppLocalizations;
      expect(
        find.text(l10n.failedItem('#1', l10n.shareLinkUnreadable(links[1]))),
        findsOne,
      );
      expect(container.read(profilesProvider), isEmpty);
      verifyNever(() => mocks.api.checkFile());
    });
  });

  group('local nodes', () {
    test('accumulates nodes, renames duplicates, deletes one', () async {
      const first = 'vless://id@hk.example.com:443#HK';
      const second = 'trojan://pass@hk2.example.com:443#HK';
      const bad = 'vmess://not-base64';
      decodesTo(first, [
        {'name': 'HK', 'type': 'vless', 'server': 'hk.example.com'},
      ]);
      when(() => mocks.api.decodeLinks([second, bad])).thenAnswer(
        (_) async => [
          [
            {'name': 'HK', 'type': 'trojan', 'server': 'hk2.example.com'},
          ],
          const [],
        ],
      );
      final action = container.read(profilesActionProvider.notifier);

      final added = await action.addLocalNodes([first]);
      expect(added.names, ['HK']);
      final more = await action.addLocalNodes([second, bad]);
      expect(more.names, ['HK-01']);
      expect(more.skipped, 1);

      final profile = container.read(profilesProvider).single;
      expect(profile.label, '本地节点');
      expect(action.isLocalNodesProfile(profile), isTrue);
      final config =
          loadYaml(await (await profile.file).readAsString()) as Map;
      expect(
        [for (final proxy in config['proxies'] as List) (proxy as Map)['name']],
        ['HK', 'HK-01'],
      );
      expect(
        ((config['proxy-groups'] as List).single as Map)['proxies'],
        ['HK', 'HK-01'],
      );
      expect(config['rules'], ['MATCH,本地节点']);

      await action.deleteLocalNode('HK');
      expect(
        [for (final node in await action.localNodes()) node['name']],
        ['HK-01'],
      );
    });

    test('picks resolve per profile and stale picks drop out', () async {
      const link = 'vless://id@hk.example.com:443#HK';
      decodesTo(link, [
        {'name': 'HK', 'type': 'vless', 'server': 'hk.example.com'},
      ]);
      final action = container.read(profilesActionProvider.notifier);
      await action.addLocalNodes([link]);
      final source = container.read(profilesProvider).single;
      final subscription = Profile.normal(label: 'sub');
      final other = Profile.normal(label: 'other');
      action.putProfile(subscription);
      action.putProfile(other);

      await action.setIncludedLocalNodes(subscription, {
        ProfilesAction.includedNodeKey(source.id, 'HK'),
        ProfilesAction.includedNodeKey(source.id, 'gone'),
      }, 'after:香港组');
      expect(
        ModStore.includedGroupPositionOf(subscription.id),
        'after:香港组',
      );
      expect(ModStore.includedGroupPositionOf(other.id), isNull);
      expect(
        [
          for (final node in await action.includedLocalNodes(subscription.id))
            node['name'],
        ],
        ['HK'],
      );
      expect(await action.includedLocalNodes(other.id), isEmpty);
      expect(
        [for (final group in await action.localNodeGroups()) group.label],
        ['本地节点'],
      );

      await action.deleteProfile(subscription.id);
      expect(ModStore.includedLocalNodesOf(subscription.id), isEmpty);
      expect(ModStore.includedGroupPositionOf(subscription.id), isNull);
    });

    test('editing keeps unshown fields and a rename keeps picks', () async {
      const link = 'vless://id@hk.example.com:443#HK';
      decodesTo(link, [
        {
          'name': 'HK',
          'type': 'vless',
          'server': 'hk.example.com',
          'port': 443,
          'uuid': 'id',
          'network': 'ws',
          'ws-opts': {'path': '/ws'},
          'x-custom': 'keep',
        },
      ]);
      final action = container.read(profilesActionProvider.notifier);
      await action.addLocalNodes([link]);
      final source = container.read(profilesProvider).single;
      final subscription = Profile.normal(label: 'sub');
      action.putProfile(subscription);
      await action.setIncludedLocalNodes(subscription, {
        ProfilesAction.includedNodeKey(source.id, 'HK'),
      });
      await ModStore.setChainDialer(subscription.id, 'HK', 'front');

      final node = (await action.localNodes()).single;
      await action.updateLocalNode('HK', {
        ...node,
        'name': 'HK2',
        'server': 'hk2.example.com',
        'port': 8443,
      });

      final edited = (await action.localNodes()).single;
      expect(edited['name'], 'HK2');
      expect(edited['server'], 'hk2.example.com');
      expect(edited['port'], 8443);
      expect(edited['ws-opts'], {'path': '/ws'});
      expect(edited['x-custom'], 'keep');
      expect(ModStore.includedLocalNodesOf(subscription.id), {
        ProfilesAction.includedNodeKey(source.id, 'HK2'),
      });
      expect(ModStore.chainDialerOf(subscription.id, 'HK2'), 'front');
      expect(
        [
          for (final node in await action.includedLocalNodes(subscription.id))
            node['name'],
        ],
        ['HK2'],
      );

      await expectLater(
        action.updateLocalNode('HK2', {...edited, 'name': '本地节点'}),
        throwsA(isA<MessageException>()),
      );
      await expectLater(
        action.updateLocalNode('HK2', {...edited, 'port': 70000}),
        throwsA(isA<MessageException>()),
      );
      expect((await action.localNodes()).single['name'], 'HK2');
    });
  });
}
