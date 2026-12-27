import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/user_manager.dart';
import 'app_logger.dart';
import 'comic_favorite_store.dart';
import 'local_library_server.dart';
import 'novel_favorite_store.dart';
import 'novel_reading_store.dart';
import 'reading_history.dart';
import 'remote_library_client.dart';
import 'upscale_manager_service.dart';
import 'upscale_service.dart';

enum DeviceSyncChannel { remoteLibrary, upscaleServer }

class DeviceSyncResult {
  const DeviceSyncResult({
    required this.ok,
    required this.message,
    this.channel,
    this.syncedAt,
  });

  final bool ok;
  final String message;
  final DeviceSyncChannel? channel;
  final DateTime? syncedAt;
}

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
  // 合并浏览记录后再批量回填收藏的阅读进度与最后阅读时间，保证标题后缀与排序一致且只刷新一次。
  final progressUpdates = <({
    String pathWord,
    String? chapterName,
    int? chapterNumber,
    int? totalChapters,
    DateTime? readAt,
  })>[];
  for (final entry in await ReadingHistory.readRecent(limit: 20)) {
    final chapterName = entry.record.chapterName;
    final number = _chapterNumberFromName(chapterName);
    if (number == null) continue;
    progressUpdates.add((
      pathWord: entry.pathWord,
      chapterName: chapterName,
      chapterNumber: number,
      totalChapters: null,
      readAt: entry.record.updatedAt,
    ));
  }
  if (progressUpdates.isNotEmpty) {
    await ComicFavoriteStore().updateReadingProgressBatch(progressUpdates);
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

/// 手机端与电脑连接后交换收藏与浏览记录；支持电脑书库（8766）与超分服务（18765）双通道。
class DeviceSyncService {
  DeviceSyncService._();

  static final DeviceSyncService _instance = DeviceSyncService._();
  factory DeviceSyncService() => _instance;

  static const Duration interval = Duration(hours: 2);
  static const Duration _resumeThrottle = Duration(seconds: 30);

  final ValueNotifier<bool> _syncingNotifier = ValueNotifier<bool>(false);
  Timer? _timer;
  bool _syncing = false;
  DateTime? _lastSyncAt;

  DateTime? get lastSyncAt => _lastSyncAt;
  bool get syncing => _syncing;
  ValueListenable<bool> get syncingListenable => _syncingNotifier;

  void _setSyncing(bool value) {
    _syncing = value;
    if (_syncingNotifier.value != value) {
      _syncingNotifier.value = value;
    }
  }

  /// 应用启动时调用：检测已配置的电脑书库 / 超分通道（或电脑本地超分中转）并执行一次同步检测。
  Future<void> startIfConfigured() async {
    final hasChannel = await _hasAnyCandidateChannel();
    if (!hasChannel) return;
    _ensureTimer();
    await syncWithDetails();
  }

  /// 每次重新打开/切回前台时进行一次防抖同步检测。
  Future<void> onAppResumed() async {
    if (_syncing) return;
    final last = _lastSyncAt;
    if (last != null && DateTime.now().difference(last) < _resumeThrottle) {
      return;
    }
    final hasChannel = await _hasAnyCandidateChannel();
    if (!hasChannel) return;
    _ensureTimer();
    await syncWithDetails();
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

  static String get _localUpscaleBase =>
      'http://127.0.0.1:${UpscaleManagerService.serverPort}';

  static bool _isLocalUpscaleBase(String base) =>
      _normalizeBase(base) == _localUpscaleBase;

  static bool _hasRemoteDelta(
    Map<String, dynamic> local,
    Map<String, dynamic> merged,
  ) {
    for (final key in const [
      'comicFavorites',
      'novelFavorites',
      'comicHistory',
      'novelHistory',
    ]) {
      if (jsonEncode(local[key]) != jsonEncode(merged[key])) {
        return true;
      }
    }
    return false;
  }

  Future<bool> _hasAnyCandidateChannel() async {
    final config = await RemoteLibraryClient.loadAddressConfig();
    if (config.hasAny) return true;
    final upscale = await _collectUpscaleCandidates(
      force: false,
      includeUncheckedLocal: false,
    );
    return upscale.isNotEmpty;
  }

  static String _normalizeBase(String raw) {
    var trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    while (trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    if (!trimmed.contains('://')) {
      trimmed = 'http://$trimmed';
    }
    final uri = Uri.tryParse(trimmed);
    if (uri == null || uri.host.isEmpty) return '';
    return trimmed;
  }

  Future<List<String>> _collectUpscaleCandidates({
    required bool force,
    bool includeUncheckedLocal = true,
  }) async {
    final candidates = <String>[];
    void addCandidate(String raw) {
      final normalized = _normalizeBase(raw);
      if (normalized.isNotEmpty && !candidates.contains(normalized)) {
        candidates.add(normalized);
      }
    }

    try {
      final resolved = await UpscaleService.resolveEndpoint(force: force);
      addCandidate(resolved);
    } catch (_) {}

    final user = UserManager();
    addCandidate(user.readerUpscaleServerLanUrl);
    addCandidate(user.readerUpscaleServerRemoteUrl);
    addCandidate(user.readerUpscaleServerUrl);

    // 仅在手动触发同步时兜底尝试本机 18765；后台静默检测依赖 resolveEndpoint 的存活探测，避免反复报错刷日志。
    if (Platform.isWindows && includeUncheckedLocal) {
      addCandidate(_localUpscaleBase);
    }
    return candidates;
  }

  Future<Map<String, dynamic>> _exchangeViaUpscale(
    String base,
    Map<String, dynamic> state, {
    Duration timeout = const Duration(seconds: 12),
  }) async {
    final uri = Uri.tryParse('$base/sync');
    if (uri == null) {
      throw const FormatException('超分服务地址无效');
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 5)
      ..findProxy = (_) => 'DIRECT';
    try {
      final request = await client.postUrl(uri).timeout(timeout);
      request.headers.contentType = ContentType.json;
      final payload = utf8.encode(jsonEncode(state));
      request.contentLength = payload.length;
      request.add(payload);
      final response = await request.close().timeout(timeout);
      final body = await response
          .transform(const Utf8Decoder(allowMalformed: true))
          .join()
          .timeout(timeout);
      if (response.statusCode != 200) {
        throw HttpException('超分同步接口返回 HTTP ${response.statusCode}', uri: uri);
      }
      final decoded = jsonDecode(body);
      if (decoded is! Map) {
        throw const FormatException('超分同步返回格式不正确');
      }
      return Map<String, dynamic>.from(decoded);
    } finally {
      client.close(force: true);
    }
  }

  Future<bool> syncNow() async => (await syncWithDetails()).ok;

  Future<DeviceSyncResult> syncWithDetails({bool userInitiated = false}) async {
    if (_syncing) {
      return const DeviceSyncResult(ok: false, message: '正在同步中，请稍候');
    }
    final config = await RemoteLibraryClient.loadAddressConfig();
    final upscaleCandidates = await _collectUpscaleCandidates(
      force: userInitiated,
      includeUncheckedLocal: userInitiated,
    );
    if (!config.hasAny && upscaleCandidates.isEmpty) {
      if (Platform.isWindows && LocalLibraryServer().running) {
        return const DeviceSyncResult(
          ok: false,
          message: '电脑书库同步服务已开启，等待手机端连接同步',
        );
      }
      return const DeviceSyncResult(ok: false, message: '未配置电脑书库或超分服务地址');
    }

    _setSyncing(true);
    String? lastError;
    try {
      final local = await collectDeviceSyncState();

      // 优先走「手机本地看电脑漫画」书库接口（8766）。
      if (config.hasAny) {
        try {
          final client = RemoteLibraryClient.auto();
          final merged = await client.exchangeSync(local);
          await applyDeviceSyncState(merged);
          final now = DateTime.now();
          _lastSyncAt = now;
          return DeviceSyncResult(
            ok: true,
            channel: DeviceSyncChannel.remoteLibrary,
            message: '同步完成（通过电脑书库）',
            syncedAt: now,
          );
        } catch (error, stack) {
          lastError = error.toString();
          unawaited(
            AppLogger.instance.recordWarning(
              error,
              stackTrace: stack,
              source: 'device_sync.remote_library',
            ),
          );
        }
      }

      // 回退走「超分服务」接口（18765 / 已配置超分地址）。
      for (final base in upscaleCandidates) {
        try {
          final merged = await _exchangeViaUpscale(base, local);
          final hasDelta = _hasRemoteDelta(local, merged);
          if (hasDelta) {
            await applyDeviceSyncState(merged);
          }
          final now = DateTime.now();
          _lastSyncAt = now;
          final isLocalRelayOnly =
              Platform.isWindows && !config.hasAny && _isLocalUpscaleBase(base);
          return DeviceSyncResult(
            ok: true,
            channel: DeviceSyncChannel.upscaleServer,
            message: (isLocalRelayOnly && !hasDelta)
                ? '已写入本机中转缓存，等待另一端同步'
                : '同步完成（通过超分接口）',
            syncedAt: now,
          );
        } catch (error, stack) {
          lastError = error.toString();
          unawaited(
            AppLogger.instance.recordWarning(
              error,
              stackTrace: stack,
              source: 'device_sync.upscale',
            ),
          );
        }
      }

      if (Platform.isWindows &&
          !config.hasAny &&
          LocalLibraryServer().running) {
        return const DeviceSyncResult(
          ok: false,
          message: '电脑书库已就绪（等待手机端连接）；若要通过超分口同步，请先启动本地超分服务',
        );
      }
      return DeviceSyncResult(
        ok: false,
        message: lastError == null || lastError.isEmpty
            ? '同步失败：无法连接到对端服务'
            : '同步失败：请检查电脑书库或超分服务是否已开启',
      );
    } finally {
      _setSyncing(false);
    }
  }

  /// 电脑端通过 8766 书库接口完成同步后，若本机超分服务正在运行，顺便把最新状态写入超分中转快照。
  Future<void> mirrorToLocalUpscaleIfRunning() async {
    if (!Platform.isWindows) return;
    try {
      final local = await collectDeviceSyncState();
      await _exchangeViaUpscale(
        'http://127.0.0.1:${UpscaleManagerService.serverPort}',
        local,
        timeout: const Duration(seconds: 4),
      );
    } catch (_) {
      // 本机超分服务未启动时静默跳过。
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
    _setSyncing(false);
    _lastSyncAt = null;
  }
}
