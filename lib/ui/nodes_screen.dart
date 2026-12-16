import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../models/node_config.dart';
import '../services/vpn_controller.dart';
import 'theme.dart';

/// 节点管理页：自动择优、剪贴板批量粘贴导入、Android 扫码导入与手动锁定
class NodesScreen extends StatelessWidget {
  const NodesScreen({super.key, required this.controller});

  final VpnController controller;

  Future<void> _importFromClipboard(BuildContext context) async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('剪贴板为空，请先复制节点分享链接')),
        );
      }
      return;
    }

    final feedback = await controller.importFromText(text);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(feedback.toChineseSummary())),
      );
    }
  }

  Future<void> _openManualImportDialog(BuildContext context) async {
    final textController = TextEditingController();
    final submitted = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          backgroundColor: TianQuanTheme.bgSurface,
          title: const Text('粘贴节点链接', style: TextStyle(fontSize: 16)),
          content: SizedBox(
            width: 340,
            child: TextField(
              controller: textController,
              maxLines: 5,
              minLines: 3,
              style: const TextStyle(fontSize: 13),
              decoration: InputDecoration(
                hintText: '每行一条 vless:// 链接',
                hintStyle: const TextStyle(color: TianQuanTheme.textMuted),
                filled: true,
                fillColor: TianQuanTheme.bgCanvas,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide:
                      const BorderSide(color: TianQuanTheme.borderSubtle),
                ),
              ),
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.of(dialogContext).pop(textController.text),
              child: const Text('导入'),
            ),
          ],
        );
      },
    );
    textController.dispose();

    if (submitted == null || submitted.trim().isEmpty) return;
    final feedback = await controller.importFromText(submitted);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(feedback.toChineseSummary())),
      );
    }
  }

  Future<void> _openQrScanner(BuildContext context) async {
    if (!Platform.isAndroid) return;
    final scanned = await Navigator.of(context).push<String>(
      MaterialPageRoute<String>(
        builder: (_) => const _QrScannerPage(),
      ),
    );
    if (scanned == null || scanned.trim().isEmpty) return;

    final feedback = await controller.importFromText(scanned);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(feedback.toChineseSummary())),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final nodes = controller.nodes;
        final isAuto = controller.settings.isAutoSelect;

        return Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  const Text(
                    '节点管理',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: TianQuanTheme.textPrimary,
                    ),
                  ),
                  const Spacer(),
                  if (controller.isConnected)
                    IconButton(
                      tooltip: '重测延迟',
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
                ],
              ),
              const SizedBox(height: 12),
              _buildImportBar(context),
              const SizedBox(height: 12),
              _buildAutoSelectCard(isAuto: isAuto),
              const SizedBox(height: 12),
              Expanded(
                child: nodes.isEmpty
                    ? _buildEmptyState()
                    : ListView.separated(
                        itemCount: nodes.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 10),
                        itemBuilder: (context, index) {
                          return _buildNodeTile(context, nodes[index]);
                        },
                      ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildImportBar(BuildContext context) {
    return Row(
      children: <Widget>[
        Expanded(
          child: FilledButton.icon(
            onPressed: () => _importFromClipboard(context),
            icon: const Icon(Icons.content_paste_rounded, size: 17),
            label: const Text('粘贴导入', style: TextStyle(fontSize: 13)),
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 11),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        OutlinedButton.icon(
          onPressed: () => _openManualImportDialog(context),
          icon: const Icon(Icons.edit_note_rounded, size: 18),
          label: const Text('输入', style: TextStyle(fontSize: 13)),
          style: OutlinedButton.styleFrom(
            foregroundColor: TianQuanTheme.textPrimary,
            side: const BorderSide(color: TianQuanTheme.borderSubtle),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
        ),
        if (Platform.isAndroid) ...<Widget>[
          const SizedBox(width: 8),
          OutlinedButton.icon(
            onPressed: () => _openQrScanner(context),
            icon: const Icon(Icons.qr_code_scanner_rounded, size: 18),
            label: const Text('扫码', style: TextStyle(fontSize: 13)),
            style: OutlinedButton.styleFrom(
              foregroundColor: TianQuanTheme.accentCyan,
              side: const BorderSide(color: TianQuanTheme.borderSubtle),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildAutoSelectCard({required bool isAuto}) {
    final activeNode = controller.activeNode;
    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: isAuto
              ? TianQuanTheme.accentEmerald.withValues(alpha: 0.7)
              : TianQuanTheme.borderSubtle,
          width: isAuto ? 1.4 : 1,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => controller.selectOutbound(null),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: <Widget>[
              Icon(
                Icons.bolt_rounded,
                size: 22,
                color: isAuto
                    ? TianQuanTheme.accentEmerald
                    : TianQuanTheme.textMuted,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    const Text(
                      '双节点自动测速择优',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: TianQuanTheme.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      isAuto && activeNode != null && controller.isConnected
                          ? '当前命中：${activeNode.name}'
                          : '按实测延迟自动选择最优线路',
                      style: const TextStyle(
                        fontSize: 12,
                        color: TianQuanTheme.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                isAuto
                    ? Icons.check_circle_rounded
                    : Icons.radio_button_unchecked_rounded,
                size: 20,
                color: isAuto
                    ? TianQuanTheme.accentEmerald
                    : TianQuanTheme.textMuted,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildNodeTile(BuildContext context, NodeConfig node) {
    final isLocked = !controller.settings.isAutoSelect &&
        controller.settings.selectedOutboundTag == node.outboundTag;
    final isAutoActive = controller.settings.isAutoSelect &&
        controller.isConnected &&
        controller.activeNodeTag == node.outboundTag;
    final delayMs = controller.nodeDelays[node.outboundTag];

    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: isLocked
              ? TianQuanTheme.accentCyan.withValues(alpha: 0.7)
              : (isAutoActive
                  ? TianQuanTheme.accentEmerald.withValues(alpha: 0.45)
                  : TianQuanTheme.borderSubtle),
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => controller.selectOutbound(node.outboundTag),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 11, 6, 11),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Flexible(
                          child: Text(
                            node.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: TianQuanTheme.textPrimary,
                            ),
                          ),
                        ),
                        if (isLocked) ...<Widget>[
                          const SizedBox(width: 6),
                          _buildTag('已锁定', TianQuanTheme.accentCyan),
                        ] else if (isAutoActive) ...<Widget>[
                          const SizedBox(width: 6),
                          _buildTag('当前命中', TianQuanTheme.accentEmerald),
                        ],
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${node.endpointLabel} · ${node.sni}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        color: TianQuanTheme.textSecondary,
                      ),
                    ),
                  ],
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
              PopupMenuButton<String>(
                icon: const Icon(
                  Icons.more_vert_rounded,
                  size: 19,
                  color: TianQuanTheme.textMuted,
                ),
                color: TianQuanTheme.bgElevated,
                onSelected: (action) async {
                  if (action == 'copy') {
                    await Clipboard.setData(
                      ClipboardData(text: node.toVlessUri()),
                    );
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('已复制节点分享链接')),
                      );
                    }
                  } else if (action == 'delete') {
                    await controller.deleteNode(node.id);
                  }
                },
                itemBuilder: (_) => const <PopupMenuEntry<String>>[
                  PopupMenuItem<String>(value: 'copy', child: Text('复制分享链接')),
                  PopupMenuItem<String>(
                    value: 'delete',
                    child: Text(
                      '删除节点',
                      style: TextStyle(color: TianQuanTheme.accentDanger),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTag(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: const <Widget>[
          Icon(
            Icons.dns_outlined,
            size: 40,
            color: TianQuanTheme.textMuted,
          ),
          SizedBox(height: 10),
          Text(
            '暂无节点配置',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w500,
              color: TianQuanTheme.textSecondary,
            ),
          ),
          SizedBox(height: 4),
          Text(
            '请粘贴服务端生成的 vless:// 链接',
            style: TextStyle(fontSize: 12, color: TianQuanTheme.textMuted),
          ),
        ],
      ),
    );
  }
}

/// Android 摄像头扫描节点二维码页面
class _QrScannerPage extends StatefulWidget {
  const _QrScannerPage();

  @override
  State<_QrScannerPage> createState() => _QrScannerPageState();
}

class _QrScannerPageState extends State<_QrScannerPage> {
  bool _captured = false;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: TianQuanTheme.bgCanvas,
        title: const Text('扫描节点二维码', style: TextStyle(fontSize: 16)),
      ),
      body: MobileScanner(
        onDetect: (capture) {
          if (_captured) return;
          for (final barcode in capture.barcodes) {
            final value = barcode.rawValue?.trim();
            if (value != null && value.isNotEmpty) {
              _captured = true;
              Navigator.of(context).pop(value);
              return;
            }
          }
        },
      ),
    );
  }
}
