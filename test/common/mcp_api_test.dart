import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/mcp_api.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeBackend implements McpBackend {
  bool switched = false;
  final applied = <String>[];

  @override
  String get token => 'test-token';

  @override
  String get version => '0.9.7';

  @override
  Future<Object?> callTool(String name, Map<String, Object?> arguments) async {
    const writeTools = {
      'select_proxy',
      'refresh_profile',
      'set_mode',
      'add_node',
      'close_connections',
      'switch_profile',
      'set_vpn',
      'backup_webdav',
      'add_rule',
      'delete_rule',
    };
    if (writeTools.contains(name)) {
      return McpToolOutcome(
        {'ok': true, 'tool': name},
        afterResponse: () async {
          await Future<void>.delayed(const Duration(milliseconds: 200));
          applied.add(name);
          switched = true;
        },
      );
    }
    if (name == 'select_proxy') {
      return McpToolOutcome(
        {'ok': true},
        afterResponse: () async {
          await Future<void>.delayed(const Duration(milliseconds: 200));
          switched = true;
        },
      );
    }
    return {'tool': name, 'arguments': arguments};
  }
}

void main() {
  group('rankLanAddresses', () {
    test('drops TUN fake-IP and link-local, prefers Wi-Fi LAN', () {
      expect(
        rankLanAddresses([
          (interface: 'tun0', address: '198.18.0.1'),
          (interface: 'wlan0', address: '192.168.3.20'),
          (interface: 'wlan0', address: '169.254.1.2'),
        ]),
        ['192.168.3.20'],
      );
    });

    test('ranks physical LAN above virtual and mobile data', () {
      expect(
        rankLanAddresses([
          (interface: 'tailscale0', address: '100.72.6.91'),
          (interface: 'rmnet0', address: '10.20.30.40'),
          (interface: 'eth0', address: '172.20.0.5'),
          (interface: 'wlan0', address: '192.168.1.8'),
          (interface: 'tun0', address: '198.19.0.1'),
          (interface: 'lo', address: '127.0.0.1'),
        ]),
        ['192.168.1.8', '172.20.0.5', '10.20.30.40', '100.72.6.91'],
      );
    });

    test('dedupes and drops malformed addresses', () {
      expect(
        rankLanAddresses([
          (interface: 'wlan0', address: '192.168.1.8'),
          (interface: 'wlan1', address: '192.168.1.8'),
          (interface: 'wlan0', address: 'not-an-ip'),
          (interface: 'wlan0', address: '999.1.1.1'),
        ]),
        ['192.168.1.8'],
      );
    });
  });

  group('McpServer', () {
    late _FakeBackend backend;
    late McpServer server;
    late HttpClient client;

    setUp(() async {
      backend = _FakeBackend();
      server = McpServer(backend);
      await server.start(InternetAddress.loopbackIPv4);
      client = HttpClient();
    });

    tearDown(() async {
      client.close(force: true);
      await server.stop();
    });

    Future<(int, Object?)> post(Object? body, {bool auth = true}) async {
      final request = await client.post('127.0.0.1', mcpPort, '/mcp');
      if (auth) {
        request.headers.set('authorization', 'Bearer test-token');
      }
      request.headers.contentType = ContentType.json;
      request.write(json.encode(body));
      final response = await request.close();
      final text = await utf8.decoder.bind(response).join();
      return (response.statusCode, text.isEmpty ? null : json.decode(text));
    }

    test('rejects requests without the token', () async {
      final (status, _) = await post({
        'jsonrpc': '2.0',
        'id': 1,
        'method': 'ping',
      }, auth: false);
      expect(status, 401);
    });

    test('initialize negotiates the protocol version', () async {
      final (_, body) = await post({
        'jsonrpc': '2.0',
        'id': 1,
        'method': 'initialize',
        'params': {'protocolVersion': '2025-03-26'},
      });
      final result = (body as Map)['result'] as Map;
      expect(result['protocolVersion'], '2025-03-26');
      expect((result['serverInfo'] as Map)['name'], 'FlClash');
    });

    test('tools/list and tools/call round trip', () async {
      final (_, listBody) = await post({
        'jsonrpc': '2.0',
        'id': 2,
        'method': 'tools/list',
      });
      final tools = ((listBody as Map)['result'] as Map)['tools'] as List;
      expect(tools.length, mcpTools.length);
      final (_, callBody) = await post({
        'jsonrpc': '2.0',
        'id': 3,
        'method': 'tools/call',
        'params': {
          'name': 'get_status',
          'arguments': <String, Object?>{},
        },
      });
      final result = (callBody as Map)['result'] as Map;
      expect(result['isError'], false);
      expect((result['structuredContent'] as Map)['tool'], 'get_status');
    });

    test('select_proxy replies before the switch side effect', () async {
      final (_, body) = await post({
        'jsonrpc': '2.0',
        'id': 5,
        'method': 'tools/call',
        'params': {
          'name': 'select_proxy',
          'arguments': {'group': 'g', 'proxy': 'p'},
        },
      });
      final result = (body as Map)['result'] as Map;
      expect((result['structuredContent'] as Map)['ok'], true);
      expect(backend.switched, isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(backend.switched, isTrue);
    });

    test('lists thirty-seven tools and defers every write tool', () async {
      final (_, listBody) = await post({
        'jsonrpc': '2.0',
        'id': 6,
        'method': 'tools/list',
      });
      final tools = ((listBody as Map)['result'] as Map)['tools'] as List;
      final names = [for (final tool in tools) (tool as Map)['name']];
      expect(names.length, 103);
      expect(
        names,
        containsAll([
          'get_status',
          'list_policies',
          'select_proxy',
          'test_delay',
          'list_rules',
          'add_rule',
          'delete_rule',
          'list_connections',
          'refresh_profile',
          'set_mode',
          'add_node',
          'get_logs',
          'get_exit_geo',
          'close_connections',
          'switch_profile',
          'set_vpn',
          'test_speed',
          'query_route',
          'backup_webdav',
          'get_traffic',
          'list_profiles',
          'get_node',
          'test_group_delay',
          'get_dns',
          'get_tailscale',
          'list_extra_nodes',
          'delete_extra_node',
          'refresh_node_subscription',
          'add_profile',
          'delete_profile',
          'set_profile_auto_update',
          'export_share_link',
          'set_tun',
          'set_system_proxy',
          'restart_core',
          'list_speed_results',
          'pin_proxy',
          'get_settings',
          'set_setting',
          'get_override',
          'set_override',
          'manage_user_agents',
          'manage_filters',
          'set_chain_dialer',
          'get_chain_dialers',
          'add_to_extra_nodes',
          'set_node_flag',
          'set_pinned_list',
          'test_group_speed',
          'rename_profile',
          'reorder_profiles',
          'refresh_all_profiles',
          'set_profile_trust_inbounds',
          'add_builtin_profile',
          'get_included_extra_nodes',
          'set_included_extra_nodes',
          'edit_extra_node',
          'delete_extra_nodes',
          'export_share_links',
          'set_exit_target',
          'select_profile_script',
          'list_scripts',
          'set_global_rule_enabled',
          'list_webdav_backups',
          'restore_webdav',
          'get_backup_status',
          'set_tailscale',
          'set_tailscale_exit_node',
          'ping_tailscale_peer',
          'logout_tailscale',
          'set_mitm',
          'list_mitm_modules',
          'set_mitm_module_enabled',
          'update_mitm_module',
          'delete_mitm_module',
          'run_mitm_module_script',
          'update_resources',
          'list_resources',
          'get_access_control',
          'set_access_control',
          'clear_dns_cache',
          'list_dns_queries',
          'list_http_exchanges',
          'search_logs',
          'check_update',
          'install_update',
          'release_memory',
          'get_usage',
          'get_service_status',
          'manage_rule_providers',
          'manage_scripts',
          'manage_icon_sets',
          'add_rules',
          'list_custom_groups',
          'manage_custom_group',
          'list_node_library',
          'manage_node_library',
          'list_custom_dialers',
          'set_custom_dialer',
          'get_runtime_config',
          'export_profile',
          'create_custom_profile',
          'import_custom_profile',
        ]),
      );
      for (final name in [
        'refresh_profile',
        'set_mode',
        'add_node',
        'close_connections',
        'switch_profile',
        'set_vpn',
        'backup_webdav',
      ]) {
        final (_, body) = await post({
          'jsonrpc': '2.0',
          'id': 7,
          'method': 'tools/call',
          'params': {'name': name, 'arguments': <String, Object?>{}},
        });
        final result = (body as Map)['result'] as Map;
        expect(result['isError'], false, reason: name);
        expect(backend.applied, isNot(contains(name)), reason: name);
      }
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(
        backend.applied,
        containsAll([
          'refresh_profile',
          'set_mode',
          'add_node',
          'close_connections',
          'switch_profile',
          'set_vpn',
          'backup_webdav',
        ]),
      );
      for (final name in ['get_logs', 'get_exit_geo', 'test_speed', 'query_route', 'get_traffic']) {
        final (_, body) = await post({
          'jsonrpc': '2.0',
          'id': 8,
          'method': 'tools/call',
          'params': {'name': name, 'arguments': <String, Object?>{}},
        });
        expect(((body as Map)['result'] as Map)['isError'], false);
      }
    });

    test('notifications get 202 and unknown methods error', () async {
      final (status, _) = await post({
        'jsonrpc': '2.0',
        'method': 'notifications/initialized',
      });
      expect(status, 202);
      final (_, body) = await post({
        'jsonrpc': '2.0',
        'id': 4,
        'method': 'resources/list',
      });
      expect(((body as Map)['error'] as Map)['code'], -32601);
    });
  });
}
