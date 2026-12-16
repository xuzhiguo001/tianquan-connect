import 'package:flutter_test/flutter_test.dart';
import 'package:tianquan_connect/models/node_config.dart';

void main() {
  group('NodeConfig VLESS-Reality 解析测试', () {
    test('应正确解析 deploy_reality_node.sh 生成的标准中文备注链接', () {
      const uri =
          'vless://11111111-2222-3333-4444-555555555555@35.246.10.20:443'
          '?encryption=none&flow=xtls-rprx-vision&security=reality'
          '&sni=www.microsoft.com&fp=chrome&pbk=TEST_PUBLIC_KEY_BASE64'
          '&sid=a1b2c3d4&type=tcp&headerType=none'
          '#%E5%A4%A9%E6%B3%89-%E6%AC%A7%E6%B4%B2%E4%BC%A6%E6%95%A6';

      final node = NodeConfig.parseVlessUri(uri);
      expect(node.name, '天泉-欧洲伦敦');
      expect(node.server, '35.246.10.20');
      expect(node.port, 443);
      expect(node.uuid, '11111111-2222-3333-4444-555555555555');
      expect(node.publicKey, 'TEST_PUBLIC_KEY_BASE64');
      expect(node.shortId, 'a1b2c3d4');
      expect(node.sni, 'www.microsoft.com');
      expect(node.fingerprint, 'chrome');
      expect(node.flow, 'xtls-rprx-vision');
      expect(node.outboundTag, startsWith('tq_'));
    });

    test('应兼容未 URL 编码的中文备注与 3x-ui 链接格式', () {
      const uri =
          'vless://aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee@kr.example.com:8443'
          '?type=tcp&security=reality&pbk=KR_PUB_KEY&fp=chrome'
          '&sni=www.apple.com&sid=01020304&flow=xtls-rprx-vision'
          '#天泉-亚太首尔';

      final node = NodeConfig.parseVlessUri(uri);
      expect(node.name, '天泉-亚太首尔');
      expect(node.server, 'kr.example.com');
      expect(node.port, 8443);
      expect(node.sni, 'www.apple.com');

      final serialized = node.toVlessUri();
      final reparsed = NodeConfig.parseVlessUri(serialized);
      expect(reparsed.name, node.name);
      expect(reparsed.server, node.server);
      expect(reparsed.publicKey, node.publicKey);
    });

    test('批量粘贴应解析双节点并跳过无效行', () {
      const multiline = '''
vless://11111111-2222-3333-4444-555555555555@1.1.1.1:443?security=reality&pbk=PK1&sid=11223344&sni=www.microsoft.com#天泉-伦敦
invalid-line-here
vless://aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee@2.2.2.2:8443?security=reality&pbk=PK2&sid=55667788&sni=www.microsoft.com#天泉-首尔
''';

      final batch = NodeConfig.parseBatch(multiline);
      expect(batch.nodes.length, 2);
      expect(batch.nodes[0].name, '天泉-伦敦');
      expect(batch.nodes[1].name, '天泉-首尔');
      expect(batch.errors.length, 1);
    });

    test('缺少 pbk 公钥时应抛出 FormatException', () {
      const badUri =
          'vless://11111111-2222-3333-4444-555555555555@1.1.1.1:443?security=reality#坏节点';
      expect(() => NodeConfig.parseVlessUri(badUri), throwsFormatException);
    });
  });
}
