import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/app_settings.dart';
import '../models/node_config.dart';

/// 离线规则集释放结果
class RuleSetPaths {
  const RuleSetPaths({
    required this.workingDir,
    required this.geositeCnPath,
    required this.geoipCnPath,
    required this.cacheFilePath,
  });

  final String workingDir;
  final String geositeCnPath;
  final String geoipCnPath;
  final String cacheFilePath;
}

/// 本地持久化与离线规则集释放服务
class StorageService {
  static const String _nodesKey = 'tq_nodes_v1';
  static const String _settingsKey = 'tq_settings_v1';

  SharedPreferences? _prefs;

  Future<SharedPreferences> _getPrefs() async {
    _prefs ??= await SharedPreferences.getInstance();
    return _prefs!;
  }

  /// 读取已保存的节点列表
  Future<List<NodeConfig>> loadNodes() async {
    final prefs = await _getPrefs();
    final raw = prefs.getString(_nodesKey);
    if (raw == null || raw.trim().isEmpty) {
      return <NodeConfig>[];
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return <NodeConfig>[];
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(NodeConfig.fromJson)
          .toList();
    } catch (_) {
      return <NodeConfig>[];
    }
  }

  /// 持久化节点列表
  Future<void> saveNodes(List<NodeConfig> nodes) async {
    final prefs = await _getPrefs();
    final payload = jsonEncode(nodes.map((n) => n.toJson()).toList());
    await prefs.setString(_nodesKey, payload);
  }

  /// 读取应用配置
  Future<AppSettings> loadSettings() async {
    final prefs = await _getPrefs();
    final raw = prefs.getString(_settingsKey);
    if (raw == null || raw.trim().isEmpty) {
      return const AppSettings();
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        return const AppSettings();
      }
      return AppSettings.fromJson(decoded);
    } catch (_) {
      return const AppSettings();
    }
  }

  /// 持久化应用配置
  Future<void> saveSettings(AppSettings settings) async {
    final prefs = await _getPrefs();
    await prefs.setString(_settingsKey, jsonEncode(settings.toJson()));
  }

  /// 获取「天泉连接」本地运行目录并释放随包内置的离线 .srs 规则集
  Future<RuleSetPaths> ensureOfflineRuleSets() async {
    final baseDir = await getApplicationSupportDirectory();
    final workingDir = Directory(p.join(baseDir.path, 'TianQuanConnect'));
    final rulesDir = Directory(p.join(workingDir.path, 'rules'));

    if (!await rulesDir.exists()) {
      await rulesDir.create(recursive: true);
    }

    final geositeFile = File(p.join(rulesDir.path, 'geosite-cn.srs'));
    final geoipFile = File(p.join(rulesDir.path, 'geoip-cn.srs'));

    await _extractAssetIfNeeded('assets/rules/geosite-cn.srs', geositeFile);
    await _extractAssetIfNeeded('assets/rules/geoip-cn.srs', geoipFile);

    return RuleSetPaths(
      workingDir: workingDir.path,
      geositeCnPath: geositeFile.path,
      geoipCnPath: geoipFile.path,
      cacheFilePath: p.join(workingDir.path, 'cache.db'),
    );
  }

  Future<void> _extractAssetIfNeeded(String assetKey, File target) async {
    final exists = await target.exists();
    if (exists && await target.length() > 0) {
      return;
    }
    final byteData = await rootBundle.load(assetKey);
    final bytes = byteData.buffer.asUint8List(
      byteData.offsetInBytes,
      byteData.lengthInBytes,
    );
    await target.writeAsBytes(bytes, flush: true);
  }
}
