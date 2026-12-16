/// 路由分流模式
enum RoutingMode {
  /// 智能分流（绕过中国大陆与局域网）
  smart,

  /// 全局代理（仅绕过局域网）
  global,
}

/// Windows 桌面端代理接入模式
enum WindowsProxyMode {
  /// 系统代理模式（默认，无需 UAC 提权）
  systemProxy,

  /// TUN 虚拟网卡全局接管（按需请求管理员权限）
  tun,
}

/// VPN 运行状态枚举
enum VpnConnectionState {
  disconnected,
  connecting,
  connected,
  disconnecting,
  error,
}

/// 实时上下行网速快照（字节/秒）
class TrafficStats {
  const TrafficStats({
    this.upBytesPerSec = 0,
    this.downBytesPerSec = 0,
  });

  final int upBytesPerSec;
  final int downBytesPerSec;

  static String formatSpeed(int bytesPerSec) {
    if (bytesPerSec < 1024) {
      return '$bytesPerSec B/s';
    }
    if (bytesPerSec < 1024 * 1024) {
      return '${(bytesPerSec / 1024).toStringAsFixed(1)} KB/s';
    }
    return '${(bytesPerSec / (1024 * 1024)).toStringAsFixed(2)} MB/s';
  }
}

/// Android 已安装应用条目（用于分应用绕过列表）
class InstalledAppInfo {
  const InstalledAppInfo({
    required this.packageName,
    required this.appName,
    this.isSystemApp = false,
  });

  final String packageName;
  final String appName;
  final bool isSystemApp;

  factory InstalledAppInfo.fromMap(Map<dynamic, dynamic> map) {
    return InstalledAppInfo(
      packageName: (map['packageName'] as String?) ?? '',
      appName: (map['appName'] as String?) ?? '',
      isSystemApp: (map['isSystemApp'] as bool?) ?? false,
    );
  }
}

/// 「天泉连接」持久化应用配置
class AppSettings {
  const AppSettings({
    this.mtu = defaultMtu,
    this.routingMode = RoutingMode.smart,
    this.windowsProxyMode = WindowsProxyMode.systemProxy,
    this.minimizeToTray = true,
    this.launchAtStartup = false,
    this.selectedOutboundTag,
    this.excludedPackages = const <String>[],
  });

  /// 尼日利亚 4G/5G 移动弱网专项推荐默认 MTU
  static const int defaultMtu = 1360;
  static const int minMtu = 1280;
  static const int maxMtu = 1500;

  /// TUN 虚拟网卡 MTU（1280 ~ 1500，默认 1360）
  final int mtu;

  /// 分流模式（默认智能分流绕过大陆）
  final RoutingMode routingMode;

  /// Windows 接入模式（默认系统代理）
  final WindowsProxyMode windowsProxyMode;

  /// Windows 点击关闭按钮时最小化到系统托盘
  final bool minimizeToTray;

  /// Windows 开机自动启动
  final bool launchAtStartup;

  /// null 表示「自动测速择优 (auto-best)」，非空表示手动锁定的节点 outboundTag
  final String? selectedOutboundTag;

  /// Android 分应用绕过包名列表（排除国内办公/银行 App）
  final List<String> excludedPackages;

  bool get isAutoSelect =>
      selectedOutboundTag == null ||
      selectedOutboundTag!.isEmpty ||
      selectedOutboundTag == 'auto-best';

  AppSettings copyWith({
    int? mtu,
    RoutingMode? routingMode,
    WindowsProxyMode? windowsProxyMode,
    bool? minimizeToTray,
    bool? launchAtStartup,
    String? selectedOutboundTag,
    bool clearSelectedOutboundTag = false,
    List<String>? excludedPackages,
  }) {
    final safeMtu = (mtu ?? this.mtu).clamp(minMtu, maxMtu);
    return AppSettings(
      mtu: safeMtu,
      routingMode: routingMode ?? this.routingMode,
      windowsProxyMode: windowsProxyMode ?? this.windowsProxyMode,
      minimizeToTray: minimizeToTray ?? this.minimizeToTray,
      launchAtStartup: launchAtStartup ?? this.launchAtStartup,
      selectedOutboundTag: clearSelectedOutboundTag
          ? null
          : (selectedOutboundTag ?? this.selectedOutboundTag),
      excludedPackages: excludedPackages ?? this.excludedPackages,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'mtu': mtu,
      'routingMode': routingMode.name,
      'windowsProxyMode': windowsProxyMode.name,
      'minimizeToTray': minimizeToTray,
      'launchAtStartup': launchAtStartup,
      'selectedOutboundTag': selectedOutboundTag,
      'excludedPackages': excludedPackages,
    };
  }

  factory AppSettings.fromJson(Map<String, dynamic> json) {
    final rawMtu = (json['mtu'] as num?)?.toInt() ?? defaultMtu;
    final routingName = json['routingMode'] as String?;
    final winModeName = json['windowsProxyMode'] as String?;
    final rawPackages = json['excludedPackages'];
    final packages = rawPackages is List
        ? rawPackages.whereType<String>().toList()
        : <String>[];

    return AppSettings(
      mtu: rawMtu.clamp(minMtu, maxMtu),
      routingMode: routingName == RoutingMode.global.name
          ? RoutingMode.global
          : RoutingMode.smart,
      windowsProxyMode: winModeName == WindowsProxyMode.tun.name
          ? WindowsProxyMode.tun
          : WindowsProxyMode.systemProxy,
      minimizeToTray: (json['minimizeToTray'] as bool?) ?? true,
      launchAtStartup: (json['launchAtStartup'] as bool?) ?? false,
      selectedOutboundTag: json['selectedOutboundTag'] as String?,
      excludedPackages: packages,
    );
  }
}
