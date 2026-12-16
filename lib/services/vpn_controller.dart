import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../models/app_settings.dart';
import '../models/node_config.dart';
import 'clash_api_client.dart';
import 'config_generator.dart';
import 'storage_service.dart';
import 'vpn_engine.dart';

/// 应用版本常量
class AppMetadata {
  static const String appName = '天泉连接';
  static const String version = 'v1.0.0';
  static const String coreVersion = 'sing-box 1.14.9';
}

/// 节点导入操作反馈
class NodeImportFeedback {
  const NodeImportFeedback({
    required this.addedCount,
    required this.updatedCount,
    required this.errors,
  });

  final int addedCount;
  final int updatedCount;
  final List<String> errors;

  bool get hasSuccess => addedCount > 0 || updatedCount > 0;

  String toChineseSummary() {
    if (!hasSuccess) {
      return errors.isNotEmpty ? errors.first : '未识别到有效的 VLESS-Reality 节点链接';
    }
    final parts = <String>[];
    if (addedCount > 0) parts.add('新增 $addedCount 个节点');
    if (updatedCount > 0) parts.add('更新 $updatedCount 个节点');
    if (errors.isNotEmpty) parts.add('跳过 ${errors.length} 条无效行');
    return parts.join('，');
  }
}

/// 「天泉连接」主状态控制器（MVVM ViewModel 层）
class VpnController extends ChangeNotifier {
  VpnController({
    StorageService? storage,
    VpnEngine? engine,
  })  : _storage = storage ?? StorageService(),
        _engine = engine ?? createPlatformVpnEngine();

  static const int _maxLogLines = 400;

  final StorageService _storage;
  final VpnEngine _engine;

  final ListQueue<String> _logBuffer = ListQueue<String>();
  StreamSubscription<VpnEngineStatusEvent>? _statusSub;
  StreamSubscription<String>? _logSub;

  ClashApiClient? _clashApi;
  RuleSetPaths? _ruleSetPaths;
  Timer? _durationTimer;
  Timer? _snapshotTimer;

  bool _initialized = false;
  List<NodeConfig> _nodes = <NodeConfig>[];
  AppSettings _settings = const AppSettings();
  VpnConnectionState _connectionState = VpnConnectionState.disconnected;
  DateTime? _connectedAt;
  Duration _connectedDuration = Duration.zero;
  String? _activeNodeTag;
  Map<String, int> _nodeDelays = <String, int>{};
  TrafficStats _trafficStats = const TrafficStats();
  String? _lastError;
  bool _isTestingDelay = false;
  bool _windowsElevated = false;

  bool get isInitialized => _initialized;
  List<NodeConfig> get nodes => List<NodeConfig>.unmodifiable(_nodes);
  AppSettings get settings => _settings;
  VpnConnectionState get connectionState => _connectionState;
  Duration get connectedDuration => _connectedDuration;
  String? get activeNodeTag => _activeNodeTag;
  Map<String, int> get nodeDelays => Map<String, int>.unmodifiable(_nodeDelays);
  TrafficStats get trafficStats => _trafficStats;
  String? get lastError => _lastError;
  bool get isTestingDelay => _isTestingDelay;
  bool get isWindowsElevated => _windowsElevated;
  List<String> get logs => _logBuffer.toList(growable: false);

  bool get isConnected => _connectionState == VpnConnectionState.connected;
  bool get isBusy =>
      _connectionState == VpnConnectionState.connecting ||
      _connectionState == VpnConnectionState.disconnecting;

  /// 解析当前实际命中的节点对象
  NodeConfig? get activeNode {
    if (_nodes.isEmpty) return null;
    if (_activeNodeTag != null) {
      for (final node in _nodes) {
        if (node.outboundTag == _activeNodeTag) {
          return node;
        }
      }
    }
    if (!_settings.isAutoSelect) {
      for (final node in _nodes) {
        if (node.outboundTag == _settings.selectedOutboundTag) {
          return node;
        }
      }
    }
    return _nodes.first;
  }

  /// 当前命中节点的最新延迟（毫秒）
  int? get activeNodeDelayMs {
    final node = activeNode;
    if (node == null) return null;
    return _nodeDelays[node.outboundTag];
  }

  /// 格式化连接时长 `HH:MM:SS`
  String get formattedDuration {
    final totalSeconds = _connectedDuration.inSeconds;
    final hours = (totalSeconds ~/ 3600).toString().padLeft(2, '0');
    final minutes = ((totalSeconds % 3600) ~/ 60).toString().padLeft(2, '0');
    final seconds = (totalSeconds % 60).toString().padLeft(2, '0');
    return '$hours:$minutes:$seconds';
  }

  /// 初始化本地存储、离线规则集与引擎事件监听
  Future<void> initialize() async {
    if (_initialized) return;

    _statusSub = _engine.statusStream.listen(_handleEngineStatus);
    _logSub = _engine.logStream.listen(_appendLog);

    _nodes = await _storage.loadNodes();
    _settings = await _storage.loadSettings();

    try {
      _ruleSetPaths = await _storage.ensureOfflineRuleSets();
      _appendLog('离线分流规则集已就绪（geosite-cn.srs / geoip-cn.srs）');
    } catch (e) {
      _appendLog('释放离线规则集异常：$e');
    }

    if (Platform.isWindows) {
      _windowsElevated = await _engine.isElevated();
      await _engine.updateTrayState(connected: false);
    } else if (Platform.isAndroid) {
      final running = await _engine.isRunning();
      if (running) {
        _connectionState = VpnConnectionState.connected;
        _connectedAt = DateTime.now();
        _startDurationTicker();
      }
    }

    _initialized = true;
    notifyListeners();
  }

  /// 一键连接 / 断开切换
  Future<void> toggleConnection() async {
    if (isBusy) return;
    if (isConnected) {
      await disconnect();
    } else {
      await connect();
    }
  }

  /// 建立天泉加密隧道连接
  Future<void> connect() async {
    if (isBusy) return;
    _lastError = null;

    if (_nodes.isEmpty) {
      _lastError = '请先在「节点」页粘贴或扫码导入至少一个 VLESS-Reality 节点';
      notifyListeners();
      return;
    }

    _connectionState = VpnConnectionState.connecting;
    notifyListeners();

    try {
      _ruleSetPaths ??= await _storage.ensureOfflineRuleSets();
      final paths = _ruleSetPaths!;
      final platformMode = _engine.resolvePlatformMode(_settings);

      final generated = ConfigGenerator.generate(
        nodes: _nodes,
        settings: _settings,
        platformMode: platformMode,
        geositeCnPath: paths.geositeCnPath,
        geoipCnPath: paths.geoipCnPath,
        cacheFilePath: paths.cacheFilePath,
      );

      _teardownClashApi();
      _clashApi = ClashApiClient(
        port: generated.clashApiPort,
        secret: generated.clashApiSecret,
      );

      await _engine.start(
        VpnStartRequest(
          generatedConfig: generated,
          workingDir: paths.workingDir,
          settings: _settings,
        ),
      );

      _onConnectedEstablished();
    } catch (e) {
      final message = e.toString().replaceFirst(RegExp(r'^[A-Za-z ]+Error:\s*'), '');
      _lastError = message;
      _connectionState = VpnConnectionState.error;
      _appendLog('连接失败：$message');
      _teardownClashApi();
      _stopTimers();
      notifyListeners();
    }
  }

  /// 断开连接并恢复网络状态
  Future<void> disconnect() async {
    if (_connectionState == VpnConnectionState.disconnected) return;
    _connectionState = VpnConnectionState.disconnecting;
    _lastError = null;
    notifyListeners();

    _teardownClashApi();
    _stopTimers();

    try {
      await _engine.stop();
    } catch (e) {
      _appendLog('断开过程发生异常：$e');
    }

    _connectionState = VpnConnectionState.disconnected;
    _connectedAt = null;
    _connectedDuration = Duration.zero;
    _trafficStats = const TrafficStats();
    notifyListeners();
  }

  /// 从剪贴板或手动输入文本导入单条/多条 vless:// 链接
  Future<NodeImportFeedback> importFromText(String rawText) async {
    final parsed = NodeConfig.parseBatch(rawText);
    var added = 0;
    var updated = 0;

    final nextNodes = List<NodeConfig>.from(_nodes);
    for (final incoming in parsed.nodes) {
      final existingIdx = nextNodes.indexWhere((n) => n.isSameEndpoint(incoming));
      if (existingIdx >= 0) {
        final existing = nextNodes[existingIdx];
        nextNodes[existingIdx] = incoming.copyWith(id: existing.id);
        updated++;
      } else {
        nextNodes.add(incoming);
        added++;
      }
    }

    if (added > 0 || updated > 0) {
      _nodes = nextNodes;
      await _storage.saveNodes(_nodes);
      _appendLog('节点导入完成：新增 $added 个，更新 $updated 个');
      notifyListeners();

      // 若当前已连接，平滑重建核心使新节点立即加入自动择优池
      if (isConnected) {
        await _restartIfConnected('节点列表已变更，正在应用新节点...');
      }
    }

    return NodeImportFeedback(
      addedCount: added,
      updatedCount: updated,
      errors: parsed.errors,
    );
  }

  /// 删除指定节点
  Future<void> deleteNode(String nodeId) async {
    final targetIndex = _nodes.indexWhere((n) => n.id == nodeId);
    if (targetIndex < 0) return;

    final removed = _nodes[targetIndex];
    _nodes = List<NodeConfig>.from(_nodes)..removeAt(targetIndex);
    _nodeDelays.remove(removed.outboundTag);
    await _storage.saveNodes(_nodes);

    if (_settings.selectedOutboundTag == removed.outboundTag) {
      _settings = _settings.copyWith(clearSelectedOutboundTag: true);
      await _storage.saveSettings(_settings);
    }

    _appendLog('已删除节点：${removed.name}');
    notifyListeners();

    if (isConnected) {
      if (_nodes.isEmpty) {
        await disconnect();
      } else {
        await _restartIfConnected('节点已移除，正在刷新路由策略...');
      }
    }
  }

  /// 切换「双节点自动测速择优」(null) 或手动锁定单节点 (node.outboundTag)
  Future<void> selectOutbound(String? outboundTag) async {
    final nextSettings = outboundTag == null
        ? _settings.copyWith(clearSelectedOutboundTag: true)
        : _settings.copyWith(selectedOutboundTag: outboundTag);

    _settings = nextSettings;
    await _storage.saveSettings(_settings);

    if (isConnected && _clashApi != null) {
      final target = outboundTag ?? 'auto-best';
      final ok = await _clashApi!.selectOutbound(target);
      if (ok) {
        _appendLog(
          outboundTag == null
              ? '已切换为双节点自动测速择优'
              : '已手动锁定节点：${_findNodeName(outboundTag)}',
        );
        await refreshProxySnapshot();
      } else {
        await _restartIfConnected('正在应用新的节点选择...');
      }
    }
    notifyListeners();
  }

  /// 切换分流模式（智能分流绕过大陆 / 全局代理）
  Future<void> setRoutingMode(RoutingMode mode) async {
    if (_settings.routingMode == mode) return;
    _settings = _settings.copyWith(routingMode: mode);
    await _storage.saveSettings(_settings);
    _appendLog(
      mode == RoutingMode.smart ? '分流模式已切换：智能分流（绕过大陆）' : '分流模式已切换：全局代理',
    );
    notifyListeners();

    if (isConnected) {
      await _restartIfConnected('正在切换分流规则并无缝重载核心...');
    }
  }

  /// 调整 TUN 接口 MTU（1280 ~ 1500，默认 1360）
  Future<void> setMtu(int mtu) async {
    final safeMtu = mtu.clamp(AppSettings.minMtu, AppSettings.maxMtu);
    if (_settings.mtu == safeMtu) return;
    _settings = _settings.copyWith(mtu: safeMtu);
    await _storage.saveSettings(_settings);
    _appendLog('TUN MTU 已更新为 $safeMtu');
    notifyListeners();

    if (isConnected &&
        (Platform.isAndroid ||
            _settings.windowsProxyMode == WindowsProxyMode.tun)) {
      await _restartIfConnected('MTU 参数变更，正在重建虚拟网卡...');
    }
  }

  /// Windows：切换系统代理 / TUN 虚拟网卡模式
  Future<void> setWindowsProxyMode(WindowsProxyMode mode) async {
    if (_settings.windowsProxyMode == mode) return;
    _settings = _settings.copyWith(windowsProxyMode: mode);
    await _storage.saveSettings(_settings);
    _appendLog(
      mode == WindowsProxyMode.tun
          ? 'Windows 代理模式已切换为 TUN 虚拟网卡'
          : 'Windows 代理模式已切换为系统代理',
    );
    notifyListeners();

    if (isConnected) {
      await _restartIfConnected('代理接入模式已变更，正在重新连接...');
    }
  }

  /// Windows：设置关闭主窗口时最小化到托盘
  Future<void> setMinimizeToTray(bool enabled) async {
    _settings = _settings.copyWith(minimizeToTray: enabled);
    await _storage.saveSettings(_settings);
    notifyListeners();
  }

  /// Windows：设置开机自动启动
  Future<void> setLaunchAtStartup(bool enabled) async {
    _settings = _settings.copyWith(launchAtStartup: enabled);
    await _storage.saveSettings(_settings);
    await _engine.setLaunchAtStartup(enabled);
    notifyListeners();
  }

  /// Windows：请求以管理员身份重启以支持 TUN 模式
  Future<bool> requestWindowsElevation() async {
    await disconnect();
    return _engine.requestElevationAndRelaunch();
  }

  /// Android：读取已安装应用列表（供分应用绕过选择）
  Future<List<InstalledAppInfo>> loadInstalledApps() =>
      _engine.getInstalledApps();

  /// Android：保存分应用绕过包名列表
  Future<void> setExcludedPackages(List<String> packages) async {
    final unique = packages.toSet().toList()..sort();
    _settings = _settings.copyWith(excludedPackages: unique);
    await _storage.saveSettings(_settings);
    _appendLog('已更新分应用绕过清单（共 ${unique.length} 个应用）');
    notifyListeners();

    if (isConnected && Platform.isAndroid) {
      await _restartIfConnected('分应用绕过清单已变更，正在应用规则...');
    }
  }

  /// 一键重测全部节点延迟并更新当前命中节点
  Future<void> retestDelays() async {
    if (!isConnected || _clashApi == null || _isTestingDelay) return;
    _isTestingDelay = true;
    notifyListeners();

    try {
      final tags = _nodes.map((n) => n.outboundTag).toList();
      final measured = await _clashApi!.retestAutoBest(fallbackNodeTags: tags);
      if (measured.isNotEmpty) {
        _nodeDelays = <String, int>{..._nodeDelays, ...measured};
      }
      await refreshProxySnapshot();
      _appendLog('已完成双节点延迟重测');
    } catch (e) {
      _appendLog('延迟测速失败：$e');
    } finally {
      _isTestingDelay = false;
      notifyListeners();
    }
  }

  /// 轮询 Clash API 同步当前命中节点与延迟
  Future<void> refreshProxySnapshot() async {
    final api = _clashApi;
    if (api == null || !isConnected) return;
    final snapshot = await api.fetchProxySnapshot();
    if (snapshot == null) return;

    _activeNodeTag = snapshot.effectiveNodeTag;
    if (snapshot.delaysMs.isNotEmpty) {
      _nodeDelays = <String, int>{..._nodeDelays, ...snapshot.delaysMs};
    }
    notifyListeners();
  }

  /// 导出完整排障日志（用于一键复制）
  String exportDiagnosticLogs() {
    final buffer = StringBuffer()
      ..writeln('=== ${AppMetadata.appName} 诊断报告 ===')
      ..writeln('版本: ${AppMetadata.version} (${AppMetadata.coreVersion})')
      ..writeln('系统: ${Platform.operatingSystem} ${Platform.operatingSystemVersion}')
      ..writeln('状态: ${_connectionState.name}')
      ..writeln('MTU: ${_settings.mtu}')
      ..writeln(
        '分流模式: ${_settings.routingMode == RoutingMode.smart ? "智能分流（绕过大陆）" : "全局代理"}',
      )
      ..writeln('节点数量: ${_nodes.length}')
      ..writeln('--- 运行日志 ---');
    for (final line in _logBuffer) {
      buffer.writeln(line);
    }
    return buffer.toString();
  }

  /// 清空日志视图
  void clearLogs() {
    _logBuffer.clear();
    notifyListeners();
  }

  Future<void> _restartIfConnected(String reason) async {
    _appendLog(reason);
    await disconnect();
    await connect();
  }

  void _onConnectedEstablished() {
    _connectionState = VpnConnectionState.connected;
    _connectedAt = DateTime.now();
    _connectedDuration = Duration.zero;
    _lastError = null;

    _startDurationTicker();
    _startClashApiMonitoring();
    notifyListeners();
  }

  void _startDurationTicker() {
    _durationTimer?.cancel();
    _durationTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_connectedAt != null && isConnected) {
        _connectedDuration = DateTime.now().difference(_connectedAt!);
        notifyListeners();
      }
    });
  }

  void _startClashApiMonitoring() {
    final api = _clashApi;
    if (api == null) return;

    // 启动实时流量 WebSocket 监听（略微延迟等待本地 19090 端口就绪）
    Future<void>.delayed(const Duration(milliseconds: 600), () async {
      if (!isConnected || !identical(_clashApi, api)) return;
      api.startTrafficStream(
        onStats: (stats) {
          _trafficStats = stats;
          notifyListeners();
        },
      );
      await refreshProxySnapshot();
      // 首次连接后自动触发一次测速以立即展示延迟毫秒数
      if (_nodeDelays.isEmpty) {
        unawaited(retestDelays());
      }
    });

    _snapshotTimer?.cancel();
    _snapshotTimer = Timer.periodic(const Duration(seconds: 6), (_) {
      unawaited(refreshProxySnapshot());
    });
  }

  void _handleEngineStatus(VpnEngineStatusEvent event) {
    if (event.state == VpnConnectionState.connected &&
        _connectionState == VpnConnectionState.connecting) {
      _onConnectedEstablished();
      return;
    }

    if (event.state == VpnConnectionState.disconnected &&
        _connectionState != VpnConnectionState.disconnected) {
      _teardownClashApi();
      _stopTimers();
      _connectionState = VpnConnectionState.disconnected;
      _connectedAt = null;
      _connectedDuration = Duration.zero;
      _trafficStats = const TrafficStats();
      notifyListeners();
      return;
    }

    if (event.state == VpnConnectionState.error) {
      _teardownClashApi();
      _stopTimers();
      _connectionState = VpnConnectionState.error;
      _lastError = event.errorMessage ?? '连接已中断，请查看运行日志';
      _trafficStats = const TrafficStats();
      notifyListeners();
    }
  }

  void _appendLog(String line) {
    final now = DateTime.now();
    final ts =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}';
    _logBuffer.add('[$ts] $line');
    while (_logBuffer.length > _maxLogLines) {
      _logBuffer.removeFirst();
    }
    notifyListeners();
  }

  String _findNodeName(String outboundTag) {
    for (final node in _nodes) {
      if (node.outboundTag == outboundTag) return node.name;
    }
    return outboundTag;
  }

  void _teardownClashApi() {
    _clashApi?.dispose();
    _clashApi = null;
  }

  void _stopTimers() {
    _durationTimer?.cancel();
    _durationTimer = null;
    _snapshotTimer?.cancel();
    _snapshotTimer = null;
  }

  /// 应用退出前确保安全清理内核与系统代理
  Future<void> shutdown() async {
    await disconnect();
    await _statusSub?.cancel();
    await _logSub?.cancel();
    await _engine.dispose();
  }

  @override
  void dispose() {
    _teardownClashApi();
    _stopTimers();
    _statusSub?.cancel();
    _logSub?.cancel();
    super.dispose();
  }
}
