import 'dart:convert';
import 'dart:math';

import '../models/app_settings.dart';
import '../models/node_config.dart';

/// 配置生成目标运行平台
enum TargetPlatformMode {
  windowsSystemProxy,
  windowsTun,
  androidTun,
}

/// 生成的 sing-box v1.14+ 运行配置及关联控制凭证
class GeneratedSingBoxConfig {
  const GeneratedSingBoxConfig({
    required this.configMap,
    required this.jsonString,
    required this.clashApiSecret,
    required this.clashApiPort,
    required this.mixedInboundPort,
  });

  final Map<String, dynamic> configMap;
  final String jsonString;
  final String clashApiSecret;
  final int clashApiPort;
  final int mixedInboundPort;
}

/// sing-box v1.14+ 标准配置生成器
///
/// 严格遵循 sing-box 1.14.x 规范：
/// 1. 全面采用新版类型化 DNS Server（type: "udp" / "https"），禁止使用已移除的旧版 address 字段；
/// 2. 全面采用新版 Route Rule Actions（sniff / hijack-dns / route）与本地二进制规则集 .srs；
/// 3. 开启 auto_detect_interface 与 route.default_domain_resolver 杜绝路由与解析环路；
/// 4. 针对尼日利亚弱网环境，默认 MTU=1360 并启用 auto_route + strict_route。
class ConfigGenerator {
  static const int defaultClashApiPort = 19090;
  static const int defaultMixedInboundPort = 17890;
  static const String androidPackageName = 'com.tianquan.connect';
  static const String windowsTunInterfaceName = 'TianQuan-TUN';

  /// 生成动态随机 Clash API 访问密钥
  static String generateApiSecret() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  /// 生成完整 sing-box v1.14+ JSON 配置
  static GeneratedSingBoxConfig generate({
    required List<NodeConfig> nodes,
    required AppSettings settings,
    required TargetPlatformMode platformMode,
    required String geositeCnPath,
    required String geoipCnPath,
    required String cacheFilePath,
    String? clashApiSecret,
    int clashApiPort = defaultClashApiPort,
    int mixedInboundPort = defaultMixedInboundPort,
  }) {
    if (nodes.isEmpty) {
      throw ArgumentError('至少需要导入一个有效的 VLESS-Reality 节点才能生成配置');
    }

    final secret = (clashApiSecret != null && clashApiSecret.isNotEmpty)
        ? clashApiSecret
        : generateApiSecret();

    final nodeTags = nodes.map((n) => n.outboundTag).toList();
    final selectedDefault =
        (!settings.isAutoSelect && nodeTags.contains(settings.selectedOutboundTag))
            ? settings.selectedOutboundTag!
            : 'auto-best';

    final isSmartMode = settings.routingMode == RoutingMode.smart;

    final config = <String, dynamic>{
      'log': <String, dynamic>{
        'level': 'info',
        'timestamp': true,
      },
      'dns': _buildDnsSection(isSmartMode: isSmartMode),
      'inbounds': _buildInboundsSection(
        platformMode: platformMode,
        settings: settings,
        mixedInboundPort: mixedInboundPort,
      ),
      'outbounds': _buildOutboundsSection(
        nodes: nodes,
        nodeTags: nodeTags,
        selectedDefault: selectedDefault,
      ),
      'route': _buildRouteSection(
        isSmartMode: isSmartMode,
        geositeCnPath: geositeCnPath,
        geoipCnPath: geoipCnPath,
      ),
      'experimental': <String, dynamic>{
        'clash_api': <String, dynamic>{
          'external_controller': '127.0.0.1:$clashApiPort',
          'secret': secret,
        },
      },
    };

    const encoder = JsonEncoder.withIndent('  ');
    return GeneratedSingBoxConfig(
      configMap: config,
      jsonString: encoder.convert(config),
      clashApiSecret: secret,
      clashApiPort: clashApiPort,
      mixedInboundPort: mixedInboundPort,
    );
  }

  /// 构建 sing-box 1.14+ 新版类型化 DNS 配置
  static Map<String, dynamic> _buildDnsSection({required bool isSmartMode}) {
    final servers = <Map<String, dynamic>>[
      <String, dynamic>{
        'tag': 'dns-remote',
        'type': 'https',
        'server': '1.1.1.1',
        'server_port': 443,
        'path': '/dns-query',
        'detour': 'proxy-select',
      },
      <String, dynamic>{
        'tag': 'dns-direct',
        'type': 'udp',
        'server': '223.5.5.5',
      },
    ];

    final rules = <Map<String, dynamic>>[];
    if (isSmartMode) {
      rules.add(<String, dynamic>{
        'rule_set': 'geosite-cn',
        'server': 'dns-direct',
      });
    }

    return <String, dynamic>{
      'servers': servers,
      'rules': rules,
      'final': 'dns-remote',
      'strategy': 'prefer_ipv4',
    };
  }

  /// 构建入站配置（按 Windows 系统代理 / Windows TUN / Android TUN 区分）
  static List<Map<String, dynamic>> _buildInboundsSection({
    required TargetPlatformMode platformMode,
    required AppSettings settings,
    required int mixedInboundPort,
  }) {
    final safeMtu = settings.mtu.clamp(AppSettings.minMtu, AppSettings.maxMtu);

    switch (platformMode) {
      case TargetPlatformMode.windowsSystemProxy:
        return <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'mixed',
            'tag': 'mixed-in',
            'listen': '127.0.0.1',
            'listen_port': mixedInboundPort,
          },
        ];

      case TargetPlatformMode.windowsTun:
        return <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'tun',
            'tag': 'tun-in',
            'interface_name': windowsTunInterfaceName,
            'address': <String>['172.19.0.1/30'],
            'mtu': safeMtu,
            'auto_route': true,
            'strict_route': true,
            'stack': 'mixed',
          },
          <String, dynamic>{
            'type': 'mixed',
            'tag': 'mixed-in',
            'listen': '127.0.0.1',
            'listen_port': mixedInboundPort,
          },
        ];

      case TargetPlatformMode.androidTun:
        final excluded = <String>{
          androidPackageName,
          ...settings.excludedPackages.where((pkg) => pkg.trim().isNotEmpty),
        }.toList()
          ..sort();
        return <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'tun',
            'tag': 'tun-in',
            // 双栈虚拟网段，完整接管 4G+/5G 运营商 IPv4/IPv6 流量
            'address': <String>['172.19.0.1/30', 'fdfe:dcba:9876::1/126'],
            'mtu': safeMtu,
            'auto_route': true,
            'strict_route': true,
            // 非 Root Android VpnService 必须使用用户态 gvisor 协议栈，
            // 避免 system 协议栈与 exclude_package / Android netd 路由策略冲突导致 TCP 黑洞
            'stack': 'gvisor',
            'exclude_package': excluded,
          },
        ];
    }
  }

  /// 构建出站拓扑：proxy-select -> auto-best (urltest) + 各 VLESS-Reality 节点 + direct
  static List<Map<String, dynamic>> _buildOutboundsSection({
    required List<NodeConfig> nodes,
    required List<String> nodeTags,
    required String selectedDefault,
  }) {
    final outbounds = <Map<String, dynamic>>[
      <String, dynamic>{
        'type': 'selector',
        'tag': 'proxy-select',
        'outbounds': <String>['auto-best', ...nodeTags],
        'default': selectedDefault,
        'interrupt_exist_connections': false,
      },
      <String, dynamic>{
        'type': 'urltest',
        'tag': 'auto-best',
        'outbounds': nodeTags,
        'url': 'https://www.gstatic.com/generate_204',
        'interval': '3m',
        'tolerance': 50,
        'idle_timeout': '30m',
        'interrupt_exist_connections': false,
      },
    ];

    for (final node in nodes) {
      outbounds.add(<String, dynamic>{
        'type': 'vless',
        'tag': node.outboundTag,
        'server': node.server,
        'server_port': node.port,
        'uuid': node.uuid,
        'flow': node.flow,
        'packet_encoding': 'xudp',
        'tls': <String, dynamic>{
          'enabled': true,
          'server_name': node.sni,
          'utls': <String, dynamic>{
            'enabled': true,
            'fingerprint': node.fingerprint,
          },
          'reality': <String, dynamic>{
            'enabled': true,
            'public_key': node.publicKey,
            'short_id': node.shortId,
          },
        },
      });
    }

    outbounds.add(<String, dynamic>{
      'type': 'direct',
      'tag': 'direct',
    });

    return outbounds;
  }

  /// 构建路由分流规则与本地二进制 .srs 规则集引用
  static Map<String, dynamic> _buildRouteSection({
    required bool isSmartMode,
    required String geositeCnPath,
    required String geoipCnPath,
  }) {
    final rules = <Map<String, dynamic>>[
      <String, dynamic>{'action': 'sniff'},
      <String, dynamic>{'protocol': 'dns', 'action': 'hijack-dns'},
      <String, dynamic>{
        'ip_is_private': true,
        'action': 'route',
        'outbound': 'direct',
      },
    ];

    final ruleSets = <Map<String, dynamic>>[];

    if (isSmartMode) {
      rules.add(<String, dynamic>{
        'rule_set': <String>['geosite-cn', 'geoip-cn'],
        'action': 'route',
        'outbound': 'direct',
      });

      ruleSets.addAll(<Map<String, dynamic>>[
        <String, dynamic>{
          'tag': 'geosite-cn',
          'type': 'local',
          'format': 'binary',
          'path': geositeCnPath,
        },
        <String, dynamic>{
          'tag': 'geoip-cn',
          'type': 'local',
          'format': 'binary',
          'path': geoipCnPath,
        },
      ]);
    }

    return <String, dynamic>{
      'auto_detect_interface': true,
      'default_domain_resolver': 'dns-direct',
      'rules': rules,
      if (ruleSets.isNotEmpty) 'rule_set': ruleSets,
      'final': 'proxy-select',
    };
  }
}
