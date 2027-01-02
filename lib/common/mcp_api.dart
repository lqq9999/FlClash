import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// MCP (Model Context Protocol) Streamable HTTP server, minimal tool set.
/// Pure Dart so the protocol layer can be exercised without the app.
const mcpPort = 28767;

const mcpProtocolVersions = ['2025-06-18', '2025-03-26', '2024-11-05'];

/// LAN addresses worth showing for MCP, best first: TUN fake-IP and
/// link-local dropped, virtual interfaces below physical ones.
List<String> rankLanAddresses(
  List<({String interface, String address})> candidates,
) {
  final scored = <({int score, int index, String address})>[];
  final seen = <String>{};
  for (var i = 0; i < candidates.length; i++) {
    final candidate = candidates[i];
    final octets = candidate.address.split('.').map(int.tryParse).toList();
    if (octets.length != 4 ||
        octets.any((o) => o == null || o < 0 || o > 255)) {
      continue;
    }
    final a = octets[0]!;
    final b = octets[1]!;
    if (a == 0 ||
        a == 127 ||
        a >= 224 ||
        (a == 198 && (b == 18 || b == 19)) ||
        (a == 169 && b == 254)) {
      continue;
    }
    if (!seen.add(candidate.address)) continue;
    final range = switch ((a, b)) {
      (192, 168) => 0,
      (10, _) => 1,
      (172, >= 16 && <= 31) => 2,
      (100, >= 64 && <= 127) => 3,
      _ => 4,
    };
    final name = candidate.interface.toLowerCase();
    final virtual = RegExp(
      r'^(tun|tap|utun|wg|ppp|docker|veth|virbr|vmnet|vbox|tailscale|clash|meta|sing|shadow|vpn)',
    ).hasMatch(name);
    final mobile = RegExp(r'^(rmnet|ccmni|pdp|wwan)').hasMatch(name);
    final physical = RegExp(r'^(wlan|wifi|eth|en\d|ap\d)').hasMatch(name);
    final penalty = virtual
        ? 10
        : mobile
        ? 5
        : physical
        ? 0
        : 2;
    scored.add((
      score: range + penalty,
      index: i,
      address: candidate.address,
    ));
  }
  scored.sort(
    (x, y) => x.score != y.score ? x.score - y.score : x.index - y.index,
  );
  return [for (final item in scored) item.address];
}

class McpToolError implements Exception {
  const McpToolError(this.message);

  final String message;
}

/// Tool outcome whose side effect runs after the HTTP response is sent.
/// Switching proxies resets every connection, including this request's
/// relay chain, so the reply must leave before the switch happens.
class McpToolOutcome {
  const McpToolOutcome(this.result, {this.afterResponse});

  final Map<String, Object?> result;
  final Future<void> Function()? afterResponse;
}

abstract class McpBackend {
  String get token;
  String get version;
  Future<Object?> callTool(String name, Map<String, Object?> arguments);
}

Map<String, Object?> _tool(
  String name,
  String description,
  Map<String, Object?> properties, [
  List<String> required = const [],
]) => {
  'name': name,
  'description': description,
  'inputSchema': {
    'type': 'object',
    'properties': properties,
    'additionalProperties': false,
    if (required.isNotEmpty) 'required': required,
  },
};

Map<String, Object?> _stringProp(String description) => {
  'type': 'string',
  'description': description,
};

Map<String, Object?> _boolProp(String description) => {
  'type': 'boolean',
  'description': description,
};

Map<String, Object?> _intProp(String description) => {
  'type': 'integer',
  'description': description,
};

Map<String, Object?> _arrayProp(String description) => {
  'type': 'array',
  'description': description,
};

Map<String, Object?> _objectProp(String description) => {
  'type': 'object',
  'description': description,
};

final mcpTools = <Map<String, Object?>>[
  _tool('get_status', '运行状态、代理模式、当前订阅与流量', {}),
  _tool('list_policies', '策略组（含当前选中）与节点列表', {}),
  _tool('select_proxy', '在策略组里切换到指定节点', {
    'group': _stringProp('策略组名'),
    'proxy': _stringProp('节点名'),
  }, ['group', 'proxy']),
  _tool('test_delay', '测一个节点的延迟（毫秒，-1 超时）', {
    'proxy': _stringProp('节点名'),
  }, ['proxy']),
  _tool('list_rules', '附加规则列表，scope 为 current（当前订阅）或 global（全局）', {
    'scope': _stringProp('current 或 global，默认 current'),
  }),
  _tool(
    'add_rule',
    '新增一条附加规则，type 为 DOMAIN/DOMAIN-SUFFIX/IP-CIDR/IP-CIDR6',
    {
      'scope': _stringProp('current 或 global，默认 current'),
      'type': _stringProp('规则类型'),
      'value': _stringProp('域名或 IP 段'),
      'policy': _stringProp('策略组或节点名，DIRECT/REJECT 亦可'),
    },
    ['type', 'value', 'policy'],
  ),
  _tool('delete_rule', '删除一条附加规则，按 type+value+policy 匹配，type 为 DOMAIN/DOMAIN-SUFFIX/IP-CIDR/IP-CIDR6', {
    'scope': _stringProp('current 或 global，默认 current'),
    'type': _stringProp('规则类型'),
    'value': _stringProp('域名或 IP 段'),
    'policy': _stringProp('策略组或节点名'),
  }, ['type', 'value', 'policy']),
  _tool('list_connections', '当前活动连接（主机、链路、规则、流量）', {
    'limit': {'type': 'integer', 'description': '最多返回条数，默认 100'},
  }),
  _tool('refresh_profile', '刷新订阅（不填 name 刷新当前订阅）', {
    'name': _stringProp('订阅名，可选'),
  }),
  _tool(
    'set_mode',
    '切换代理模式：rule 规则 / global 全局 / direct 直连',
    {'mode': _stringProp('rule、global 或 direct')},
    ['mode'],
  ),
  _tool(
    'add_node',
    '添加额外节点：分享链接或圈X/Surge/Loon 节点行，一行一个',
    {'text': _stringProp('节点链接或节点行，可多行')},
    ['text'],
  ),
  _tool('get_logs', '最近日志，可按级别过滤', {
    'limit': {'type': 'integer', 'description': '最多返回条数，默认 100'},
    'level': _stringProp('级别过滤，如 info/warning/error，可选'),
  }),
  _tool('get_exit_geo', '查落地 IP 与地区（不填 proxy 查当前出口）', {
    'proxy': _stringProp('节点名，可选'),
  }),
  _tool('close_connections', '关闭连接（不填 ids 关全部）', {
    'ids': {
      'type': 'array',
      'items': {'type': 'integer'},
      'description': '连接 id 列表，可选',
    },
  }),
  _tool('switch_profile', '切换到指定订阅', {
    'name': _stringProp('订阅名'),
  }, ['name']),
  _tool(
    'set_vpn',
    '启动或停止 VPN',
    {
      'running': {'type': 'boolean', 'description': 'true 启动，false 停止'},
    },
    ['running'],
  ),
  _tool('test_speed', '测一个节点的真实下载速度（MB/s，耗时较长）', {
    'proxy': _stringProp('节点名'),
  }, ['proxy']),
  _tool('query_route', '查域名会走哪个策略组/节点（GEOSITE/GEOIP 规则不评估）', {
    'domain': _stringProp('域名'),
  }, ['domain']),
  _tool('backup_webdav', '立即备份到 WebDAV', {}),
  _tool('get_traffic', '流量统计（实时速率与累计）', {}),
  _tool('list_profiles', '订阅列表（不含订阅链接）', {}),
  _tool('get_node', '节点详情，密码/密钥等敏感字段打码', {
    'proxy': _stringProp('节点名'),
  }, ['proxy']),
  _tool('test_group_delay', '测一个策略组全部成员的延迟（毫秒，-1 超时）', {
    'group': _stringProp('策略组名'),
  }, ['group']),
  _tool('get_dns', '当前 DNS 配置', {}),
  _tool('get_tailscale', '内置 Tailscale 状态与设备列表（不含密钥）', {}),
  _tool('list_extra_nodes', '额外节点列表（名称、协议、来源，不含密码）', {}),
  _tool('delete_extra_node', '按名称删一个额外节点', {
    'name': _stringProp('节点名'),
    'source': _stringProp('来源名（手动/本地文件/节点订阅的集合名），重名时必填'),
    'confirm': _boolProp('必须为 true 才执行'),
  }, ['name', 'confirm']),
  _tool('refresh_node_subscription', '刷新节点订阅（不填 name 刷新全部）', {
    'name': _stringProp('节点订阅名，可选'),
  }),
  _tool('add_profile', '用订阅链接新增订阅', {
    'url': _stringProp('订阅链接'),
    'name': _stringProp('订阅名，可选'),
  }, ['url']),
  _tool('delete_profile', '按名称删订阅（当前在用的不能删）', {
    'name': _stringProp('订阅名'),
    'confirm': _boolProp('必须为 true 才执行'),
  }, ['name', 'confirm']),
  _tool(
    'set_profile_auto_update',
    '改订阅自动更新开关与间隔（普通订阅和节点订阅都可）',
    {
      'name': _stringProp('订阅名'),
      'enabled': {'type': 'boolean', 'description': 'true 开，false 关'},
      'interval_minutes': {
        'type': 'integer',
        'description': '间隔分钟数，可选，不填保持原样',
      },
    },
    ['name', 'enabled'],
  ),
  _tool('export_share_link', '导出某节点的分享链接', {
    'proxy': _stringProp('节点名'),
    'confirm': _boolProp('必须为 true 才执行（含节点凭据）'),
  }, ['proxy', 'confirm']),
  _tool(
    'set_tun',
    'TUN 开关（仅桌面，安卓请用 set_vpn）',
    {
      'enabled': {'type': 'boolean', 'description': 'true 开，false 关'},
    },
    ['enabled'],
  ),
  _tool(
    'set_system_proxy',
    '系统代理开关（仅桌面）',
    {
      'enabled': {'type': 'boolean', 'description': 'true 开，false 关'},
    },
    ['enabled'],
  ),
  _tool('restart_core', '重启内核', {}),
  _tool('list_speed_results', '已存的真实测速结果（当前订阅，不触发新测速）', {}),
  _tool('pin_proxy', '置顶或取消置顶节点（不填 group 对所有含它的组生效）', {
    'proxy': _stringProp('节点名'),
    'pinned': {'type': 'boolean', 'description': 'true 置顶，false 取消'},
    'group': _stringProp('策略组名，可选'),
  }, ['proxy', 'pinned']),
  _tool('get_settings', '全部可写设置当前值（app/clash/network/vpn/theme/proxy/backup 分组，不含密码令牌）', {}),
  _tool('set_setting', '写一项设置，key 为点分路径如 clash.allowLan、app.delayTestTimeout、proxy.sortMode，可用键见 get_settings', {
    'key': _stringProp('设置键，如 clash.mixedPort'),
    'value': {'description': '新值，类型随键（布尔/数字/字符串/数组/对象/null）'},
    'confirm': _boolProp('危险键（allowLan/外部控制器/关证书校验/PAC/非回环监听）必须为 true'),
  }, ['key', 'value']),
  _tool('get_override', '覆写项读取，scope global 全局或 current 当前订阅，section dns/tun/ntp/sniffer/general', {
    'scope': _stringProp('global 或 current，默认 current'),
    'section': _stringProp('dns/tun/ntp/sniffer/general'),
    'key': _stringProp('覆写键，可选，不填列全部'),
  }, ['section']),
  _tool('set_override', '覆写项写入，value 为 null 移除覆写恢复默认', {
    'scope': _stringProp('global 或 current，默认 current'),
    'section': _stringProp('dns/tun/ntp/sniffer/general'),
    'key': _stringProp('覆写键，如 fake-ip-range'),
    'value': {'description': '新值，null 表示移除覆写'},
    'confirm': _boolProp('dns.listen 改为非回环监听时必须为 true'),
  }, ['section', 'key', 'value']),
  _tool('manage_user_agents', 'User-Agent 列表管理，action list/add/delete/select', {
    'action': _stringProp('list/add/delete/select，默认 list'),
    'ua': _stringProp('UA 字符串，select 时空或 default 恢复默认'),
  }),
  _tool('manage_filters', '节点过滤器管理，action list/add/delete', {
    'action': _stringProp('list/add/delete，默认 list'),
    'label': _stringProp('过滤器名称'),
    'regex': _stringProp('正则表达式，add 时必填'),
  }),
  _tool('set_chain_dialer', '给节点设前置代理（链式），target 为组名或节点名，空为取消', {
    'proxy': _stringProp('节点名'),
    'target': _stringProp('前置组名或节点名，空为取消'),
  }, ['proxy', 'target']),
  _tool('get_chain_dialers', '当前订阅的链式前置代理设置列表', {
    'profile': _stringProp('订阅名，可选默认当前'),
  }),
  _tool('add_to_extra_nodes', '把运行配置里的节点存为额外节点（经分享链接转换，无链接的协议不支持）', {
    'proxy': _stringProp('节点名'),
  }, ['proxy']),
  _tool('set_node_flag', '手动设置节点国旗，countryCode 为国家代码，空恢复自动，none 为无旗', {
    'proxy': _stringProp('节点名'),
    'countryCode': _stringProp('国家代码如 HK/JP，空恢复自动'),
  }, ['proxy', 'countryCode']),
  _tool('set_pinned_list', '整表设置某策略组置顶顺序，proxies 为有序节点名数组，空数组清空', {
    'group': _stringProp('策略组名'),
    'proxies': _arrayProp('有序节点名数组'),
  }, ['group', 'proxies']),
  _tool('test_group_speed', '整组测真实下载速度（耗时长），onlyMissing 只测没结果的', {
    'group': _stringProp('策略组名'),
    'onlyMissing': _boolProp('只测没有速度结果的，可选'),
    'confirm': _boolProp('必须为 true 才执行（每节点真实下载，耗流量耗时间）'),
  }, ['group', 'confirm']),
  _tool('rename_profile', '订阅改名', {
    'name': _stringProp('原订阅名'),
    'newName': _stringProp('新名称'),
  }, ['name', 'newName']),
  _tool('reorder_profiles', '订阅排序，names 为有序订阅名数组，未列出的保持相对顺序接在后面', {
    'names': _arrayProp('有序订阅名数组'),
  }, ['names']),
  _tool('refresh_all_profiles', '刷新全部订阅与节点订阅，同步等待全部完成并逐个报成败（耗时长）', {}),
  _tool('set_profile_trust_inbounds', '信任订阅入站开关', {
    'name': _stringProp('订阅名'),
    'enabled': _boolProp('true 信任，false 不信任'),
  }, ['name', 'enabled']),
  _tool('add_builtin_profile', '添加内置保底配置文件', {}),
  _tool('get_included_extra_nodes', '某订阅勾选包含的额外节点与组位置', {
    'profile': _stringProp('订阅名，可选默认当前'),
  }),
  _tool('set_included_extra_nodes', '设置某订阅包含的额外节点与「额外节点」组位置（first/last/after:组名）', {
    'profile': _stringProp('订阅名，可选默认当前'),
    'nodes': _arrayProp('节点名数组，重名可用 来源名|节点名'),
    'position': _stringProp('first/last/after:组名，可选'),
  }),
  _tool('edit_extra_node', '改额外节点字段，fields 为字段补丁（null 删字段，含 name 改名）', {
    'name': _stringProp('节点名'),
    'source': _stringProp('来源集合名，可选消歧'),
    'fields': _objectProp('字段补丁对象'),
    'confirm': _boolProp('必须为 true 才执行'),
  }, ['name', 'fields', 'confirm']),
  _tool('delete_extra_nodes', '批量删除额外节点', {
    'names': _arrayProp('节点名数组'),
    'source': _stringProp('来源集合名，可选'),
    'confirm': _boolProp('必须为 true 才执行'),
  }, ['names', 'confirm']),
  _tool('export_share_links', '批量导出节点分享链接，不支持的跳过并报数', {
    'names': _arrayProp('节点名数组'),
    'confirm': _boolProp('必须为 true 才执行（含节点凭据）'),
  }, ['names', 'confirm']),
  _tool('set_exit_target', '扩展页出口映射，target 为实际组/节点名，空恢复默认', {
    'profile': _stringProp('订阅名，可选默认当前'),
    'exit': _stringProp('出口名'),
    'target': _stringProp('目标组或节点名，空恢复默认'),
  }, ['exit', 'target']),
  _tool('select_profile_script', '给订阅选择扩展脚本，script 为脚本名，空为无', {
    'profile': _stringProp('订阅名，可选默认当前'),
    'script': _stringProp('脚本名，空为无'),
  }, ['script']),
  _tool('list_scripts', '扩展脚本列表（名称）', {}),
  _tool('set_global_rule_enabled', '全局附加规则在某订阅逐条启用或停用', {
    'profile': _stringProp('订阅名，可选默认当前'),
    'type': _stringProp('规则类型'),
    'value': _stringProp('域名或 IP 段'),
    'policy': _stringProp('策略组或节点名'),
    'enabled': _boolProp('true 启用，false 在该订阅停用'),
  }, ['type', 'value', 'policy', 'enabled']),
  _tool('list_webdav_backups', 'WebDAV 历史备份文件名列表', {}),
  _tool('restore_webdav', '从 WebDAV 恢复备份，fileName 不填用最新，option all 全部或 onlyProfiles 仅订阅，需 confirm=true', {
    'fileName': _stringProp('备份文件名，可选'),
    'option': _stringProp('all 或 onlyProfiles，默认 all'),
    'confirm': _boolProp('必须为 true 才执行'),
  }, ['confirm']),
  _tool('get_backup_status', 'WebDAV 备份状态（是否绑定、文件名、自动周期、上次备份、连通性，不含账号密码）', {}),
  _tool('set_tailscale', 'Tailscale 设置，字段均可选传了才改；关闭需 confirm=true；不含 auth key', {
    'enabled': _boolProp('启用开关'),
    'ephemeral': _boolProp('临时设备'),
    'acceptRoutes': _boolProp('接受子网路由'),
    'exitNodeAllowLanAccess': _boolProp('出口节点允许局域网访问'),
    'hostname': _stringProp('设备名，空为默认'),
    'controlUrl': _stringProp('控制服务器 URL，空为官方'),
    'dialerProxy': _stringProp('前置组或节点名，空为直连'),
    'inboundTcp': _arrayProp('入站 TCP 端口数组'),
    'inboundUdp': _arrayProp('入站 UDP 端口数组'),
    'confirm': _boolProp('关闭 Tailscale 时必须为 true'),
  }),
  _tool('set_tailscale_exit_node', '选择或清除 Tailscale 出口节点，peer 为设备名或 id，空为不用', {
    'peer': _stringProp('设备名或 id，空为清除'),
  }, ['peer']),
  _tool('ping_tailscale_peer', 'Ping 一台 Tailscale 设备', {
    'peer': _stringProp('设备名或地址'),
  }, ['peer']),
  _tool('logout_tailscale', '退出 Tailscale 登录，需 confirm=true', {
    'confirm': _boolProp('必须为 true 才执行'),
  }, ['confirm']),
  _tool('set_mitm', 'MITM HTTPS 解密设置，字段均可选；开启解密或放宽证书校验需 confirm=true', {
    'enabled': _boolProp('解密总开关'),
    'skipServerCertVerify': _boolProp('跳过服务器证书校验'),
    'autoQuicBlock': _boolProp('阻断 QUIC'),
    'h2': _boolProp('HTTP/2'),
    'decryptUntrusted': _boolProp('解密不受信连接'),
    'capture': _boolProp('HTTP 抓包开关'),
    'captureEntries': {
      'type': ['integer', 'null'],
      'description': '抓包条数上限，可选 500/1000/2000/5000/10000/20000，null 清除',
    },
    'hostnames': _arrayProp('解密主机名数组，- 前缀为排除'),
    'confirm': _boolProp('开启解密或放宽校验时必须为 true'),
  }),
  _tool('list_mitm_modules', 'MITM 模块列表（名称/启用/来源）', {}),
  _tool('set_mitm_module_enabled', '启用或停用 MITM 模块，带脚本或网络改动的启用需 confirm=true', {
    'name': _stringProp('模块名'),
    'enabled': _boolProp('true 启用，false 停用'),
    'confirm': _boolProp('有风险模块启用时必须为 true'),
  }, ['name', 'enabled']),
  _tool('update_mitm_module', '更新 MITM 模块', {
    'name': _stringProp('模块名'),
  }, ['name']),
  _tool('delete_mitm_module', '删除 MITM 模块，需 confirm=true', {
    'name': _stringProp('模块名'),
    'confirm': _boolProp('必须为 true 才执行'),
  }, ['name', 'confirm']),
  _tool('run_mitm_module_script', '运行 MITM 模块脚本任务', {
    'module': _stringProp('模块名'),
    'script': _stringProp('脚本名，多脚本时必填'),
  }, ['module']),
  _tool('update_resources', '更新资源，target 为 all/geo-mmdb/geo-asn/geo-geosite/icon-sets/rule-providers/scripts/mitm-modules，或 name 指定单个', {
    'target': _stringProp('更新目标，可选'),
    'name': _stringProp('单个资源名，可选'),
  }),
  _tool('list_resources', '资源列表（Geo/图标集/规则提供者/脚本/模块，URL 打码）', {}),
  _tool('get_access_control', '安卓应用分流（访问控制）当前设置', {}),
  _tool('set_access_control', '安卓应用分流设置，mode whitelist 白名单或 blacklist 黑名单，packages 为包名数组', {
    'enabled': _boolProp('开关'),
    'mode': _stringProp('whitelist 或 blacklist'),
    'packages': _arrayProp('包名数组，写当前模式列表'),
    'confirm': _boolProp('清空当前模式列表时必须为 true'),
  }),
  _tool('clear_dns_cache', '清空 DNS 缓存', {}),
  _tool('list_dns_queries', 'DNS 查询记录，可按关键词过滤', {
    'limit': _intProp('最多返回条数，默认 100'),
    'query': _stringProp('关键词，可选'),
  }),
  _tool('list_http_exchanges', 'MITM HTTP 抓包记录摘要（不含请求响应头）', {
    'limit': _intProp('最多返回条数，默认 50'),
  }),
  _tool('search_logs', '按关键词搜索日志', {
    'query': _stringProp('关键词'),
    'limit': _intProp('最多返回条数'),
    'level': _stringProp('级别过滤，可选'),
  }, ['query']),
  _tool('check_update', '检查应用更新（不自动安装）', {}),
  _tool('install_update', '安装已下载的更新，需 confirm=true', {
    'confirm': _boolProp('必须为 true 才执行'),
  }, ['confirm']),
  _tool('release_memory', '释放内核内存', {}),
  _tool('get_usage', '历史用量统计，period day/week/month', {
    'period': _stringProp('day/week/month'),
    'offset': _intProp('往前偏移期数，默认 0'),
  }),
  _tool('get_service_status', '服务状态检测结果，refresh 为 true 时重新检测', {
    'refresh': _boolProp('是否重新检测'),
  }),
  _tool('manage_rule_providers', '规则提供者管理，action list/add/delete/refresh，删除需 confirm=true', {
    'action': _stringProp('list/add/delete/refresh'),
    'name': _stringProp('名称，add 时可省'),
    'url': _stringProp('URL，add 时必填'),
    'confirm': _boolProp('删除时必须为 true'),
  }, ['action']),
  _tool('manage_scripts', '扩展脚本管理（仅 URL 导入），action list/add/delete/refresh，删除需 confirm=true', {
    'action': _stringProp('list/add/delete/refresh'),
    'name': _stringProp('名称'),
    'url': _stringProp('URL，add 时必填'),
    'confirm': _boolProp('删除时必须为 true'),
  }, ['action']),
  _tool('manage_icon_sets', '图标集管理，action list/add/delete/refresh，删除需 confirm=true', {
    'action': _stringProp('list/add/delete/refresh'),
    'name': _stringProp('名称'),
    'url': _stringProp('URL，add 时必填'),
    'confirm': _boolProp('删除时必须为 true'),
  }, ['action']),
  _tool('add_rules', '批量添加附加规则，支持全部规则类型（除 SUB-RULE）', {
    'scope': _stringProp('current 或 global，默认 current'),
    'rules': _arrayProp('规则数组，每条 type/value/policy，可选 noResolve/src/ruleProvider'),
    'confirm': _boolProp('含 MATCH/RULE-SET 时必须为 true'),
  }, ['rules']),
  _tool('list_custom_groups', '自定义配置的策略组列表', {
    'profile': _stringProp('订阅名，可选默认当前，须为自定义配置'),
  }),
  _tool('manage_custom_group', '自定义配置策略组增删改复制，action add/update/delete/copy，删除需 confirm=true', {
    'profile': _stringProp('订阅名，可选默认当前'),
    'action': _stringProp('add/update/delete/copy'),
    'name': _stringProp('组名'),
    'newName': _stringProp('新组名，copy 或改名时用'),
    'group': _objectProp('组定义：type/members 数组/options 对象'),
    'confirm': _boolProp('删除时必须为 true'),
    'force': _boolProp('成员不存在仍强写时必须为 true'),
  }, ['action', 'name']),
  _tool('list_node_library', '自定义节点库列表（敏感字段不输出）', {}),
  _tool('manage_node_library', '自定义节点库增删改，action add/update/delete，definition 完整节点定义或 link 分享链接，删除需 confirm=true', {
    'action': _stringProp('add/update/delete'),
    'name': _stringProp('节点名'),
    'newName': _stringProp('新节点名，改名时用'),
    'definition': _objectProp('完整节点定义对象'),
    'link': _stringProp('单条分享链接，与 definition 二选一'),
    'confirm': _boolProp('删除时、或内核不可校验仍强写时必须为 true'),
  }, ['action', 'name']),
  _tool('list_custom_dialers', '自定义配置内节点前置代理列表', {
    'profile': _stringProp('订阅名，可选默认当前'),
  }),
  _tool('set_custom_dialer', '自定义配置内节点设前置代理，target 为组名或节点库节点名，空为取消', {
    'profile': _stringProp('订阅名，可选默认当前'),
    'proxy': _stringProp('节点名'),
    'target': _stringProp('前置组或节点名，空为取消'),
  }, ['proxy', 'target']),
  _tool('get_runtime_config', '查看订阅运行时配置（敏感字段打码，限长）', {
    'profile': _stringProp('订阅名，可选默认当前'),
  }),
  _tool('export_profile', '导出订阅配置内容（敏感字段打码，不含订阅链接）', {
    'profile': _stringProp('订阅名，可选默认当前'),
  }),
  _tool('create_custom_profile', '新建自定义配置', {
    'name': _stringProp('名称'),
  }, ['name']),
  _tool('import_custom_profile', '从 URL 导入整份配置到自定义订阅，覆盖现有内容需 confirm=true', {
    'profile': _stringProp('订阅名，可选默认当前，须为自定义配置'),
    'url': _stringProp('配置 URL'),
    'confirm': _boolProp('覆盖非空配置时必须为 true'),
  }, ['url']),
];

class McpServer {
  McpServer(this._backend);

  final McpBackend _backend;
  HttpServer? _server;
  InternetAddress? _address;
  Future<void> _deferredTail = Future.value();

  bool get isRunning => _server != null;
  InternetAddress? get address => _address;

  Future<void> start(InternetAddress address) async {
    if (_server != null && _address == address) return;
    await stop();
    final server = await HttpServer.bind(address, mcpPort);
    _server = server;
    _address = address;
    server.listen((request) => unawaited(_handle(request)), onError: (_) {});
  }

  Future<void> stop() async {
    final server = _server;
    _server = null;
    _address = null;
    await server?.close(force: true);
  }

  Future<void> _handle(HttpRequest request) async {
    final deferred = <Future<void> Function()>[];
    final response = request.response;
    response.headers
      ..set('Access-Control-Allow-Origin', '*')
      ..set(
        'Access-Control-Allow-Headers',
        'Authorization, Content-Type, Mcp-Session-Id, MCP-Protocol-Version',
      )
      ..set('Access-Control-Allow-Methods', 'POST, OPTIONS')
      ..contentType = ContentType.json;
    try {
      if (request.method == 'OPTIONS') {
        response.statusCode = HttpStatus.ok;
        await response.close();
        return;
      }
      final token = _backend.token;
      if (token.isEmpty ||
          request.headers.value('authorization') != 'Bearer $token') {
        response.statusCode = HttpStatus.unauthorized;
        response.write(json.encode({'error': 'unauthorized'}));
        await response.close();
        return;
      }
      if (request.method != 'POST') {
        response.statusCode = HttpStatus.methodNotAllowed;
        response.write(json.encode({'error': 'only POST'}));
        await response.close();
        return;
      }
      final text = await utf8.decoder.bind(request).join();
      final Object? decoded;
      try {
        decoded = json.decode(text);
      } catch (_) {
        response.write(json.encode(_rpcError(null, -32700, 'parse error')));
        await response.close();
        return;
      }
      if (decoded is List) {
        final replies = <Map<String, Object?>>[];
        for (final item in decoded) {
          final reply = await _dispatch(item, deferred);
          if (reply != null) replies.add(reply);
        }
        if (replies.isEmpty) {
          response.statusCode = HttpStatus.accepted;
        } else {
          response.write(json.encode(replies));
        }
      } else {
        final reply = await _dispatch(decoded, deferred);
        if (reply == null) {
          response.statusCode = HttpStatus.accepted;
        } else {
          response.write(json.encode(reply));
        }
      }
    } catch (e) {
      response.statusCode = HttpStatus.internalServerError;
      response.write(json.encode({'error': 'internal error'}));
    }
    try {
      await response.close();
    } catch (_) {}
    for (final action in deferred) {
      _deferredTail = _deferredTail.then((_) async {
        try {
          await action();
        } catch (_) {}
      });
    }
  }

  Map<String, Object?> _rpcError(Object? id, int code, String message) => {
    'jsonrpc': '2.0',
    'id': id,
    'error': {'code': code, 'message': message},
  };

  Map<String, Object?> _rpcResult(Object? id, Object? result) => {
    'jsonrpc': '2.0',
    'id': id,
    'result': result,
  };

  Future<Map<String, Object?>?> _dispatch(
    Object? message,
    List<Future<void> Function()> deferred,
  ) async {
    if (message is! Map) return _rpcError(null, -32600, 'invalid request');
    final id = message['id'];
    final method = '${message['method'] ?? ''}';
    final params = message['params'] is Map
        ? (message['params'] as Map).cast<String, Object?>()
        : <String, Object?>{};
    if (id == null) return null;
    switch (method) {
      case 'initialize':
        final asked = '${params['protocolVersion'] ?? ''}';
        return _rpcResult(id, {
          'protocolVersion': mcpProtocolVersions.contains(asked)
              ? asked
              : mcpProtocolVersions.first,
          'capabilities': {
            'tools': {'listChanged': false},
          },
          'serverInfo': {'name': 'FlClash', 'version': _backend.version},
        });
      case 'ping':
        return _rpcResult(id, <String, Object?>{});
      case 'tools/list':
        return _rpcResult(id, {'tools': mcpTools});
      case 'tools/call':
        return _callTool(id, params, deferred);
      default:
        return _rpcError(id, -32601, 'method not found: $method');
    }
  }

  Future<Map<String, Object?>> _callTool(
    Object? id,
    Map<String, Object?> params,
    List<Future<void> Function()> deferred,
  ) async {
    final name = '${params['name'] ?? ''}';
    if (!mcpTools.any((tool) => tool['name'] == name)) {
      return _rpcError(id, -32602, 'unknown tool: $name');
    }
    final arguments = params['arguments'] is Map
        ? (params['arguments'] as Map).cast<String, Object?>()
        : <String, Object?>{};
    final tool = mcpTools.firstWhere((tool) => tool['name'] == name);
    final properties =
        ((tool['inputSchema'] as Map)['properties'] as Map).keys.cast<String>();
    final unknown = arguments.keys
        .where((key) => !properties.contains(key))
        .toList();
    if (unknown.isNotEmpty) {
      return _rpcResult(id, {
        'content': [
          {'type': 'text', 'text': '未知参数：${unknown.join('、')}'},
        ],
        'isError': true,
      });
    }
    try {
      final outcome = await _backend.callTool(name, arguments);
      final result = outcome is McpToolOutcome
          ? outcome.result
          : (outcome as Map).cast<String, Object?>();
      if (outcome is McpToolOutcome && outcome.afterResponse != null) {
        deferred.add(outcome.afterResponse!);
      }
      return _rpcResult(id, {
        'content': [
          {'type': 'text', 'text': json.encode(result)},
        ],
        'structuredContent': result,
        'isError': false,
      });
    } on McpToolError catch (e) {
      return _rpcResult(id, {
        'content': [
          {'type': 'text', 'text': e.message},
        ],
        'isError': true,
      });
    } catch (e) {
      return _rpcResult(id, {
        'content': [
          {'type': 'text', 'text': '工具执行失败'},
        ],
        'isError': true,
      });
    }
  }
}
