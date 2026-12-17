import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tianquan_connect/models/app_settings.dart';
import 'package:tianquan_connect/models/node_config.dart';
import 'package:tianquan_connect/services/config_generator.dart';

void main() {
  final sampleNodes = <NodeConfig>[
    const NodeConfig(
      id: 'london01',
      name: '天泉-欧洲伦敦',
      server: '35.246.10.20',
      port: 443,
      uuid: '11111111-2222-3333-4444-555555555555',
      publicKey: 'm4w8cW3f8zQ6qN4J5H9L1P3R5T7V9X1Z3B5D7F9H1J0',
      shortId: 'a1b2c3d4',
      sni: 'www.microsoft.com',
    ),
    const NodeConfig(
      id: 'seoul02',
      name: '天泉-亚太首尔',
      server: '34.64.20.30',
      port: 443,
      uuid: 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee',
      publicKey: 'n5x9dX4g9aR7rO5K6I0M2Q4S6U8W0Y2A4C6E8G0I2K1',
      shortId: 'e5f60718',
      sni: 'www.microsoft.com',
    ),
  ];

  group('ConfigGenerator sing-box v1.14+ 规范验证', () {
    test('智能分流模式应生成 v1.14 类型化 DNS、离线 SRS 规则集与双节点 urltest', () {
      final generated = ConfigGenerator.generate(
        nodes: sampleNodes,
        settings: const AppSettings(
          mtu: 1360,
          routingMode: RoutingMode.smart,
          windowsProxyMode: WindowsProxyMode.systemProxy,
        ),
        platformMode: TargetPlatformMode.windowsSystemProxy,
        geositeCnPath: 'assets/rules/geosite-cn.srs',
        geoipCnPath: 'assets/rules/geoip-cn.srs',
        cacheFilePath: 'cache.db',
      );

      final map = generated.configMap;

      // 1. 验证 DNS 严格使用 v1.14+ 新版 type + server 字段，禁止遗留 address 字段
      final dns = map['dns'] as Map<String, dynamic>;
      final servers = (dns['servers'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      expect(servers.length, 2);
      for (final s in servers) {
        expect(s.containsKey('address'), isFalse);
        expect(s.containsKey('type'), isTrue);
        expect(s.containsKey('server'), isTrue);
      }
      expect(servers[0]['type'], 'https');
      expect(servers[0]['detour'], 'proxy-select');
      expect(servers[1]['type'], 'udp');
      expect(servers[1]['server'], '223.5.5.5');

      // 2. 验证出站拓扑
      final outbounds = (map['outbounds'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      expect(outbounds[0]['tag'], 'proxy-select');
      expect(outbounds[0]['type'], 'selector');
      expect(outbounds[0]['default'], 'auto-best');
      expect(outbounds[1]['tag'], 'auto-best');
      expect(outbounds[1]['type'], 'urltest');
      expect(outbounds[1]['tolerance'], 50);
      expect(outbounds[2]['flow'], 'xtls-rprx-vision');
      expect(outbounds[2]['packet_encoding'], 'xudp');

      // 3. 验证路由规则防环路与本地二进制 .srs
      final route = map['route'] as Map<String, dynamic>;
      expect(route['auto_detect_interface'], isTrue);
      expect(route['default_domain_resolver'], 'dns-direct');
      expect(route['final'], 'proxy-select');
      final ruleSets = (route['rule_set'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      expect(ruleSets.length, 2);
      expect(ruleSets.first['type'], 'local');
      expect(ruleSets.first['format'], 'binary');

      // 4. 验证 Clash API 动态密钥
      final experimental = map['experimental'] as Map<String, dynamic>;
      final clashApi = experimental['clash_api'] as Map<String, dynamic>;
      expect(clashApi['external_controller'], '127.0.0.1:19090');
      expect((clashApi['secret'] as String).length, greaterThanOrEqualTo(16));
    });

    test('全局代理模式应仅绕过局域网且不加载 CN 规则集', () {
      final generated = ConfigGenerator.generate(
        nodes: sampleNodes,
        settings: const AppSettings(routingMode: RoutingMode.global),
        platformMode: TargetPlatformMode.windowsTun,
        geositeCnPath: 'assets/rules/geosite-cn.srs',
        geoipCnPath: 'assets/rules/geoip-cn.srs',
        cacheFilePath: 'cache.db',
      );

      final route = generated.configMap['route'] as Map<String, dynamic>;
      expect(route.containsKey('rule_set'), isFalse);

      final inbounds = (generated.configMap['inbounds'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      expect(inbounds.first['type'], 'tun');
      expect(inbounds.first['interface_name'], 'TianQuan-TUN');
      expect(inbounds.first['mtu'], 1360);
      expect(inbounds.first['auto_route'], isTrue);
      expect(inbounds.first['strict_route'], isTrue);
    });

    test('Android TUN 模式应包含自身包名及用户排除包名', () {
      final generated = ConfigGenerator.generate(
        nodes: sampleNodes,
        settings: const AppSettings(
          mtu: 1360,
          excludedPackages: <String>['com.tencent.mm', 'com.ss.android.lark'],
        ),
        platformMode: TargetPlatformMode.androidTun,
        geositeCnPath: 'assets/rules/geosite-cn.srs',
        geoipCnPath: 'assets/rules/geoip-cn.srs',
        cacheFilePath: 'cache.db',
      );

      final inbounds = (generated.configMap['inbounds'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      final tun = inbounds.first;
      expect(tun['stack'], 'gvisor');
      final addresses = (tun['address'] as List<dynamic>).cast<String>();
      expect(addresses, contains('172.19.0.1/30'));
      expect(addresses, contains('fdfe:dcba:9876::1/126'));
      final excluded = (tun['exclude_package'] as List<dynamic>).cast<String>();
      expect(excluded, contains('com.tianquan.connect'));
      expect(excluded, contains('com.tencent.mm'));
      expect(excluded, contains('com.ss.android.lark'));
    });

    test('若环境提供真实 sing-box 二进制，则执行 sing-box check 真实校验', () async {
      final singBoxBin = Platform.environment['TIANQUAN_SING_BOX_BIN'];
      if (singBoxBin == null ||
          singBoxBin.isEmpty ||
          !File(singBoxBin).existsSync()) {
        return;
      }

      final tempDir = await Directory.systemTemp.createTemp('tq_check_');
      try {
        for (final mode in TargetPlatformMode.values) {
          for (final routing in RoutingMode.values) {
            final generated = ConfigGenerator.generate(
              nodes: sampleNodes,
              settings: AppSettings(mtu: 1360, routingMode: routing),
              platformMode: mode,
              geositeCnPath: File('assets/rules/geosite-cn.srs').absolute.path,
              geoipCnPath: File('assets/rules/geoip-cn.srs').absolute.path,
              cacheFilePath: '${tempDir.path}/cache.db',
            );
            final cfgFile =
                File('${tempDir.path}/cfg_${mode.name}_${routing.name}.json');
            await cfgFile.writeAsString(generated.jsonString);

            final res = await Process.run(
              singBoxBin,
              <String>['check', '-c', cfgFile.path],
            );
            expect(
              res.exitCode,
              0,
              reason:
                  'sing-box check 失败 (${mode.name}/${routing.name}): ${res.stderr} ${res.stdout}',
            );
          }
        }
      } finally {
        await tempDir.delete(recursive: true);
      }
    });
  });
}
