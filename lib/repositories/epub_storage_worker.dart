part of 'epub_library.dart';

const _originalName = 'source.epub';
const _recordName = 'book.json';
const _seriesCacheName = 'series_v1.json';
const _maxSeriesCacheBytes = 32 * 1024;
const _indexName = 'index.json';
const _bodyName = 'content.json';
const _maxOriginalBytes = 128 * 1024 * 1024;
const _maxAssetBytes = 24 * 1024 * 1024;
const _maxBodyBytes = 64 * 1024 * 1024;
const _maxIndexBytes = 4 * 1024 * 1024;
const _maxRecordBytes = 32 * 1024;
const _maxLinkedRecordBytes = 128 * 1024;
const _corrupted = EpubException(EpubError.corrupted);
const _tooLarge = EpubException(EpubError.tooLarge);
const _notFound = EpubException(EpubError.notFound);

Future<T> _epubOperation<T>(Future<T> Function() action) async {
  try {
    return await action();
  } on EpubException {
    rethrow;
  } catch (error, stack) {
    _logEpub(error, stack);
    Error.throwWithStackTrace(_classifyEpubError(error), stack);
  }
}

// Wrap exceptions before they leave the worker: archive/XML/IO exceptions may
// include entry names, document snippets, or the user's original file path.
T _workerOperation<T>(T Function() action) {
  try {
    return action();
  } on EpubException {
    rethrow;
  } catch (error, stack) {
    Error.throwWithStackTrace(_classifyEpubError(error), stack);
  }
}

EpubException _classifyEpubError(Object error) => switch (error) {
  PlatformException(code: 'source_too_large') => _tooLarge,
  PlatformException(code: 'source_changed') => const EpubException(
    EpubError.sourceChanged,
  ),
  PlatformException(code: 'source_unavailable') ||
  MissingPluginException() => const EpubException(EpubError.sourceUnavailable),
  PlatformException(code: 'source_delete_denied') => const EpubException(
    EpubError.sourceDeleteDenied,
  ),
  FormatException() ||
  XmlException() ||
  ArchiveException() ||
  RangeError() => _corrupted,
  _ => const EpubException(EpubError.io),
};

String _epubWarningMessage(Object error) =>
    error is EpubException ? error.toString() : 'EPUB: ${error.runtimeType}';

void _logEpub(Object error, StackTrace stack) =>
    _logEpubWarning(_epubWarningMessage(error), stack);

void _logEpubWarning(String message, StackTrace stack) => unawaited(
  AppLogger.instance.recordWarning(
    message,
    stackTrace: stack,
    source: 'epub.library',
  ),
);

Future<void> _discardStage(Directory directory) async {
  try {
    if (await directory.exists()) await directory.delete(recursive: true);
  } on FileSystemException catch (error, stack) {
    // Leave the marked directory unpublished; the next launch can retry.
    _logEpub(error, stack);
  }
}

typedef _EpubWarning = (String, StackTrace);

Future<List<EpubBook>> _runListBooks(String root) async {
  final (books, warnings) = await Isolate.run(
    () => _workerOperation(() => _listBooks(root)),
  );
  _logEpubWarnings(warnings);
  return books;
}

void _logEpubWarnings(List<_EpubWarning> warnings) {
  for (final (message, stack) in warnings) {
    _logEpubWarning(message, stack);
  }
}

(List<EpubBook>, List<_EpubWarning>) _listBooks(String root) {
  final books = <EpubBook>[];
  final warnings = <_EpubWarning>[];
  for (final entity in Directory(root).listSync(followLinks: false)) {
    if (entity is! Directory ||
        !EpubLibrary.isBookId(p.basename(entity.path))) {
      continue;
    }
    try {
      final record = _BookRecord.read(entity.path, verifyOriginal: false);
      books.add(_recoverMetadata(entity.path, record, warnings));
    } on EpubException catch (error, stack) {
      // One missing/damaged book must not hide the rest of the library.
      warnings.add((_epubWarningMessage(error), stack));
    } on FileSystemException catch (error, stack) {
      warnings.add((_epubWarningMessage(error), stack));
    } on FormatException catch (error, stack) {
      warnings.add((_epubWarningMessage(error), stack));
    }
  }
  books.sort((left, right) {
    final byTitle = left.title.compareTo(right.title);
    return byTitle == 0 ? left.id.compareTo(right.id) : byTitle;
  });
  return (books, warnings);
}

bool _usesLink(String root, EpubLink link) {
  for (final entity in Directory(root).listSync(followLinks: false)) {
    if (entity is! Directory ||
        !EpubLibrary.isBookId(p.basename(entity.path))) {
      continue;
    }
    final existing = _BookRecord.read(entity.path, verifyOriginal: false).link;
    if (existing?.kind == link.kind && existing?.token == link.token) {
      return true;
    }
  }
  return false;
}

EpubBook _recoverMetadata(
  String path,
  _BookRecord record,
  List<_EpubWarning> warnings,
) {
  final book = record.book;
  var seriesKnown = record.seriesKnown;
  var dateKnown = record.publicationDateKnown;
  var publisherKnown = record.publisherKnown;
  var descriptionKnown = record.descriptionKnown;
  if (seriesKnown && dateKnown && publisherKnown && descriptionKnown) {
    return book;
  }

  var series = book._series;
  var date = book.publicationDate;
  var publisher = book.publisher;
  var description = book.description;
  final cache = File(p.join(path, _seriesCacheName));
  try {
    if (FileSystemEntity.typeSync(cache.path, followLinks: false) !=
        FileSystemEntityType.notFound) {
      final raw = _readJson(cache, _maxSeriesCacheBytes);
      if (raw case {'v': 1, 'id': final String id} when id == book.id) {
        final seriesData = raw['series'];
        final cachedSeries = _seriesFromJson(seriesData);
        final validSeries =
            raw.containsKey('series') &&
            (seriesData == null || cachedSeries != null);
        if (!seriesKnown && validSeries) {
          series = cachedSeries;
          seriesKnown = true;
        }
        // Older series_v1 files have no date key. An explicit null marks a
        // completed lookup, even if the package provided no usable date.
        final dateData = raw['publicationDate'];
        final cachedDate = _publicationDateFromJson(dateData);
        final validDate = dateData == null || cachedDate != null;
        if (!dateKnown && validDate && raw.containsKey('publicationDate')) {
          date = cachedDate;
          dateKnown = true;
        }
        final publisherData = raw['publisher'];
        final cachedPublisher = _metadataStringFromJson(
          publisherData,
          _maxPublisherLength,
        );
        final validPublisher = publisherData == null || cachedPublisher != null;
        if (!publisherKnown && validPublisher && raw.containsKey('publisher')) {
          publisher = cachedPublisher;
          publisherKnown = true;
        }
        final descriptionData = raw['description'];
        final cachedDescription = _metadataStringFromJson(
          descriptionData,
          _maxDescriptionLength,
        );
        final validDescription =
            descriptionData == null || cachedDescription != null;
        if (!descriptionKnown &&
            validDescription &&
            raw.containsKey('description')) {
          description = cachedDescription;
          descriptionKnown = true;
        }
        if (!validSeries ||
            !validDate ||
            !validPublisher ||
            !validDescription) {
          throw _corrupted;
        }
      } else {
        throw _corrupted;
      }
    }
  } on EpubException catch (error, stack) {
    warnings.add((_epubWarningMessage(error), stack));
  } on FormatException catch (error, stack) {
    warnings.add((_epubWarningMessage(error), stack));
  } on FileSystemException catch (error, stack) {
    warnings.add((_epubWarningMessage(error), stack));
  }

  if (!book.isLinked &&
      (!seriesKnown || !dateKnown || !publisherKnown || !descriptionKnown)) {
    try {
      final metadata = _workerOperation(
        () => _readPackageMetadata(record.original(path)),
      );
      if (!seriesKnown) series = metadata.series;
      if (!dateKnown) date = metadata.publicationDate;
      if (!publisherKnown) publisher = metadata.publisher;
      if (!descriptionKnown) description = metadata.description;
      // Cache successful reads, including absence, without changing the record
      // or source EPUB. Keep known metadata if probing or publication fails.
      _writeMetadataCache(cache, book.id, (
        series: series,
        publicationDate: date,
        publisher: publisher,
        description: description,
      ), warnings);
    } on EpubException catch (error, stack) {
      warnings.add((_epubWarningMessage(error), stack));
    } on FileSystemException catch (error, stack) {
      warnings.add((_epubWarningMessage(error), stack));
    }
  }
  return book._withMetadata((
    series: series,
    publicationDate: date,
    publisher: publisher,
    description: description,
  ));
}

void _writeMetadataCache(
  File cache,
  String id,
  _PackageMetadata metadata,
  List<_EpubWarning> warnings,
) {
  final stage = cache.parent.parent.createTempSync('.series-');
  try {
    final tmp = File(p.join(stage.path, _seriesCacheName));
    _writeJson(tmp, {
      'v': 1,
      'id': id,
      'series': _seriesJson(metadata.series),
      'publicationDate': metadata.publicationDate,
      'publisher': metadata.publisher,
      'description': metadata.description,
    }, _maxSeriesCacheBytes);
    tmp.renameSync(cache.path);
  } finally {
    try {
      stage.deleteSync(recursive: true);
    } on FileSystemException catch (error, stack) {
      warnings.add((_epubWarningMessage(error), stack));
    }
  }
}

Future<EpubBook> _runImport(
  String? input,
  String name,
  String root,
  String stage, {
  EpubLink? link,
}) async {
  final (book, warnings) = await Isolate.run(
    () => _workerOperation(() => _importBook(input, name, root, stage, link)),
  );
  _logEpubWarnings(warnings);
  return book;
}

(EpubBook, List<_EpubWarning>) _importBook(
  String? input,
  String name,
  String root,
  String stage,
  EpubLink? link,
) {
  final original = File(p.join(stage, _originalName));
  final source = input == null ? original : File(input);
  if (FileSystemEntity.typeSync(source.path) != FileSystemEntityType.file) {
    throw _notFound;
  }
  // Parse exactly the snapshot that was hashed. Mobile snapshots have already
  // been staged by the platform; only copies publish source.epub.
  final (digest, length) = _copyAndHash(
    source,
    input == null ? null : original,
  );
  final id = 'epub-$digest';
  final published = p.join(root, id);
  if (FileSystemEntity.typeSync(published, followLinks: false) !=
      FileSystemEntityType.notFound) {
    final record = _BookRecord.read(published);
    final snapshot = _readContent(published, record: record);
    final assets = {
      if (record.cover != null) p.join(published, record.cover!),
      for (final entry in snapshot.entries)
        for (final paragraph in entry.richParagraphs.values)
          if (paragraph.imagePath != null) paragraph.imagePath!,
    };
    for (final asset in assets) {
      if (FileSystemEntity.typeSync(asset, followLinks: false) !=
          FileSystemEntityType.file) {
        throw _corrupted;
      }
    }
    final warnings = <_EpubWarning>[];
    return (_recoverMetadata(published, record, warnings), warnings);
  }

  // Windows cannot rename the directory while source.epub is still open.
  final fileName = _epubFileName(name);
  final book = _parsePackage(original.path, Directory(stage), id, fileName);
  if (link != null) original.deleteSync();
  _writeJson(
    File(p.join(stage, _recordName)),
    {
      'v': link == null ? 1 : 2,
      if (link != null) 'link': link.toJson(),
      'id': id,
      'size': length,
      'title': book.title,
      'author': book.author,
      'fileName': fileName,
      'series': _seriesJson(book.metadata.series),
      'publicationDate': book.metadata.publicationDate,
      'publisher': book.metadata.publisher,
      'description': book.metadata.description,
      if (book.cover != null) 'cover': book.cover,
    },
    link == null ? _maxRecordBytes : _maxLinkedRecordBytes,
  );
  _writeJson(File(p.join(stage, _indexName)), {
    'chapters': [for (final chapter in book.chapters) chapter.title],
    'toc': [for (final item in book.toc) _tocJson(item)],
    'original': EpubOriginalLayout._(book.rightToLeft, book.pages)._toJson(),
  }, _maxIndexBytes);
  _writeJson(File(p.join(stage, _bodyName)), book.body, _maxBodyBytes);
  Directory(stage).renameSync(published);
  return (
    EpubBook(
      id: id,
      title: book.title,
      author: book.author,
      fileName: fileName,
      isLinked: link != null,
    )._withMetadata(book.metadata),
    const [],
  );
}

(Digest, int) _copyAndHash(File source, [File? original]) {
  if (source.lengthSync() > _maxOriginalBytes) throw _tooLarge;
  final reader = source.openSync();
  try {
    final writer = original?.openSync(mode: FileMode.write);
    try {
      final output = _DigestSink();
      final hasher = sha256.startChunkedConversion(output);
      var length = 0;
      while (true) {
        final bytes = reader.readSync(256 * 1024);
        if (bytes.isEmpty) break;
        length += bytes.length;
        if (length > _maxOriginalBytes) throw _tooLarge;
        writer?.writeFromSync(bytes);
        hasher.add(bytes);
      }
      writer?.flushSync();
      hasher.close();
      return (output.value!, length);
    } finally {
      writer?.closeSync();
    }
  } finally {
    reader.closeSync();
  }
}

class _DigestSink implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}

Map<String, Object?>? _seriesJson(_DeclaredSeries? series) => series == null
    ? null
    : {
        'title': series.title,
        'position': series.position,
        'identifier': series.identifier,
      };

_DeclaredSeries? _seriesFromJson(Object? raw) {
  if (raw case {'title': final String title, 'position': final num? position}) {
    final identifier = raw['identifier'];
    if (title.length <= 512 &&
        _elementSeriesTitle(title) != null &&
        (position == null || position.isFinite && position >= 0) &&
        (identifier == null ||
            identifier is String &&
                identifier.isNotEmpty &&
                identifier.length <= 512)) {
      return (
        title: title,
        position: position?.toDouble(),
        identifier: identifier is String ? identifier : null,
      );
    }
  }
  return null;
}

String? _publicationDateFromJson(Object? raw) =>
    raw is String && _normalizePublicationDate(raw) == raw ? raw : null;

String? _metadataStringFromJson(Object? raw, int limit) =>
    raw is String &&
        raw.isNotEmpty &&
        raw.trim() == raw &&
        raw.runes.take(limit + 1).length <= limit
    ? raw
    : null;

class _BookRecord {
  const _BookRecord(
    this.book,
    this.cover,
    this.size, {
    required this.link,
    required this.seriesKnown,
    required this.publicationDateKnown,
    required this.publisherKnown,
    required this.descriptionKnown,
  });

  final EpubBook book;
  final String? cover;
  final int size;
  final EpubLink? link;
  final bool seriesKnown;
  final bool publicationDateKnown;
  final bool publisherKnown;
  final bool descriptionKnown;

  String original(String bookPath) {
    final original = File(p.join(bookPath, _originalName));
    if (FileSystemEntity.typeSync(original.path, followLinks: false) !=
            FileSystemEntityType.file ||
        original.lengthSync() != size) {
      throw _corrupted;
    }
    return original.path;
  }

  static _BookRecord read(String bookPath, {bool verifyOriginal = true}) {
    if (FileSystemEntity.typeSync(bookPath, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw _notFound;
    }
    final file = File(p.join(bookPath, _recordName));
    final raw = _readJson(file, _maxLinkedRecordBytes);
    if (raw
        case {
          'v': final int version,
          'id': final String id,
          'size': final int size,
          'title': final String title,
          'author': final String author,
        }
        when id == p.basename(bookPath) &&
            size > 0 &&
            size <= _maxOriginalBytes) {
      final link = switch (version) {
        1
            when !raw.containsKey('link') &&
                file.lengthSync() <= _maxRecordBytes =>
          null,
        2 => EpubLink.fromJson(raw['link']) ?? (throw _corrupted),
        _ => throw _corrupted,
      };
      final cover = raw['cover'];
      if (cover != null &&
          (cover is! String || !EpubLibrary._isAssetName(cover))) {
        throw _corrupted;
      }
      final name = raw['fileName'];
      final data = raw['series'];
      final series = _seriesFromJson(data);
      final dateData = raw['publicationDate'];
      final publicationDate = _publicationDateFromJson(dateData);
      final publisherData = raw['publisher'];
      final publisher = _metadataStringFromJson(
        publisherData,
        _maxPublisherLength,
      );
      final descriptionData = raw['description'];
      final description = _metadataStringFromJson(
        descriptionData,
        _maxDescriptionLength,
      );
      final record = _BookRecord(
        EpubBook(
          id: id,
          title: title,
          author: author,
          fileName: name is String ? _epubFileName(name) : '',
          isLinked: link != null,
        )._withMetadata((
          series: series,
          publicationDate: publicationDate,
          publisher: publisher,
          description: description,
        )),
        cover is String ? cover : null,
        size,
        link: link,
        seriesKnown:
            raw.containsKey('series') && (data == null || series != null),
        publicationDateKnown:
            raw.containsKey('publicationDate') &&
            (dateData == null || publicationDate != null),
        publisherKnown:
            raw.containsKey('publisher') &&
            (publisherData == null || publisher != null),
        descriptionKnown:
            raw.containsKey('description') &&
            (descriptionData == null || description != null),
      );
      if (verifyOriginal && link == null) record.original(bookPath);
      return record;
    }
    throw _corrupted;
  }
}

Object? _readJson(File file, int limit) {
  if (FileSystemEntity.typeSync(file.path, followLinks: false) !=
      FileSystemEntityType.file) {
    throw _corrupted;
  }
  if (file.lengthSync() > limit) throw _tooLarge;
  return jsonDecode(file.readAsStringSync());
}

void _writeJson(File file, Object data, int limit) {
  final bytes = utf8.encode(jsonEncode(data));
  if (bytes.length > limit) throw _tooLarge;
  file.writeAsBytesSync(bytes, flush: true);
}

Future<Uint8List> _readBoundedFile(File file, int limit) async {
  final reader = await file.open();
  try {
    final length = await reader.length();
    if (length > limit) throw _tooLarge;
    final bytes = await reader.read(length);
    if (bytes.length != length) throw _corrupted;
    return bytes;
  } finally {
    await reader.close();
  }
}

List<Object> _tocJson(NovelReaderTocItem item) => [
  item.title,
  item.target.entryIndex,
  item.target.paragraphIndex,
  item.depth,
];

Future<NovelVolumeDetail> _runReadDetail(String path) =>
    Isolate.run(() => _workerOperation(() => _readDetail(path)));

NovelVolumeDetail _readDetail(String path, {_BookRecord? record}) {
  final book = (record ?? _BookRecord.read(path)).book;
  final index = _readJson(File(p.join(path, _indexName)), _maxIndexBytes);
  if (index case {
    'chapters': final List chapters,
    'toc': final List toc,
  } when chapters.isNotEmpty && chapters.length <= _maxZipEntries) {
    final contents = <NovelContentEntry>[
      for (final chapter in chapters)
        if (chapter is String)
          NovelContentEntry(name: chapter, contentType: 1)
        else
          throw _corrupted,
    ];
    return NovelVolumeDetail(
      book: NovelBook(
        pathWord: book.id,
        uuid: book.id,
        name: book.title,
        authors: [
          if (book.author.isNotEmpty) NovelTag(name: book.author, pathWord: ''),
        ],
      ),
      volume: NovelVolume(
        id: EpubLibrary.volumeId,
        name: book.title,
        bookId: book.id,
        bookPathWord: book.id,
        count: contents.length,
        contents: contents,
      ),
      toc: [
        for (final item in toc)
          if (item
              case [
                final String title,
                final int entry,
                final int paragraph,
                final int depth,
              ]
              when entry >= 0 &&
                  entry < contents.length &&
                  paragraph >= 0 &&
                  depth >= 0)
            NovelReaderTocItem(
              title: title,
              target: NovelReaderTarget(
                entryIndex: entry,
                paragraphIndex: paragraph,
              ),
              depth: depth,
            )
          else
            throw _corrupted,
      ],
    );
  }
  throw _corrupted;
}

NovelVolumeContent _readContent(
  String path, {
  _BookRecord? record,
  EpubOriginalLayout? fixedLayout,
  String? fixedStage,
}) {
  final fixedPath = p.join(path, _fixedContentDirectory);
  final fixedPages = fixedLayout != null && fixedLayout.hasFixedPages
      ? _readFixedPages(fixedStage ?? fixedPath, fixedLayout)
      : const <int, List<Object?>>{};
  final detail = _readDetail(path, record: record);
  final raw = _readJson(File(p.join(path, _bodyName)), _maxBodyBytes);
  if (raw is! List || raw.length != detail.volume.contents.length) {
    throw _corrupted;
  }
  final entries = <NovelReaderEntry>[];
  final sizes = <int>[
    for (final chapter in raw)
      if (chapter is List && chapter.isNotEmpty)
        chapter.length
      else
        throw _corrupted,
  ];
  if (detail.toc!.any(
    (item) => item.target.paragraphIndex >= sizes[item.target.entryIndex],
  )) {
    throw _corrupted;
  }
  for (final (index, originalChapter) in raw.indexed) {
    final fixed = fixedPages[index];
    final chapter = fixed ?? originalChapter;
    if (chapter is! List) throw _corrupted;
    final paragraphs = <String>[];
    final rich = <int, NovelReaderRichParagraph>{};
    for (final (paragraph, data) in chapter.indexed) {
      if (data is String) {
        paragraphs.add(data);
      } else if (data case {'text': final String text}) {
        paragraphs.add(text);
        rich[paragraph] = _readRich(
          fixed == null ? path : fixedPath,
          data,
          text,
          sizes,
        );
        if (fixed != null && rich[paragraph]!.imagePath != null) {
          final image = p.basename(rich[paragraph]!.imagePath!);
          if (FileSystemEntity.typeSync(
                p.join(fixedStage ?? fixedPath, image),
                followLinks: false,
              ) !=
              FileSystemEntityType.file) {
            throw _corrupted;
          }
        }
      } else {
        throw _corrupted;
      }
    }
    entries.add(
      NovelReaderEntry(
        entryIndex: index,
        entry: detail.volume.contents[index],
        paragraphs: paragraphs,
        richParagraphs: rich,
        showTitle: false,
      ),
    );
  }
  return NovelVolumeContent(detail: detail, entries: entries);
}

NovelReaderRichParagraph _readRich(
  String path,
  Map data,
  String text,
  List<int> sizes,
) {
  final image = data['image'];
  final alt = data['alt'];
  final ratio = data['ratio'];
  final runs = data['runs'];
  if (image != null &&
      (image is! String ||
          !EpubLibrary._isAssetName(image) ||
          text.isNotEmpty)) {
    throw _corrupted;
  }
  final decodedRuns = <NovelReaderTextRun>[];
  var lastEnd = 0;
  if (runs is List) {
    for (final data in runs) {
      if (data
          case [
            final int start,
            final int end,
            final bool bold,
            final bool italic,
            final int? entry,
            final int? paragraph,
          ]
          when start >= lastEnd &&
              end > start &&
              end <= text.length &&
              (entry == null && paragraph == null ||
                  entry != null &&
                      paragraph != null &&
                      entry >= 0 &&
                      entry < sizes.length &&
                      paragraph >= 0 &&
                      paragraph < sizes[entry])) {
        decodedRuns.add(
          NovelReaderTextRun(
            start: start,
            end: end,
            bold: bold,
            italic: italic,
            target: entry == null
                ? null
                : NovelReaderTarget(
                    entryIndex: entry,
                    paragraphIndex: paragraph!,
                  ),
          ),
        );
        lastEnd = end;
      } else {
        throw _corrupted;
      }
    }
  }
  return NovelReaderRichParagraph(
    heading: data['heading'] == true,
    imagePath: image is String ? p.join(path, image) : null,
    imageAlt: alt is String ? alt : '',
    imageAspectRatio: ratio is num && ratio.isFinite && ratio > 0
        ? ratio.toDouble()
        : null,
    runs: decodedRuns,
  );
}
