import 'package:flutter/foundation.dart';

/// 源无关的漫画摘要模型，供自定义源和后续前端使用。
@immutable
class SourceComic {
  const SourceComic({
    required this.sourceId,
    required this.id,
    required this.title,
    this.coverUrl = '',
    this.authors = const <String>[],
    this.description = '',
    this.latestChapterName = '',
  });

  final String sourceId;
  final String id;
  final String title;
  final String coverUrl;
  final List<String> authors;
  final String description;
  final String latestChapterName;
}

/// 源无关的分页结果。
@immutable
class SourcePage<T> {
  const SourcePage({required this.items, required this.total});

  final List<T> items;
  final int total;

  bool get hasMore => items.length < total;
}

/// 源无关的章节摘要。
@immutable
class SourceChapter {
  const SourceChapter({
    required this.id,
    required this.name,
    required this.index,
  });

  final String id;
  final String name;
  final int index;
}

/// 章节图片列表。
@immutable
class SourceChapterPages {
  const SourceChapterPages({
    required this.comicId,
    required this.chapterId,
    required this.pages,
  });

  final String comicId;
  final String chapterId;
  final List<String> pages;
}
