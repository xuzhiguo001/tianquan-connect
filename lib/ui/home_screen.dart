import 'dart:io';

import 'package:flutter/material.dart';

import '../models/app_settings.dart';
import '../services/vpn_controller.dart';
import 'theme.dart';

/// 主控首页：顶部品牌状态栏、居中大开关、当前命中节点卡片、实时速率与分流胶囊
class HomeScreen extends StatelessWidget {
  const HomeScreen({
    super.key,
    required this.controller,
    required this.onOpenNodesTab,
  });

  final VpnController controller;
  final VoidCallback onOpenNodesTab;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final state = controller.connectionState;
        final isConnected = state == VpnConnectionState.connected;
        final isConnecting = state == VpnConnectionState.connecting ||
            state == VpnConnectionState.disconnecting;
        final isError = state == VpnConnectionState.error;

        return Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
          child: Column(
            children: <Widget>[
              _buildBrandHeader(
                isConnected: isConnected,
                isConnecting: isConnecting,
                isError: isError,
              ),
              const Spacer(flex: 2),
              _buildConnectHero(
                context: context,
                state: state,
                isConnected: isConnected,
                isConnecting: isConnecting,
                isError: isError,
              ),
              const Spacer(flex: 2),
              if (controller.lastError != null &&
                  controller.lastError!.isNotEmpty) ...<Widget>[
                _buildErrorBanner(context, controller.lastError!),
                const SizedBox(height: 12),
              ],
              _buildActiveNodeCard(context, isConnected: isConnected),
              const SizedBox(height: 12),
              _buildSpeedAndRoutingCard(isConnected: isConnected),
            ],
          ),
        );
      },
    );
  }

  Widget _buildBrandHeader({
    required bool isConnected,
    required bool isConnecting,
    required bool isError,
  }) {
    final Color badgeColor;
    final String badgeText;
    if (isConnected) {
      badgeColor = TianQuanTheme.accentEmerald;
      badgeText = '加密保护中';
    } else if (isConnecting) {
      badgeColor = TianQuanTheme.accentAmber;
      badgeText = '正在连接';
    } else if (isError) {
      badgeColor = TianQuanTheme.accentDanger;
      badgeText = '连接异常';
    } else {
      badgeColor = TianQuanTheme.textMuted;
      badgeText = '未连接';
    }

    return Row(
      children: <Widget>[
        ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: Image.asset(
            'assets/icon/app_icon.png',
            width: 32,
            height: 32,
          ),
        ),
        const SizedBox(width: 10),
        const Text(
          AppMetadata.appName,
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.4,
            color: TianQuanTheme.textPrimary,
          ),
        ),
        const Spacer(),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: badgeColor.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: badgeColor.withValues(alpha: 0.35),
              width: 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  color: badgeColor,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                badgeText,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: badgeColor,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildConnectHero({
    required BuildContext context,
    required VpnConnectionState state,
    required bool isConnected,
    required bool isConnecting,
    required bool isError,
  }) {
    final Color ringColor;
    final String statusTitle;
    if (isConnected) {
      ringColor = TianQuanTheme.accentEmerald;
      statusTitle = '天泉加密保护中';
    } else if (state == VpnConnectionState.connecting) {
      ringColor = TianQuanTheme.accentAmber;
      statusTitle = '正在建立加密隧道';
    } else if (state == VpnConnectionState.disconnecting) {
      ringColor = TianQuanTheme.accentAmber;
      statusTitle = '正在安全断开';
    } else if (isError) {
      ringColor = TianQuanTheme.accentDanger;
      statusTitle = '连接中断，点击重试';
    } else {
      ringColor = TianQuanTheme.borderSubtle;
      statusTitle = '点击一键连接';
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        GestureDetector(
          onTap: controller.isBusy ? null : controller.toggleConnection,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 280),
            curve: Curves.easeOutCubic,
            width: 158,
            height: 158,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: isConnected
                  ? TianQuanTheme.accentEmerald.withValues(alpha: 0.10)
                  : TianQuanTheme.bgSurface,
              border: Border.all(
                color: ringColor,
                width: isConnected ? 2.5 : 1.6,
              ),
              boxShadow: isConnected
                  ? <BoxShadow>[
                      BoxShadow(
                        color:
                            TianQuanTheme.accentEmerald.withValues(alpha: 0.28),
                        blurRadius: 34,
                        spreadRadius: 2,
                      ),
                    ]
                  : const <BoxShadow>[],
            ),
            child: Center(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 260),
                width: 120,
                height: 120,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: isConnected
                      ? const LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: <Color>[
                            TianQuanTheme.accentEmerald,
                            TianQuanTheme.accentCyan,
                          ],
                        )
                      : null,
                  color: isConnected ? null : TianQuanTheme.bgElevated,
                ),
                child: Center(
                  child: isConnecting
                      ? const SizedBox(
                          width: 34,
                          height: 34,
                          child: CircularProgressIndicator(
                            strokeWidth: 3,
                            color: TianQuanTheme.accentAmber,
                          ),
                        )
                      : Icon(
                          Icons.power_settings_new_rounded,
                          size: 46,
                          color: isConnected
                              ? const Color(0xFF041410)
                              : TianQuanTheme.textPrimary,
                        ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        Text(
          statusTitle,
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: isConnected
                ? TianQuanTheme.accentEmerald
                : TianQuanTheme.textPrimary,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          isConnected ? controller.formattedDuration : '00:00:00',
          style: TextStyle(
            fontSize: 13,
            fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
            color: isConnected
                ? TianQuanTheme.textSecondary
                : TianQuanTheme.textMuted,
          ),
        ),
      ],
    );
  }

  Widget _buildErrorBanner(BuildContext context, String message) {
    final needElevation =
        Platform.isWindows && message.contains('管理员权限');
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: TianQuanTheme.accentDanger.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: TianQuanTheme.accentDanger.withValues(alpha: 0.35),
        ),
      ),
      child: Row(
        children: <Widget>[
          const Icon(
            Icons.error_outline_rounded,
            size: 18,
            color: TianQuanTheme.accentDanger,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(
                fontSize: 12,
                color: TianQuanTheme.textPrimary,
              ),
            ),
          ),
          if (needElevation) ...<Widget>[
            const SizedBox(width: 8),
            TextButton(
              onPressed: () async {
                final ok = await controller.requestWindowsElevation();
                if (!ok && context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('已取消管理员授权')),
                  );
                }
              },
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: const Text('提权重启', style: TextStyle(fontSize: 12)),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildActiveNodeCard(BuildContext context,
      {required bool isConnected}) {
    final node = controller.activeNode;
    final delayMs = controller.activeNodeDelayMs;
    final isAuto = controller.settings.isAutoSelect;

    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onOpenNodesTab,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          child: Row(
            children: <Widget>[
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: TianQuanTheme.bgElevated,
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(
                  isAuto ? Icons.bolt_rounded : Icons.push_pin_rounded,
                  size: 20,
                  color: node != null
                      ? TianQuanTheme.accentEmerald
                      : TianQuanTheme.textMuted,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Flexible(
                          child: Text(
                            node?.name ?? '尚未导入节点',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: TianQuanTheme.textPrimary,
                            ),
                          ),
                        ),
                        if (delayMs != null) ...<Widget>[
                          const SizedBox(width: 8),
                          Text(
                            '$delayMs ms',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: TianQuanTheme.delayColor(delayMs),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      node == null
                          ? '点击前往节点页粘贴或扫码导入'
                          : (isAuto ? '双节点自动测速择优' : '已手动锁定单节点'),
                      style: const TextStyle(
                        fontSize: 12,
                        color: TianQuanTheme.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              if (isConnected)
                Tooltip(
                  message: '一键重测延迟',
                  child: IconButton(
                    onPressed: controller.isTestingDelay
                        ? null
                        : controller.retestDelays,
                    icon: controller.isTestingDelay
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: TianQuanTheme.accentEmerald,
                            ),
                          )
                        : const Icon(
                            Icons.speed_rounded,
                            size: 20,
                            color: TianQuanTheme.accentCyan,
                          ),
                  ),
                )
              else
                const Icon(
                  Icons.chevron_right_rounded,
                  color: TianQuanTheme.textMuted,
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSpeedAndRoutingCard({required bool isConnected}) {
    final stats = controller.trafficStats;
    final routingMode = controller.settings.routingMode;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: _SpeedMetric(
                    icon: Icons.arrow_upward_rounded,
                    label: '上传',
                    value: TrafficStats.formatSpeed(stats.upBytesPerSec),
                    color: isConnected
                        ? TianQuanTheme.accentCyan
                        : TianQuanTheme.textMuted,
                  ),
                ),
                Container(
                  width: 1,
                  height: 26,
                  color: TianQuanTheme.borderSubtle,
                ),
                Expanded(
                  child: _SpeedMetric(
                    icon: Icons.arrow_downward_rounded,
                    label: '下载',
                    value: TrafficStats.formatSpeed(stats.downBytesPerSec),
                    color: isConnected
                        ? TianQuanTheme.accentEmerald
                        : TianQuanTheme.textMuted,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: TianQuanTheme.bgCanvas,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: TianQuanTheme.borderSubtle),
              ),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: _RoutingCapsuleButton(
                      label: '智能分流（绕过大陆）',
                      selected: routingMode == RoutingMode.smart,
                      onTap: () => controller.setRoutingMode(RoutingMode.smart),
                    ),
                  ),
                  Expanded(
                    child: _RoutingCapsuleButton(
                      label: '全局代理',
                      selected: routingMode == RoutingMode.global,
                      onTap: () =>
                          controller.setRoutingMode(RoutingMode.global),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SpeedMetric extends StatelessWidget {
  const _SpeedMetric({
    required this.icon,
    required this.label,
    required this.value,
    required this.color,
  });

  final IconData icon;
  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        Icon(icon, size: 15, color: color),
        const SizedBox(width: 5),
        Text(
          label,
          style: const TextStyle(
            fontSize: 12,
            color: TianQuanTheme.textSecondary,
          ),
        ),
        const SizedBox(width: 6),
        Text(
          value,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
            color: TianQuanTheme.textPrimary,
          ),
        ),
      ],
    );
  }
}

class _RoutingCapsuleButton extends StatelessWidget {
  const _RoutingCapsuleButton({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
        decoration: BoxDecoration(
          color: selected
              ? TianQuanTheme.accentEmerald.withValues(alpha: 0.16)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(
            color: selected
                ? TianQuanTheme.accentEmerald.withValues(alpha: 0.45)
                : Colors.transparent,
          ),
        ),
        child: Text(
          label,
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            color: selected
                ? TianQuanTheme.accentEmerald
                : TianQuanTheme.textSecondary,
          ),
        ),
      ),
    );
  }
}
