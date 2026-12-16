import 'dart:async';
import 'dart:io';

import '../models/app_settings.dart';
import 'config_generator.dart';
import 'vpn_engine_android.dart';
import 'vpn_engine_windows.dart';

/// 启动内核引擎所需上下文参数
class VpnStartRequest {
  const VpnStartRequest({
    required this.generatedConfig,
    required this.workingDir,
    required this.settings,
  });

  final GeneratedSingBoxConfig generatedConfig;
  final String workingDir;
  final AppSettings settings;
}

/// 引擎对外上报的状态变更事件
class VpnEngineStatusEvent {
  const VpnEngineStatusEvent({
    required this.state,
    this.errorMessage,
  });

  final VpnConnectionState state;
  final String? errorMessage;
}

/// 跨平台 VPN 底层核心引擎抽象接口
abstract class VpnEngine {
  /// 底层状态变更流（用于同步外部断开、内核崩溃、通知栏断开等事件）
  Stream<VpnEngineStatusEvent> get statusStream;

  /// sing-box 运行日志流
  Stream<String> get logStream;

  /// 目标平台运行模式（决定 sing-box inbounds 配置）
  TargetPlatformMode resolvePlatformMode(AppSettings settings);

  /// 启动内核并接管流量
  Future<void> start(VpnStartRequest request);

  /// 停止内核并恢复网络/系统代理状态
  Future<void> stop();

  /// 查询当前是否处于运行状态
  Future<bool> isRunning();

  /// Windows：同步开机自启注册表状态；其他平台空实现
  Future<void> setLaunchAtStartup(bool enabled) async {}

  /// Windows：检查当前进程是否具备管理员权限（TUN 模式前置校验）
  Future<bool> isElevated() async => true;

  /// Windows：请求 UAC 管理员权限重启以启用 TUN 模式
  Future<bool> requestElevationAndRelaunch() async => false;

  /// Windows：更新系统托盘图标与连接提示
  Future<void> updateTrayState({required bool connected}) async {}

  /// Android：读取已安装应用列表用于分应用绕过；其他平台返回空列表
  Future<List<InstalledAppInfo>> getInstalledApps() async =>
      const <InstalledAppInfo>[];

  /// 释放底层资源
  Future<void> dispose();
}

/// 根据当前操作系统创建对应 VPN 引擎实现
VpnEngine createPlatformVpnEngine() {
  if (Platform.isWindows) {
    return VpnEngineWindows();
  }
  if (Platform.isAndroid) {
    return VpnEngineAndroid();
  }
  return _UnsupportedVpnEngine();
}

class _UnsupportedVpnEngine extends VpnEngine {
  final _statusController = StreamController<VpnEngineStatusEvent>.broadcast();
  final _logController = StreamController<String>.broadcast();

  @override
  Stream<VpnEngineStatusEvent> get statusStream => _statusController.stream;

  @override
  Stream<String> get logStream => _logController.stream;

  @override
  TargetPlatformMode resolvePlatformMode(AppSettings settings) =>
      TargetPlatformMode.windowsSystemProxy;

  @override
  Future<void> start(VpnStartRequest request) async {
    throw UnsupportedError('当前操作系统暂不支持启动天泉连接核心，请使用 Windows 或 Android 客户端');
  }

  @override
  Future<void> stop() async {}

  @override
  Future<bool> isRunning() async => false;

  @override
  Future<void> dispose() async {
    await _statusController.close();
    await _logController.close();
  }
}
