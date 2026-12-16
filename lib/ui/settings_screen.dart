import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/app_settings.dart';
import '../services/vpn_controller.dart';
import 'theme.dart';

/// 设置与诊断页：MTU 调节、平台专属项、实时日志与版本信息
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key, required this.controller});

  final VpnController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final settings = controller.settings;
        return ListView(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
          children: <Widget>[
            const Text(
              '设置与诊断',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: TianQuanTheme.textPrimary,
              ),
            ),
            const SizedBox(height: 14),
            _buildMtuCard(settings),
            const SizedBox(height: 12),
            if (Platform.isWindows)
              _buildWindowsPlatformCard(context, settings)
            else if (Platform.isAndroid)
              _buildAndroidPlatformCard(context, settings),
            if (Platform.isWindows || Platform.isAndroid)
              const SizedBox(height: 12),
            _buildLogsCard(context),
            const SizedBox(height: 12),
            _buildAboutCard(),
          ],
        );
      },
    );
  }

  Widget _buildMtuCard(AppSettings settings) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                const Text(
                  '弱网传输参数',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: TianQuanTheme.textPrimary,
                  ),
                ),
                const SizedBox(width: 6),
                const Tooltip(
                  message:
                      '移动网络与跨国基站链路易因报文过大产生分片丢包，推荐保持默认 1360',
                  child: Icon(
                    Icons.help_outline_rounded,
                    size: 16,
                    color: TianQuanTheme.textMuted,
                  ),
                ),
                const Spacer(),
                Text(
                  'MTU ${settings.mtu}',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: TianQuanTheme.accentEmerald,
                  ),
                ),
              ],
            ),
            Slider(
              value: settings.mtu.toDouble(),
              min: AppSettings.minMtu.toDouble(),
              max: AppSettings.maxMtu.toDouble(),
              divisions: (AppSettings.maxMtu - AppSettings.minMtu) ~/ 10,
              label: '${settings.mtu}',
              onChanged: (value) => controller.setMtu(value.round()),
            ),
            Row(
              children: <Widget>[
                const Text(
                  '1280',
                  style: TextStyle(fontSize: 11, color: TianQuanTheme.textMuted),
                ),
                const Spacer(),
                if (settings.mtu != AppSettings.defaultMtu)
                  TextButton(
                    onPressed: () => controller.setMtu(AppSettings.defaultMtu),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: const Text(
                      '恢复默认 1360',
                      style: TextStyle(fontSize: 12),
                    ),
                  )
                else
                  const Text(
                    '弱网推荐值',
                    style: TextStyle(
                      fontSize: 11,
                      color: TianQuanTheme.textSecondary,
                    ),
                  ),
                const Spacer(),
                const Text(
                  '1500',
                  style: TextStyle(fontSize: 11, color: TianQuanTheme.textMuted),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildWindowsPlatformCard(
    BuildContext context,
    AppSettings settings,
  ) {
    final isTun = settings.windowsProxyMode == WindowsProxyMode.tun;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Text(
              '桌面端运行设置',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: TianQuanTheme.textPrimary,
              ),
            ),
            const SizedBox(height: 10),
            SegmentedButton<WindowsProxyMode>(
              segments: const <ButtonSegment<WindowsProxyMode>>[
                ButtonSegment<WindowsProxyMode>(
                  value: WindowsProxyMode.systemProxy,
                  label: Text('系统代理', style: TextStyle(fontSize: 12)),
                ),
                ButtonSegment<WindowsProxyMode>(
                  value: WindowsProxyMode.tun,
                  label: Text('虚拟网卡模式', style: TextStyle(fontSize: 12)),
                ),
              ],
              selected: <WindowsProxyMode>{settings.windowsProxyMode},
              onSelectionChanged: (selection) {
                controller.setWindowsProxyMode(selection.first);
              },
            ),
            if (isTun && !controller.isWindowsElevated) ...<Widget>[
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: () async {
                    final ok = await controller.requestWindowsElevation();
                    if (!ok && context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('已取消管理员授权')),
                      );
                    }
                  },
                  icon: const Icon(Icons.admin_panel_settings_outlined, size: 17),
                  label: const Text('以管理员身份重启启用虚拟网卡'),
                ),
              ),
            ],
            const Divider(height: 22),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text(
                '关闭窗口最小化到托盘',
                style: TextStyle(fontSize: 13),
              ),
              value: settings.minimizeToTray,
              onChanged: controller.setMinimizeToTray,
            ),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text(
                '开机自动启动',
                style: TextStyle(fontSize: 13),
              ),
              value: settings.launchAtStartup,
              onChanged: controller.setLaunchAtStartup,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAndroidPlatformCard(
    BuildContext context,
    AppSettings settings,
  ) {
    final excludedCount = settings.excludedPackages.length;
    return Card(
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        leading: const Icon(
          Icons.apps_rounded,
          color: TianQuanTheme.accentCyan,
        ),
        title: const Text(
          '分应用绕过',
          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        ),
        subtitle: Text(
          excludedCount == 0 ? '未排除任何应用' : '已排除 $excludedCount 个国内应用直连',
          style: const TextStyle(
            fontSize: 12,
            color: TianQuanTheme.textSecondary,
          ),
        ),
        trailing: const Icon(
          Icons.chevron_right_rounded,
          color: TianQuanTheme.textMuted,
        ),
        onTap: () {
          Navigator.of(context).push<void>(
            MaterialPageRoute<void>(
              builder: (_) => _BypassAppsPage(controller: controller),
            ),
          );
        },
      ),
    );
  }

  Widget _buildLogsCard(BuildContext context) {
    final logs = controller.logs;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                const Text(
                  '运行日志诊断',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: TianQuanTheme.textPrimary,
                  ),
                ),
                const Spacer(),
                TextButton(
                  onPressed: controller.clearLogs,
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: const Text('清空', style: TextStyle(fontSize: 12)),
                ),
                const SizedBox(width: 4),
                FilledButton.tonalIcon(
                  onPressed: () async {
                    await Clipboard.setData(
                      ClipboardData(text: controller.exportDiagnosticLogs()),
                    );
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('已复制排障日志到剪贴板')),
                      );
                    }
                  },
                  icon: const Icon(Icons.copy_rounded, size: 14),
                  label: const Text('复制日志', style: TextStyle(fontSize: 12)),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Container(
              height: 165,
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: TianQuanTheme.bgCanvas,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: TianQuanTheme.borderSubtle),
              ),
              child: logs.isEmpty
                  ? const Center(
                      child: Text(
                        '暂无核心运行日志',
                        style: TextStyle(
                          fontSize: 12,
                          color: TianQuanTheme.textMuted,
                        ),
                      ),
                    )
                  : ListView.builder(
                      reverse: true,
                      itemCount: logs.length,
                      itemBuilder: (_, index) {
                        final line = logs[logs.length - 1 - index];
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 3),
                          child: SelectableText(
                            line,
                            style: const TextStyle(
                              fontSize: 11,
                              height: 1.35,
                              fontFamily: 'monospace',
                              color: TianQuanTheme.textSecondary,
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAboutCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: <Widget>[
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.asset(
                'assets/icon/app_icon.png',
                width: 28,
                height: 28,
              ),
            ),
            const SizedBox(width: 10),
            const Text(
              '${AppMetadata.appName} ${AppMetadata.version}',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: TianQuanTheme.textPrimary,
              ),
            ),
            const Spacer(),
            const Text(
              '内核 1.14.9',
              style: TextStyle(
                fontSize: 12,
                color: TianQuanTheme.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Android 分应用绕过选择页
class _BypassAppsPage extends StatefulWidget {
  const _BypassAppsPage({required this.controller});

  final VpnController controller;

  @override
  State<_BypassAppsPage> createState() => _BypassAppsPageState();
}

class _BypassAppsPageState extends State<_BypassAppsPage> {
  List<InstalledAppInfo> _allApps = <InstalledAppInfo>[];
  late Set<String> _selected;
  String _query = '';
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _selected = widget.controller.settings.excludedPackages.toSet();
    _loadApps();
  }

  Future<void> _loadApps() async {
    final apps = await widget.controller.loadInstalledApps();
    if (!mounted) return;
    setState(() {
      _allApps = apps;
      _loading = false;
    });
  }

  Future<void> _saveAndClose() async {
    await widget.controller.setExcludedPackages(_selected.toList());
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final keyword = _query.trim().toLowerCase();
    final filtered = _allApps.where((app) {
      if (keyword.isEmpty) return true;
      return app.appName.toLowerCase().contains(keyword) ||
          app.packageName.toLowerCase().contains(keyword);
    }).toList();

    return Scaffold(
      appBar: AppBar(
        backgroundColor: TianQuanTheme.bgCanvas,
        title: const Text('分应用绕过', style: TextStyle(fontSize: 16)),
        actions: <Widget>[
          TextButton(
            onPressed: _saveAndClose,
            child: const Text('保存'),
          ),
        ],
      ),
      body: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: TextField(
              onChanged: (value) => setState(() => _query = value),
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search_rounded, size: 20),
                hintText: '搜索应用名称或包名',
                filled: true,
                fillColor: TianQuanTheme.bgSurface,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide:
                      const BorderSide(color: TianQuanTheme.borderSubtle),
                ),
              ),
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : filtered.isEmpty
                    ? const Center(
                        child: Text(
                          '未找到匹配应用',
                          style: TextStyle(color: TianQuanTheme.textMuted),
                        ),
                      )
                    : ListView.builder(
                        itemCount: filtered.length,
                        itemBuilder: (_, index) {
                          final app = filtered[index];
                          final checked = _selected.contains(app.packageName);
                          return CheckboxListTile(
                            value: checked,
                            title: Text(
                              app.appName,
                              style: const TextStyle(fontSize: 14),
                            ),
                            subtitle: Text(
                              app.packageName,
                              style: const TextStyle(
                                fontSize: 11,
                                color: TianQuanTheme.textMuted,
                              ),
                            ),
                            onChanged: (val) {
                              setState(() {
                                if (val == true) {
                                  _selected.add(app.packageName);
                                } else {
                                  _selected.remove(app.packageName);
                                }
                              });
                            },
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }
}
