import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_logger.dart';
import 'comic_favorite_store.dart';
import 'novel_favorite_store.dart';
import 'novel_reading_store.dart';
import 'reading_history.dart';
import 'remote_library_client.dart';

const int deviceSyncHistoryLimit = 20;

/// 汇总本机的收藏与最近浏览记录，供电脑/手机互相交换。
Future<Map<String, dynamic>> collectDeviceSyncState() async {
  await ComicFavoriteStore().init();
  await NovelFavoriteStore().init();
  await ReadingHistory.flush();
  await NovelReadingStore.flush();
  final comicHistory = await ReadingHistory.exportRecent();
  final novelHistory = await NovelReadingStore().exportSynced();
  return {
    'version': 1,
    'deviceId': await _deviceId(),
    'comicFavorites': ComicFavoriteStore().exportSynced(),
    'novelFavorites': NovelFavoriteStore().exportSynced(),
    'comicHistory': comicHistory,
    'novelHistory': novelHistory,
  };
}

/// 把对端合并后的状态写入本机：收藏合并去重，浏览记录只保留最近 20 条。
Future<void> applyDeviceSyncState(Map<String, dynamic> state) async {
  final comicFavorites = state['comicFavorites'];
  if (comicFavorites is List) {
    await ComicFavoriteStore().applySynced(comicFavorites);
  }
  final novelFavorites = state['novelFavorites'];
  if (novelFavorites is List) {
    await NovelFavoriteStore().applySynced(novelFavorites);
  }
  final comicHistory = state['comicHistory'];
  if (comicHistory is List) {
    await ReadingHistory.mergeSynced(comicHistory);
  }
  final novelHistory = state['novelHistory'];
  if (novelHistory is List) {
    await NovelReadingStore().mergeSynced(novelHistory);
  }
  // 合并浏览记录后再回填收藏的阅读进度与最后阅读时间，保证标题后缀与排序一致。
  for (final entry in await ReadingHistory.readRecent(limit: 20)) {
    final chapterName = entry.record.chapterName;
    final number = _chapterNumberFromName(chapterName);
    if (number == null) continue;
    await ComicFavoriteStore().updateReadingProgress(
      pathWord: entry.pathWord,
      chapterName: chapterName,
      chapterNumber: number,
      readAt: entry.record.updatedAt,
    );
  }
}

int? _chapterNumberFromName(String name) {
  final match = RegExp(r'第\s*(\d+)\s*[话話章回]').firstMatch(name);
  return match == null ? null : int.tryParse(match.group(1)!);
}

Future<String> _deviceId() async {
  final prefs = await SharedPreferences.getInstance();
  final existing = prefs.getString('device_sync_id_v1');
  if (existing != null && existing.isNotEmpty) return existing;
  final random = Random.secure();
  final buffer = StringBuffer();
  for (var i = 0; i < 8; i++) {
    buffer.write(random.nextInt(256).toRadixString(16).padLeft(2, '0'));
  }
  final id = buffer.toString();
  await prefs.setString('device_sync_id_v1', id);
  return id;
}

/// 手机端与电脑连接后交换收藏与浏览记录；持续连接时每 2 小时再同步一次。
class DeviceSyncService {
  DeviceSyncService._();

  static final DeviceSyncService _instance = DeviceSyncService._();
  factory DeviceSyncService() => _instance;

  static const Duration interval = Duration(hours: 2);

  Timer? _timer;
  bool _syncing = false;
  DateTime? _lastSyncAt;

  DateTime? get lastSyncAt => _lastSyncAt;
  bool get syncing => _syncing;

  /// 应用启动时调用：已配置电脑地址则立即同步一次并开始每 2 小时轮询。
  Future<void> startIfConfigured() async {
    final config = await RemoteLibraryClient.loadAddressConfig();
    if (!config.hasAny) return;
    _ensureTimer();
    await syncNow();
  }

  /// 手机连接到电脑后调用：立刻交换一次，并保持每 2 小时同步。
  Future<bool> onConnected() async {
    _ensureTimer();
    return syncNow();
  }

  void _ensureTimer() {
    _timer ??= Timer.periodic(interval, (_) {
      unawaited(syncNow());
    });
  }

  Future<bool> syncNow() async {
    final config = await RemoteLibraryClient.loadAddressConfig();
    if (!config.hasAny) return false;
    if (_syncing) return false;
    _syncing = true;
    try {
      final client = RemoteLibraryClient.auto();
      final local = await collectDeviceSyncState();
      final merged = await client.exchangeSync(local);
      await applyDeviceSyncState(merged);
      _lastSyncAt = DateTime.now();
      return true;
    } catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'device_sync.sync',
        ),
      );
      return false;
    } finally {
      _syncing = false;
    }
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  @visibleForTesting
  void resetForTesting() {
    _timer?.cancel();
    _timer = null;
    _syncing = false;
    _lastSyncAt = null;
  }
}
