import 'package:flutter/foundation.dart';

import 'builtin/copy_manga_source.dart';
import 'builtin/hot_manga_source.dart';
import 'builtin/jm_manga_source.dart';
import 'manga_source.dart';

/// 漫画源注册表：内置源在启动时注册，自定义源可在运行时动态注册。
class SourceRegistry extends ChangeNotifier {
  SourceRegistry({
    Iterable<MangaSource> initialSources = const <MangaSource>[],
  }) {
    for (final source in initialSources) {
      _sources[source.id] = source;
    }
  }

  /// 应用级默认注册表：内置热辣、拷贝与 JMComic，自定义源后续通过 [register] 加入。
  static final SourceRegistry instance = SourceRegistry(
    initialSources: const <MangaSource>[
      HotMangaSource(),
      CopyMangaSource(),
      JmMangaSource(),
    ],
  );

  static final RegExp _validId = RegExp(r'^[a-z0-9][a-z0-9_-]{0,48}$');
  static const Set<String> builtInIds = <String>{
    HotMangaSource.sourceId,
    CopyMangaSource.sourceId,
    JmMangaSource.sourceId,
  };

  final Map<String, MangaSource> _sources = <String, MangaSource>{};

  List<MangaSource> get all => List<MangaSource>.unmodifiable(_sources.values);
  List<String> get ids => List<String>.unmodifiable(_sources.keys);
  Set<String> get builtIns => Set<String>.unmodifiable(builtInIds);

  List<MangaSource> get customSources => _sources.values
      .where((source) => !builtInIds.contains(source.id))
      .toList(growable: false);

  MangaSource? find(String id) => _sources[id];

  MangaSource require(String id) {
    final source = _sources[id];
    if (source == null) {
      throw ArgumentError.value(id, 'id', '未知漫画源');
    }
    return source;
  }

  bool contains(String id) => _sources.containsKey(id);

  /// 按图片 URL 的域名匹配源配置；匹配不到返回 null。
  ///
  /// [preferredSourceId] 优先返回指定源（如果存在），用于已知章节所属源的场景。
  SourceRequestProfile? imageProfileForUrl(
    String url, {
    String? preferredSourceId,
  }) {
    if (preferredSourceId != null) {
      final preferred = _sources[preferredSourceId];
      if (preferred != null) return preferred.requestProfile;
    }
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    if (host.isEmpty) return null;
    for (final source in _sources.values) {
      final profile = source.requestProfile;
      final hosts = profile.imageHosts.isNotEmpty
          ? profile.imageHosts
          : profile.apiHosts;
      for (final suffix in hosts) {
        final normalized = suffix.toLowerCase();
        if (host == normalized || host.endsWith('.$normalized')) {
          return profile;
        }
      }
    }
    return null;
  }

  /// 注册新源。ID 已存在且 [replace] 为 false 时返回 false。
  bool register(MangaSource source, {bool replace = false}) {
    final id = source.id;
    if (!_validId.hasMatch(id)) {
      throw ArgumentError.value(id, 'source.id', '源 ID 只能包含小写字母、数字、_ 和 -');
    }
    final exists = _sources.containsKey(id);
    if (exists && !replace) return false;
    if (exists && builtInIds.contains(id) && replace) {
      throw ArgumentError.value(id, 'source.id', '不能替换内置源');
    }
    _sources[id] = source;
    notifyListeners();
    return true;
  }

  bool unregister(String id) {
    if (builtInIds.contains(id)) return false;
    final removed = _sources.remove(id) != null;
    if (removed) notifyListeners();
    return removed;
  }

  void removeAllCustomSources() {
    final before = _sources.length;
    _sources.removeWhere((id, _) => !builtInIds.contains(id));
    if (_sources.length != before) notifyListeners();
  }
}
