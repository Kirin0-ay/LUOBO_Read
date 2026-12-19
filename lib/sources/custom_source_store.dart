import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../utils/app_logger.dart';
import '../utils/app_storage.dart';
import 'custom_source_client.dart';
import 'custom_source_manifest.dart';
import 'source_registry.dart';

/// 自定义源配置的本地存储与注册表同步。
///
/// 配置以 JSON 数组形式保存在 SharedPreferences 的 `custom_source_manifests_v1`，
/// 启动时加载并注册到 [SourceRegistry]；非法条目跳过并记录日志，不影响其他源。
class CustomSourceStore extends ChangeNotifier {
  CustomSourceStore({SourceRegistry? registry})
    : _registry = registry ?? SourceRegistry.instance;

  static final CustomSourceStore instance = CustomSourceStore();
  static const String storageKey = 'custom_source_manifests_v1';

  final SourceRegistry _registry;
  List<CustomSourceManifest> _manifests = const <CustomSourceManifest>[];

  List<CustomSourceManifest> get manifests =>
      List<CustomSourceManifest>.unmodifiable(_manifests);

  List<CustomMangaSource> get sources =>
      _manifests.map(CustomMangaSource.new).toList(growable: false);

  CustomSourceClient? clientFor(String id) {
    for (final manifest in _manifests) {
      if (manifest.id == id) {
        return CustomSourceClient(source: CustomMangaSource(manifest));
      }
    }
    return null;
  }

  Future<void> load() async {
    final prefs = await AppStorage.sharedPreferences();
    final raw = prefs.getString(storageKey);
    final parsed = <CustomSourceManifest>[];
    if (raw != null && raw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final entry in decoded) {
            try {
              if (entry is! Map) continue;
              final manifest = CustomSourceManifest.fromJson(
                Map<String, dynamic>.from(entry),
              );
              if (SourceRegistry.builtInIds.contains(manifest.id)) {
                throw FormatException('不能覆盖内置源: ${manifest.id}');
              }
              parsed.add(manifest);
            } catch (error, stack) {
              unawaited(
                AppLogger.instance.recordWarning(
                  error,
                  stackTrace: stack,
                  source: 'custom_source.load_entry',
                ),
              );
            }
          }
        }
      } catch (error, stack) {
        unawaited(
          AppLogger.instance.recordWarning(
            error,
            stackTrace: stack,
            source: 'custom_source.load',
          ),
        );
      }
    }
    _manifests = List<CustomSourceManifest>.unmodifiable(parsed);
    _syncRegistry();
    notifyListeners();
  }

  Future<CustomSourceManifest> importJson(String sourceJson) async {
    final dynamic decoded;
    try {
      decoded = jsonDecode(sourceJson);
    } on FormatException {
      throw const FormatException('配置不是合法 JSON');
    }
    if (decoded is! Map) {
      throw const FormatException('源配置根节点必须是 JSON 对象');
    }
    final manifest = CustomSourceManifest.fromJson(
      Map<String, dynamic>.from(decoded),
    );
    if (SourceRegistry.builtInIds.contains(manifest.id)) {
      throw FormatException('不能覆盖内置源: ${manifest.id}');
    }
    final next = <CustomSourceManifest>[
      ..._manifests.where((item) => item.id != manifest.id),
      manifest,
    ];
    await _persist(next);
    return manifest;
  }

  Future<bool> remove(String id) async {
    if (!_manifests.any((item) => item.id == id)) return false;
    final next = _manifests.where((item) => item.id != id).toList();
    await _persist(next);
    return true;
  }

  Future<void> _persist(List<CustomSourceManifest> next) async {
    final prefs = await AppStorage.sharedPreferences();
    final encoded = jsonEncode(
      next.map((manifest) => manifest.toJson()).toList(growable: false),
    );
    final ok = await prefs.setString(storageKey, encoded);
    if (!ok) {
      throw StateError('保存自定义源配置失败');
    }
    _manifests = List<CustomSourceManifest>.unmodifiable(next);
    _syncRegistry();
    notifyListeners();
  }

  void _syncRegistry() {
    _registry.removeAllCustomSources();
    for (final manifest in _manifests) {
      _registry.register(CustomMangaSource(manifest), replace: true);
    }
  }
}
