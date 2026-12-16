import 'dart:convert';
import 'dart:math';

/// VLESS + Reality + XTLS-Vision 节点不可变数据模型
class NodeConfig {
  const NodeConfig({
    required this.id,
    required this.name,
    required this.server,
    required this.port,
    required this.uuid,
    required this.publicKey,
    this.shortId = '',
    this.sni = 'www.microsoft.com',
    this.fingerprint = 'chrome',
    this.flow = 'xtls-rprx-vision',
    this.createdAtMs = 0,
  });

  /// 唯一标识，同时用作 sing-box outbound ASCII tag（避免中文/Emoji/重名冲突）
  final String id;

  /// 用户可见节点名称（如「天泉-欧洲伦敦」）
  final String name;

  /// 服务器地址（IPv4、IPv6 或域名）
  final String server;

  /// 服务器监听端口
  final int port;

  /// VLESS UUID
  final String uuid;

  /// Reality X25519 公钥 (pbk)
  final String publicKey;

  /// Reality ShortId (sid)
  final String shortId;

  /// TLS / Reality 伪装域名 (sni)
  final String sni;

  /// uTLS 浏览器指纹 (fp)，默认 chrome
  final String fingerprint;

  /// XTLS 流控模式，默认 xtls-rprx-vision
  final String flow;

  /// 导入时间戳（毫秒）
  final int createdAtMs;

  /// 用于 sing-box 配置中的安全出站标签
  String get outboundTag => 'tq_$id';

  /// 脱敏摘要，便于节点列表展示
  String get endpointLabel => '$server:$port';

  NodeConfig copyWith({
    String? id,
    String? name,
    String? server,
    int? port,
    String? uuid,
    String? publicKey,
    String? shortId,
    String? sni,
    String? fingerprint,
    String? flow,
    int? createdAtMs,
  }) {
    return NodeConfig(
      id: id ?? this.id,
      name: name ?? this.name,
      server: server ?? this.server,
      port: port ?? this.port,
      uuid: uuid ?? this.uuid,
      publicKey: publicKey ?? this.publicKey,
      shortId: shortId ?? this.shortId,
      sni: sni ?? this.sni,
      fingerprint: fingerprint ?? this.fingerprint,
      flow: flow ?? this.flow,
      createdAtMs: createdAtMs ?? this.createdAtMs,
    );
  }

  /// 生成标准 vless:// Reality 分享链接
  String toVlessUri() {
    final hostPart = server.contains(':') && !server.startsWith('[')
        ? '[$server]'
        : server;
    final params = <String, String>{
      'encryption': 'none',
      'flow': flow,
      'security': 'reality',
      'sni': sni,
      'fp': fingerprint,
      'pbk': publicKey,
      if (shortId.isNotEmpty) 'sid': shortId,
      'type': 'tcp',
      'headerType': 'none',
    };
    final query = params.entries
        .map(
          (e) =>
              '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}',
        )
        .join('&');
    final fragment = Uri.encodeComponent(name);
    return 'vless://$uuid@$hostPart:$port?$query#$fragment';
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'id': id,
      'name': name,
      'server': server,
      'port': port,
      'uuid': uuid,
      'publicKey': publicKey,
      'shortId': shortId,
      'sni': sni,
      'fingerprint': fingerprint,
      'flow': flow,
      'createdAtMs': createdAtMs,
    };
  }

  factory NodeConfig.fromJson(Map<String, dynamic> json) {
    return NodeConfig(
      id: (json['id'] as String?)?.trim().isNotEmpty == true
          ? (json['id'] as String).trim()
          : _generateId(),
      name: (json['name'] as String?) ?? '天泉节点',
      server: (json['server'] as String?) ?? '',
      port: (json['port'] as num?)?.toInt() ?? 443,
      uuid: (json['uuid'] as String?) ?? '',
      publicKey: (json['publicKey'] as String?) ?? '',
      shortId: (json['shortId'] as String?) ?? '',
      sni: (json['sni'] as String?) ?? 'www.microsoft.com',
      fingerprint: (json['fingerprint'] as String?) ?? 'chrome',
      flow: (json['flow'] as String?) ?? 'xtls-rprx-vision',
      createdAtMs: (json['createdAtMs'] as num?)?.toInt() ?? 0,
    );
  }

  /// 解析单条 vless:// Reality 分享链接（兼容 3x-ui 与本仓库 deploy_reality_node.sh）
  static NodeConfig parseVlessUri(String rawInput) {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) {
      throw const FormatException('节点链接为空');
    }
    if (!trimmed.toLowerCase().startsWith('vless://')) {
      throw const FormatException('仅支持 vless:// 开头的 Reality 节点链接');
    }

    // 拆离 #备注，避免未百分号编码的中文/空格导致 Uri.parse 失败
    final hashIndex = trimmed.indexOf('#');
    final mainPart = hashIndex >= 0 ? trimmed.substring(0, hashIndex) : trimmed;
    final rawFragment = hashIndex >= 0 ? trimmed.substring(hashIndex + 1) : '';

    final uri = Uri.tryParse(mainPart);
    if (uri == null) {
      throw const FormatException('vless:// 链接格式无法解析，请检查是否完整复制');
    }

    final uuid = Uri.decodeComponent(uri.userInfo).trim();
    if (uuid.isEmpty) {
      throw const FormatException('链接缺少有效 UUID');
    }

    final host = uri.host.trim();
    if (host.isEmpty) {
      throw const FormatException('链接缺少服务器地址');
    }

    final port = uri.hasPort ? uri.port : 443;
    if (port < 1 || port > 65535) {
      throw FormatException('服务器端口超出有效范围: $port');
    }

    final query = uri.queryParameters;
    final security = (query['security'] ?? 'reality').trim().toLowerCase();
    if (security != 'reality') {
      throw FormatException('仅支持 Reality 协议节点（当前 security=$security）');
    }

    final pbk = (query['pbk'] ?? query['publicKey'] ?? '').trim();
    if (pbk.isEmpty) {
      throw const FormatException('链接缺少 Reality 公钥参数 (pbk)');
    }

    final sid = (query['sid'] ?? query['shortId'] ?? '').trim();
    final sni = (query['sni'] ?? query['serverName'] ?? 'www.microsoft.com')
        .trim();
    final fp = (query['fp'] ?? query['fingerprint'] ?? 'chrome').trim();
    final flow = (query['flow'] ?? 'xtls-rprx-vision').trim();

    String decodedName = '';
    if (rawFragment.isNotEmpty) {
      try {
        decodedName = Uri.decodeComponent(rawFragment).trim();
      } catch (_) {
        decodedName = rawFragment.trim();
      }
    }
    if (decodedName.isEmpty) {
      decodedName = '天泉节点-$host';
    }

    return NodeConfig(
      id: _generateId(),
      name: decodedName,
      server: host,
      port: port,
      uuid: uuid,
      publicKey: pbk,
      shortId: sid,
      sni: sni.isEmpty ? 'www.microsoft.com' : sni,
      fingerprint: fp.isEmpty ? 'chrome' : fp,
      flow: flow.isEmpty ? 'xtls-rprx-vision' : flow,
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
    );
  }

  /// 批量解析多行或以空格分隔的 vless:// 链接（同时支持纯文本与 Base64 订阅内容）
  static NodeBatchParseResult parseBatch(String rawText) {
    var content = rawText.trim();
    if (content.isEmpty) {
      return const NodeBatchParseResult(
        nodes: <NodeConfig>[],
        errors: <String>['粘贴内容为空'],
      );
    }

    // 若整段文本不含 vless://，尝试按 Base64 订阅解码
    if (!content.toLowerCase().contains('vless://')) {
      final decoded = _tryDecodeBase64(content);
      if (decoded != null && decoded.toLowerCase().contains('vless://')) {
        content = decoded;
      }
    }

    final lines = content
        .split(RegExp(r'[\r\n]+'))
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();

    final parsed = <NodeConfig>[];
    final errors = <String>[];

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (!line.toLowerCase().startsWith('vless://')) {
        errors.add('第 ${i + 1} 行非 vless:// 链接，已跳过');
        continue;
      }
      try {
        parsed.add(parseVlessUri(line));
      } on FormatException catch (e) {
        errors.add('第 ${i + 1} 行解析失败：${e.message}');
      } catch (e) {
        errors.add('第 ${i + 1} 行解析异常：$e');
      }
    }

    return NodeBatchParseResult(nodes: parsed, errors: errors);
  }

  /// 判断两个节点是否指向同一服务端点与凭证（用于导入去重更新）
  bool isSameEndpoint(NodeConfig other) {
    return server == other.server &&
        port == other.port &&
        uuid == other.uuid &&
        publicKey == other.publicKey;
  }

  static String? _tryDecodeBase64(String input) {
    try {
      final normalized = base64.normalize(
        input.replaceAll(RegExp(r'\s+'), ''),
      );
      return utf8.decode(base64.decode(normalized), allowMalformed: true);
    } catch (_) {
      return null;
    }
  }

  static String _generateId() {
    final random = Random.secure();
    final bytes = List<int>.generate(6, (_) => random.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }
}

/// 批量导入解析结果
class NodeBatchParseResult {
  const NodeBatchParseResult({
    required this.nodes,
    required this.errors,
  });

  final List<NodeConfig> nodes;
  final List<String> errors;
}
