import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:web_socket_channel/web_socket_channel.dart';

import '../models/app_settings.dart';

/// Clash REST API 快照：当前策略组选中状态及各节点最新延迟
class ProxyStatusSnapshot {
  const ProxyStatusSnapshot({
    required this.selectedInProxyGroup,
    required this.activeAutoBestTag,
    required this.delaysMs,
  });

  /// proxy-select 当前指向（可能是 "auto-best" 或手动锁定的节点 tag）
  final String selectedInProxyGroup;

  /// auto-best 当前自动测速命中的实际节点 tag
  final String? activeAutoBestTag;

  /// 各节点 tag 对应的最新延迟（毫秒），超时或未测速时不在 map 中或 <= 0
  final Map<String, int> delaysMs;

  /// 当前实际生效的节点 tag
  String? get effectiveNodeTag {
    if (selectedInProxyGroup == 'auto-best') {
      return activeAutoBestTag;
    }
    return selectedInProxyGroup.isEmpty ? activeAutoBestTag : selectedInProxyGroup;
  }
}

/// 本地 sing-box Clash REST API (`127.0.0.1:19090`) 通信客户端
class ClashApiClient {
  ClashApiClient({
    required this.port,
    required this.secret,
    http.Client? httpClient,
  }) : _http = httpClient ?? http.Client();

  static const Duration _timeout = Duration(seconds: 10);
  static const String _delayTestUrl = 'https://www.gstatic.com/generate_204';

  final int port;
  final String secret;
  final http.Client _http;

  WebSocketChannel? _trafficChannel;
  StreamSubscription<dynamic>? _trafficSub;

  Uri _buildUri(String path, [Map<String, String>? queryParameters]) {
    return Uri(
      scheme: 'http',
      host: '127.0.0.1',
      port: port,
      path: path,
      queryParameters: queryParameters,
    );
  }

  Map<String, String> get _headers => <String, String>{
        'Authorization': 'Bearer $secret',
        'Content-Type': 'application/json',
      };

  /// 检查本地 Clash API 是否已就绪
  Future<bool> isHealthy() async {
    try {
      final response = await _http
          .get(_buildUri('/version'), headers: _headers)
          .timeout(const Duration(seconds: 3));
      return response.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  /// 查询当前节点路由状态与延迟历史
  Future<ProxyStatusSnapshot?> fetchProxySnapshot() async {
    try {
      final response = await _http
          .get(_buildUri('/proxies'), headers: _headers)
          .timeout(_timeout);
      if (response.statusCode != 200) {
        return null;
      }

      final root = jsonDecode(response.body);
      if (root is! Map<String, dynamic>) return null;
      final proxies = root['proxies'];
      if (proxies is! Map<String, dynamic>) return null;

      final proxySelect = proxies['proxy-select'] as Map<String, dynamic>?;
      final autoBest = proxies['auto-best'] as Map<String, dynamic>?;

      final selectedInGroup = (proxySelect?['now'] as String?) ?? 'auto-best';
      final autoBestNow = autoBest?['now'] as String?;

      final delays = <String, int>{};
      proxies.forEach((tag, value) {
        if (value is! Map<String, dynamic>) return;
        final history = value['history'];
        if (history is List && history.isNotEmpty) {
          final latest = history.last;
          if (latest is Map<String, dynamic>) {
            final delay = (latest['delay'] as num?)?.toInt() ?? 0;
            if (delay > 0) {
              delays[tag] = delay;
            }
          }
        }
      });

      return ProxyStatusSnapshot(
        selectedInProxyGroup: selectedInGroup,
        activeAutoBestTag: autoBestNow,
        delaysMs: delays,
      );
    } catch (_) {
      return null;
    }
  }

  /// 热切换 `proxy-select` 出站目标（"auto-best" 或指定节点 tag）
  Future<bool> selectOutbound(String targetTag) async {
    try {
      final response = await _http
          .put(
            _buildUri('/proxies/proxy-select'),
            headers: _headers,
            body: jsonEncode(<String, String>{'name': targetTag}),
          )
          .timeout(_timeout);
      return response.statusCode >= 200 && response.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

  /// 触发 `auto-best` 全组 URLTest 测速并返回各节点延迟映射
  Future<Map<String, int>> retestAutoBest({
    required List<String> fallbackNodeTags,
    int timeoutMs = 5000,
  }) async {
    final result = <String, int>{};
    try {
      final response = await _http
          .get(
            _buildUri(
              '/group/auto-best/delay',
              <String, String>{
                'url': _delayTestUrl,
                'timeout': '$timeoutMs',
              },
            ),
            headers: _headers,
          )
          .timeout(_timeout);

      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) {
          decoded.forEach((key, value) {
            final ms = (value as num?)?.toInt() ?? 0;
            if (ms > 0) {
              result[key] = ms;
            }
          });
          if (result.isNotEmpty) {
            return result;
          }
        }
      }
    } catch (_) {
      // 降级为逐节点并发测速
    }

    final futures = fallbackNodeTags.map((tag) async {
      final ms = await testSingleNodeDelay(tag, timeoutMs: timeoutMs);
      if (ms != null && ms > 0) {
        result[tag] = ms;
      }
    });
    await Future.wait(futures);
    return result;
  }

  /// 单独测试指定节点延迟（毫秒），超时或失败返回 null
  Future<int?> testSingleNodeDelay(String tag, {int timeoutMs = 5000}) async {
    try {
      final encodedTag = Uri.encodeComponent(tag);
      final response = await _http
          .get(
            _buildUri(
              '/proxies/$encodedTag/delay',
              <String, String>{
                'url': _delayTestUrl,
                'timeout': '$timeoutMs',
              },
            ),
            headers: _headers,
          )
          .timeout(_timeout);
      if (response.statusCode != 200) return null;
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) {
        final delay = (decoded['delay'] as num?)?.toInt() ?? 0;
        return delay > 0 ? delay : null;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  /// 订阅实时上下行速率 WebSocket 流
  void startTrafficStream({
    required void Function(TrafficStats stats) onStats,
    void Function()? onDisconnected,
  }) {
    stopTrafficStream();
    final wsUri = Uri(
      scheme: 'ws',
      host: '127.0.0.1',
      port: port,
      path: '/traffic',
      queryParameters: <String, String>{'token': secret},
    );
    try {
      _trafficChannel = WebSocketChannel.connect(wsUri);
      _trafficSub = _trafficChannel!.stream.listen(
        (dynamic event) {
          try {
            final decoded = jsonDecode(event.toString());
            if (decoded is Map<String, dynamic>) {
              final up = (decoded['up'] as num?)?.toInt() ?? 0;
              final down = (decoded['down'] as num?)?.toInt() ?? 0;
              onStats(TrafficStats(upBytesPerSec: up, downBytesPerSec: down));
            }
          } catch (_) {
            // 忽略单帧解析异常
          }
        },
        onError: (_) => onDisconnected?.call(),
        onDone: () => onDisconnected?.call(),
        cancelOnError: true,
      );
    } catch (_) {
      onDisconnected?.call();
    }
  }

  void stopTrafficStream() {
    _trafficSub?.cancel();
    _trafficSub = null;
    try {
      _trafficChannel?.sink.close();
    } catch (_) {}
    _trafficChannel = null;
  }

  void dispose() {
    stopTrafficStream();
    _http.close();
  }
}
