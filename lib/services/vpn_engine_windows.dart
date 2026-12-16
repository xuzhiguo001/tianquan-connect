import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:tray_manager/tray_manager.dart';

import '../models/app_settings.dart';
import 'config_generator.dart';
import 'vpn_engine.dart';

typedef _InternetSetOptionNative = Int32 Function(
  Pointer<Void> hInternet,
  Uint32 dwOption,
  Pointer<Void> lpBuffer,
  Uint32 dwBufferLength,
);
typedef _InternetSetOptionDart = int Function(
  Pointer<Void> hInternet,
  int dwOption,
  Pointer<Void> lpBuffer,
  int dwBufferLength,
);

/// 原始系统代理快照，断开或退出时精准恢复用户原有设置
class _SystemProxyBackup {
  const _SystemProxyBackup({
    required this.proxyEnable,
    required this.proxyServer,
    required this.proxyOverride,
  });

  final int proxyEnable;
  final String? proxyServer;
  final String? proxyOverride;
}

/// Windows 桌面端 VPN 运行时引擎
///
/// 负责：
/// 1. 托管并守护同目录附带的官方 `sing-box.exe` 子进程；
/// 2. 系统代理模式：自动配置 WinINet 注册表并即时触发 `InternetSetOptionW` 刷新，
///    断开与退出时可靠还原系统原有代理；
/// 3. TUN 模式：检测管理员权限，未提权时引导用户按需发起 UAC 提权重启；
/// 4. 系统托盘状态同步与开机自启注册表管理。
class VpnEngineWindows extends VpnEngine {
  static const String _internetSettingsKey =
      r'HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings';
  static const String _runRegistryKey =
      r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run';
  static const String _runValueName = 'TianQuanConnect';

  static const String _systemProxyBypass =
      'localhost;127.*;10.*;172.16.*;172.17.*;172.18.*;172.19.*;172.20.*;'
      '172.21.*;172.22.*;172.23.*;172.24.*;172.25.*;172.26.*;172.27.*;'
      '172.28.*;172.29.*;172.30.*;172.31.*;192.168.*;<local>';

  final _statusController = StreamController<VpnEngineStatusEvent>.broadcast();
  final _logController = StreamController<String>.broadcast();

  Process? _singBoxProcess;
  bool _intentionalStop = false;
  bool _systemProxyApplied = false;
  _SystemProxyBackup? _proxyBackup;

  @override
  Stream<VpnEngineStatusEvent> get statusStream => _statusController.stream;

  @override
  Stream<String> get logStream => _logController.stream;

  @override
  TargetPlatformMode resolvePlatformMode(AppSettings settings) {
    return settings.windowsProxyMode == WindowsProxyMode.tun
        ? TargetPlatformMode.windowsTun
        : TargetPlatformMode.windowsSystemProxy;
  }

  @override
  Future<bool> isRunning() async => _singBoxProcess != null;

  @override
  Future<void> start(VpnStartRequest request) async {
    await stop();

    final useTun = request.settings.windowsProxyMode == WindowsProxyMode.tun;
    if (useTun) {
      final elevated = await isElevated();
      if (!elevated) {
        throw StateError('TUN 全局虚拟网卡模式需要管理员权限，请点击「以管理员身份重启」后再连接');
      }
    }

    final binaryPath = _resolveSingBoxBinary();
    if (binaryPath == null) {
      throw StateError(
        '未在程序目录找到 sing-box.exe 核心文件，请确认已完整解压天泉连接安装包',
      );
    }

    final workDir = Directory(request.workingDir);
    if (!await workDir.exists()) {
      await workDir.create(recursive: true);
    }

    final configFile = File(p.join(request.workingDir, 'config.json'));
    await configFile.writeAsString(
      request.generatedConfig.jsonString,
      flush: true,
    );

    _emitLog('正在校验 sing-box v1.14+ 运行配置...');
    final checkResult = await Process.run(
      binaryPath,
      <String>['check', '-c', configFile.path],
      workingDirectory: request.workingDir,
    ).timeout(const Duration(seconds: 10));

    if (checkResult.exitCode != 0) {
      final detail =
          '${checkResult.stderr}\n${checkResult.stdout}'.trim();
      _emitLog('配置校验失败：$detail');
      throw StateError('核心配置校验未通过：$detail');
    }

    _intentionalStop = false;
    _emitLog(
      useTun
          ? '正在启动 sing-box（TUN 虚拟网卡：TianQuan-TUN，MTU ${request.settings.mtu}）...'
          : '正在启动 sing-box（系统代理端口：127.0.0.1:${request.generatedConfig.mixedInboundPort}）...',
    );

    final process = await Process.start(
      binaryPath,
      <String>['run', '-c', configFile.path],
      workingDirectory: request.workingDir,
      runInShell: false,
    );
    _singBoxProcess = process;

    process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(_emitLog);

    process.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(_emitLog);

    unawaited(
      process.exitCode.then((code) async {
        final wasIntentional = _intentionalStop;
        if (identical(_singBoxProcess, process)) {
          _singBoxProcess = null;
        }
        await _restoreSystemProxyIfNeeded();
        await updateTrayState(connected: false);
        if (!wasIntentional) {
          _emitLog('sing-box 核心异常退出（退出码：$code），已自动恢复系统代理');
          _statusController.add(
            VpnEngineStatusEvent(
              state: VpnConnectionState.error,
              errorMessage: '核心进程意外退出（退出码 $code），请查看日志诊断',
            ),
          );
        }
      }),
    );

    // 稍作等待确认进程稳定存活
    await Future<void>.delayed(const Duration(milliseconds: 500));
    if (_singBoxProcess == null) {
      throw StateError('sing-box 启动后立即退出，请检查节点参数或查看排障日志');
    }

    if (!useTun) {
      await _applySystemProxy(
        '127.0.0.1:${request.generatedConfig.mixedInboundPort}',
      );
      _emitLog(
        '已启用 Windows 系统代理：127.0.0.1:${request.generatedConfig.mixedInboundPort}',
      );
    }

    await updateTrayState(connected: true);
    _statusController.add(
      const VpnEngineStatusEvent(state: VpnConnectionState.connected),
    );
  }

  @override
  Future<void> stop() async {
    _intentionalStop = true;
    final proc = _singBoxProcess;
    _singBoxProcess = null;

    if (proc != null) {
      _emitLog('正在停止 sing-box 核心进程...');
      try {
        proc.kill(ProcessSignal.sigterm);
        await proc.exitCode.timeout(
          const Duration(seconds: 3),
          onTimeout: () async {
            await Process.run(
              'taskkill',
              <String>['/PID', '${proc.pid}', '/T', '/F'],
            ).timeout(const Duration(seconds: 5));
            return -1;
          },
        );
      } catch (_) {
        try {
          await Process.run(
            'taskkill',
            <String>['/PID', '${proc.pid}', '/T', '/F'],
          ).timeout(const Duration(seconds: 5));
        } catch (_) {}
      }
    }

    await _restoreSystemProxyIfNeeded();
    await updateTrayState(connected: false);
    _statusController.add(
      const VpnEngineStatusEvent(state: VpnConnectionState.disconnected),
    );
  }

  @override
  Future<bool> isElevated() async {
    try {
      final result = await Process.run(
        'net',
        <String>['session'],
        runInShell: false,
      ).timeout(const Duration(seconds: 5));
      return result.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> requestElevationAndRelaunch() async {
    try {
      final exePath = Platform.resolvedExecutable;
      final escaped = exePath.replaceAll("'", "''");
      final result = await Process.run(
        'powershell.exe',
        <String>[
          '-NoProfile',
          '-NonInteractive',
          '-WindowStyle',
          'Hidden',
          '-Command',
          "Start-Process -FilePath '$escaped' -Verb RunAs",
        ],
        runInShell: false,
      ).timeout(const Duration(seconds: 10));
      return result.exitCode == 0;
    } catch (e) {
      _emitLog('请求管理员提权失败：$e');
      return false;
    }
  }

  @override
  Future<void> setLaunchAtStartup(bool enabled) async {
    try {
      if (enabled) {
        final exePath = Platform.resolvedExecutable;
        await Process.run(
          'reg',
          <String>[
            'add',
            _runRegistryKey,
            '/v',
            _runValueName,
            '/t',
            'REG_SZ',
            '/d',
            '"$exePath" --minimized',
            '/f',
          ],
        ).timeout(const Duration(seconds: 5));
        _emitLog('已开启 Windows 开机自启');
      } else {
        await Process.run(
          'reg',
          <String>[
            'delete',
            _runRegistryKey,
            '/v',
            _runValueName,
            '/f',
          ],
        ).timeout(const Duration(seconds: 5));
        _emitLog('已关闭 Windows 开机自启');
      }
    } catch (e) {
      _emitLog('更新开机自启设置失败：$e');
    }
  }

  @override
  Future<void> updateTrayState({required bool connected}) async {
    if (!Platform.isWindows) return;
    try {
      await trayManager.setIcon(
        connected
            ? 'assets/icon/tray_connected.ico'
            : 'assets/icon/tray_disconnected.ico',
      );
      await trayManager.setToolTip(
        connected ? '天泉连接 - 已连接' : '天泉连接 - 未连接',
      );
    } catch (_) {
      // 托盘尚未初始化或不支持时静默忽略
    }
  }

  @override
  Future<void> dispose() async {
    await stop();
    await _statusController.close();
    await _logController.close();
  }

  String? _resolveSingBoxBinary() {
    final exeDir = p.dirname(Platform.resolvedExecutable);
    final candidates = <String>[
      p.join(exeDir, 'sing-box.exe'),
      p.join(exeDir, 'core', 'sing-box.exe'),
      p.join(Directory.current.path, 'sing-box.exe'),
    ];
    for (final candidate in candidates) {
      if (File(candidate).existsSync()) {
        return candidate;
      }
    }
    return null;
  }

  Future<void> _applySystemProxy(String proxyServer) async {
    if (!_systemProxyApplied) {
      _proxyBackup = await _readCurrentSystemProxy();
    }

    await _regAdd(_internetSettingsKey, 'ProxyEnable', 'REG_DWORD', '1');
    await _regAdd(_internetSettingsKey, 'ProxyServer', 'REG_SZ', proxyServer);
    await _regAdd(
      _internetSettingsKey,
      'ProxyOverride',
      'REG_SZ',
      _systemProxyBypass,
    );
    _systemProxyApplied = true;
    _notifyWinInetProxyChanged();
  }

  Future<void> _restoreSystemProxyIfNeeded() async {
    if (!_systemProxyApplied) return;
    _systemProxyApplied = false;

    final backup = _proxyBackup;
    _proxyBackup = null;

    try {
      await _regAdd(
        _internetSettingsKey,
        'ProxyEnable',
        'REG_DWORD',
        '${backup?.proxyEnable ?? 0}',
      );
      if (backup?.proxyServer != null && backup!.proxyServer!.isNotEmpty) {
        await _regAdd(
          _internetSettingsKey,
          'ProxyServer',
          'REG_SZ',
          backup.proxyServer!,
        );
      } else {
        await _regDelete(_internetSettingsKey, 'ProxyServer');
      }
      if (backup?.proxyOverride != null && backup!.proxyOverride!.isNotEmpty) {
        await _regAdd(
          _internetSettingsKey,
          'ProxyOverride',
          'REG_SZ',
          backup.proxyOverride!,
        );
      }
      _notifyWinInetProxyChanged();
      _emitLog('已恢复 Windows 系统原有代理配置');
    } catch (e) {
      _emitLog('恢复 Windows 系统代理失败：$e');
    }
  }

  Future<_SystemProxyBackup> _readCurrentSystemProxy() async {
    final enableStr = await _regQueryValue(_internetSettingsKey, 'ProxyEnable');
    var enableInt = 0;
    if (enableStr != null) {
      if (enableStr.toLowerCase().startsWith('0x')) {
        enableInt = int.tryParse(enableStr.substring(2), radix: 16) ?? 0;
      } else {
        enableInt = int.tryParse(enableStr) ?? 0;
      }
    }
    final server = await _regQueryValue(_internetSettingsKey, 'ProxyServer');
    final override = await _regQueryValue(_internetSettingsKey, 'ProxyOverride');
    return _SystemProxyBackup(
      proxyEnable: enableInt,
      proxyServer: server,
      proxyOverride: override,
    );
  }

  Future<String?> _regQueryValue(String key, String valueName) async {
    try {
      final result = await Process.run(
        'reg',
        <String>['query', key, '/v', valueName],
      ).timeout(const Duration(seconds: 5));
      if (result.exitCode != 0) return null;
      final lines = result.stdout.toString().split(RegExp(r'[\r\n]+'));
      for (final line in lines) {
        final trimmed = line.trim();
        if (trimmed.startsWith(valueName)) {
          final match = RegExp(r'^\S+\s+REG_\S+\s*(.*)$').firstMatch(trimmed);
          if (match != null) {
            return match.group(1)?.trim();
          }
        }
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _regAdd(
    String key,
    String valueName,
    String type,
    String data,
  ) async {
    await Process.run(
      'reg',
      <String>['add', key, '/v', valueName, '/t', type, '/d', data, '/f'],
    ).timeout(const Duration(seconds: 5));
  }

  Future<void> _regDelete(String key, String valueName) async {
    await Process.run(
      'reg',
      <String>['delete', key, '/v', valueName, '/f'],
    ).timeout(const Duration(seconds: 5));
  }

  /// 通过 WinINet 通知所有浏览器与应用立即感知代理变更
  void _notifyWinInetProxyChanged() {
    try {
      final wininet = DynamicLibrary.open('wininet.dll');
      final internetSetOption = wininet.lookupFunction<_InternetSetOptionNative,
          _InternetSetOptionDart>('InternetSetOptionW');
      const internetOptionSettingsChanged = 39;
      const internetOptionRefresh = 37;
      internetSetOption(nullptr, internetOptionSettingsChanged, nullptr, 0);
      internetSetOption(nullptr, internetOptionRefresh, nullptr, 0);
    } catch (_) {
      // 忽略个别精简系统缺少 wininet.dll 的情况
    }
  }

  void _emitLog(String message) {
    final trimmed = message.trim();
    if (trimmed.isEmpty || _logController.isClosed) return;
    _logController.add(trimmed);
  }
}
