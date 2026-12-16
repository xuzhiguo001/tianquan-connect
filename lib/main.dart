import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

import 'services/vpn_controller.dart';
import 'ui/home_screen.dart';
import 'ui/nodes_screen.dart';
import 'ui/settings_screen.dart';
import 'ui/theme.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();

  final startMinimized = args.contains('--minimized');
  final controller = VpnController();

  if (Platform.isWindows) {
    await windowManager.ensureInitialized();
    const windowOptions = WindowOptions(
      size: Size(400, 680),
      minimumSize: Size(380, 640),
      maximumSize: Size(480, 820),
      center: true,
      backgroundColor: TianQuanTheme.bgCanvas,
      title: AppMetadata.appName,
      titleBarStyle: TitleBarStyle.normal,
    );
    await windowManager.waitUntilReadyToShow(windowOptions, () async {
      await windowManager.setPreventClose(true);
      if (!startMinimized) {
        await windowManager.show();
        await windowManager.focus();
      }
    });
  } else if (Platform.isAndroid) {
    await SystemChrome.setPreferredOrientations(<DeviceOrientation>[
      DeviceOrientation.portraitUp,
    ]);
    SystemChrome.setSystemUIOverlayStyle(
      const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        systemNavigationBarColor: TianQuanTheme.bgSurface,
        systemNavigationBarIconBrightness: Brightness.light,
      ),
    );
  }

  await controller.initialize();

  runApp(TianQuanApp(controller: controller));
}

class TianQuanApp extends StatelessWidget {
  const TianQuanApp({super.key, required this.controller});

  final VpnController controller;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: AppMetadata.appName,
      debugShowCheckedModeBanner: false,
      theme: TianQuanTheme.buildDarkTheme(),
      home: _MainShell(controller: controller),
    );
  }
}

class _MainShell extends StatefulWidget {
  const _MainShell({required this.controller});

  final VpnController controller;

  @override
  State<_MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<_MainShell>
    with WindowListener, TrayListener {
  int _currentTab = 0;
  bool _exiting = false;

  @override
  void initState() {
    super.initState();
    if (Platform.isWindows) {
      windowManager.addListener(this);
      trayManager.addListener(this);
      widget.controller.addListener(_syncTrayMenu);
      _initWindowsTray();
    }
  }

  Future<void> _initWindowsTray() async {
    try {
      await trayManager.setIcon(
        widget.controller.isConnected
            ? 'assets/icon/tray_connected.ico'
            : 'assets/icon/tray_disconnected.ico',
      );
      await trayManager.setToolTip(
        widget.controller.isConnected ? '天泉连接 - 已连接' : '天泉连接 - 未连接',
      );
      await _rebuildTrayMenu();
    } catch (_) {
      // 忽略个别环境无系统托盘时的异常
    }
  }

  void _syncTrayMenu() {
    if (!Platform.isWindows || _exiting) return;
    _rebuildTrayMenu();
  }

  Future<void> _rebuildTrayMenu() async {
    try {
      final menu = Menu(
        items: <MenuItem>[
          MenuItem(
            key: 'toggle',
            label: widget.controller.isConnected ? '断开连接' : '立即连接',
          ),
          MenuItem(
            key: 'show',
            label: '显示主界面',
          ),
          MenuItem.separator(),
          MenuItem(
            key: 'exit',
            label: '退出天泉连接',
          ),
        ],
      );
      await trayManager.setContextMenu(menu);
    } catch (_) {}
  }

  Future<void> _gracefulExit() async {
    if (_exiting) return;
    _exiting = true;
    await widget.controller.shutdown();
    if (Platform.isWindows) {
      try {
        await trayManager.destroy();
      } catch (_) {}
      await windowManager.setPreventClose(false);
      await windowManager.destroy();
    }
  }

  @override
  Future<void> onWindowClose() async {
    if (!Platform.isWindows) return;
    if (widget.controller.settings.minimizeToTray) {
      await windowManager.hide();
    } else {
      await _gracefulExit();
    }
  }

  @override
  void onTrayIconMouseDown() {
    if (!Platform.isWindows) return;
    windowManager.show();
    windowManager.focus();
  }

  @override
  void onTrayIconRightMouseDown() {
    if (!Platform.isWindows) return;
    trayManager.popUpContextMenu();
  }

  @override
  Future<void> onTrayMenuItemClick(MenuItem menuItem) async {
    switch (menuItem.key) {
      case 'toggle':
        await widget.controller.toggleConnection();
        break;
      case 'show':
        await windowManager.show();
        await windowManager.focus();
        break;
      case 'exit':
        await _gracefulExit();
        break;
    }
  }

  @override
  void dispose() {
    if (Platform.isWindows) {
      widget.controller.removeListener(_syncTrayMenu);
      windowManager.removeListener(this);
      trayManager.removeListener(this);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pages = <Widget>[
      HomeScreen(
        controller: widget.controller,
        onOpenNodesTab: () => setState(() => _currentTab = 1),
      ),
      NodesScreen(controller: widget.controller),
      SettingsScreen(controller: widget.controller),
    ];

    return Scaffold(
      body: SafeArea(
        child: IndexedStack(
          index: _currentTab,
          children: pages,
        ),
      ),
      bottomNavigationBar: Container(
        decoration: const BoxDecoration(
          border: Border(
            top: BorderSide(color: TianQuanTheme.borderSubtle, width: 1),
          ),
        ),
        child: NavigationBar(
          selectedIndex: _currentTab,
          onDestinationSelected: (index) {
            setState(() => _currentTab = index);
          },
          destinations: const <NavigationDestination>[
            NavigationDestination(
              icon: Icon(Icons.shield_outlined),
              selectedIcon: Icon(Icons.shield_rounded),
              label: '连接',
            ),
            NavigationDestination(
              icon: Icon(Icons.dns_outlined),
              selectedIcon: Icon(Icons.dns_rounded),
              label: '节点',
            ),
            NavigationDestination(
              icon: Icon(Icons.tune_outlined),
              selectedIcon: Icon(Icons.tune_rounded),
              label: '设置',
            ),
          ],
        ),
      ),
    );
  }
}
