import 'dart:async';

import 'package:flutter/services.dart';

import '../models/app_settings.dart';
import 'config_generator.dart';
import 'vpn_engine.dart';

/// Android 原生 VpnService (`libbox.aar`) 桥接引擎
///
/// 通过 `MethodChannel` 与 `EventChannel` 与 Kotlin 侧 `MainActivity` 及
/// `TianQuanVpnService` 通信，实现 VPN 权限申请、隧道启停、实时日志同步
/// 与已安装应用查询（分应用绕过）。
class VpnEngineAndroid extends VpnEngine {
  VpnEngineAndroid() {
    _subscribeNativeEvents();
  }

  static const MethodChannel _methodChannel =
      MethodChannel('com.tianquan.connect/vpn');
  static const EventChannel _eventChannel =
      EventChannel('com.tianquan.connect/vpn_events');

  final _statusController = StreamController<VpnEngineStatusEvent>.broadcast();
  final _logController = StreamController<String>.broadcast();
  StreamSubscription<dynamic>? _nativeEventSub;

  @override
  Stream<VpnEngineStatusEvent> get statusStream => _statusController.stream;

  @override
  Stream<String> get logStream => _logController.stream;

  @override
  TargetPlatformMode resolvePlatformMode(AppSettings settings) =>
      TargetPlatformMode.androidTun;

  void _subscribeNativeEvents() {
    _nativeEventSub = _eventChannel.receiveBroadcastStream().listen(
      (dynamic event) {
        if (event is! Map) return;
        final type = event['type'] as String?;
        if (type == 'log') {
          final message = (event['message'] as String?)?.trim() ?? '';
          if (message.isNotEmpty && !_logController.isClosed) {
            _logController.add(message);
          }
          return;
        }
        if (type == 'status') {
          final rawState = (event['state'] as String?) ?? 'disconnected';
          final error = event['error'] as String?;
          _statusController.add(
            VpnEngineStatusEvent(
              state: _parseState(rawState),
              errorMessage: error,
            ),
          );
        }
      },
      onError: (Object err) {
        if (!_logController.isClosed) {
          _logController.add('Android 原生事件流异常：$err');
        }
      },
    );
  }

  @override
  Future<void> start(VpnStartRequest request) async {
    try {
      final result = await _methodChannel.invokeMethod<bool>(
        'startVpn',
        <String, dynamic>{
          'configJson': request.generatedConfig.jsonString,
          'workingDir': request.workingDir,
          'mtu': request.settings.mtu,
          'excludedPackages': request.settings.excludedPackages,
        },
      );
      if (result != true) {
        throw StateError('未获得系统 VPN 授权或启动被取消');
      }
    } on PlatformException catch (e) {
      throw StateError(e.message ?? '启动 Android VPN 服务失败（${e.code}）');
    }
  }

  @override
  Future<void> stop() async {
    try {
      await _methodChannel.invokeMethod<void>('stopVpn');
    } on PlatformException catch (e) {
      if (!_logController.isClosed) {
        _logController.add('停止 Android VPN 异常：${e.message}');
      }
    }
  }

  @override
  Future<bool> isRunning() async {
    try {
      final running = await _methodChannel.invokeMethod<bool>('isVpnRunning');
      return running == true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<List<InstalledAppInfo>> getInstalledApps() async {
    try {
      final rawList =
          await _methodChannel.invokeMethod<List<dynamic>>('getInstalledApps');
      if (rawList == null) return const <InstalledAppInfo>[];
      return rawList
          .whereType<Map<dynamic, dynamic>>()
          .map(InstalledAppInfo.fromMap)
          .where((item) => item.packageName.isNotEmpty)
          .toList();
    } catch (_) {
      return const <InstalledAppInfo>[];
    }
  }

  @override
  Future<void> dispose() async {
    await _nativeEventSub?.cancel();
    await _statusController.close();
    await _logController.close();
  }

  VpnConnectionState _parseState(String raw) {
    switch (raw) {
      case 'connecting':
        return VpnConnectionState.connecting;
      case 'connected':
        return VpnConnectionState.connected;
      case 'disconnecting':
        return VpnConnectionState.disconnecting;
      case 'error':
        return VpnConnectionState.error;
      default:
        return VpnConnectionState.disconnected;
    }
  }
}
