import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:go_router/go_router.dart';
import 'package:material3_expressive_loading_indicator/material3_expressive_loading_indicator.dart';
import 'package:path/path.dart' as p;

import '../l10n/app_localizations.dart';
import '../models/comic.dart' as comic_model;
import '../models/comic.dart' hide Theme;
import '../models/reader_settings.dart';
import '../routing/app_router.dart';
import '../theme/app_icon_sizes.dart';
import '../theme/app_radius.dart';
import '../theme/app_shadows.dart';
import '../theme/app_spacing.dart';
import '../utils/adaptive_motion.dart';
import '../utils/app_logger.dart';
import '../utils/comic_archive_source.dart';
import '../utils/comic_folder_importer.dart';
import '../utils/comic_folder_scanner.dart';
import '../utils/comic_folder_store.dart';
import '../utils/comic_zip_importer.dart';
import '../utils/cover_brightness_filter.dart';
import '../utils/download_manager.dart';
import '../utils/network_error.dart';
import '../utils/reading_history.dart';
import '../utils/time_format.dart';
import '../utils/toast.dart';
import '../widgets/chapter_list_action_style.dart';
import '../widgets/comic_info_chips.dart';
import '../widgets/local_content_list_page.dart';
import 'comic_detail_page.dart'
    show comicDetailUsesTwoPane, comicDetailInfoPaneWidth, chapterTileExtent;

class LocalComicsPage extends StatefulWidget {
  final bool embedded;
  final bool asSliver;
  final Widget? trailingAction;
  final DownloadManager? downloads;

  const LocalComicsPage({
    super.key,
    this.embedded = false,
    this.asSliver = false,
    this.trailingAction,
    this.downloads,
  }) : assert(!asSliver || embedded);

  @override
  State<LocalComicsPage> createState() => _LocalComicsPageState();
}

class _LocalComicsPageState extends State<LocalComicsPage> {
  late final _downloads = widget.downloads ?? DownloadManager();
  late final _folderStore = ComicFolderStore();
  final Set<String> _refreshingGroups = {};

  @override
  void initState() {
    super.initState();
    _folderStore.addListener(_handleFoldersChanged);
    unawaited(
      _folderStore.init().then((_) {
        if (mounted) setState(() {});
      }),
    );
  }

  @override
  void dispose() {
    _folderStore.removeListener(_handleFoldersChanged);
    super.dispose();
  }

  void _handleFoldersChanged() {
    if (mounted) setState(() {});
  }

  String _folderErrorText(Object error, AppLocalizations l10n) {
    if (error is ComicFolderScanException) {
      return error.code == 'no_zips'
          ? l10n.comicFolderNoZips
          : l10n.comicFolderNotFound;
    }
    if (error is ComicZipException) {
      return switch (error.code) {
        'empty' => l10n.comicZipEmpty,
        'too_large' => l10n.comicZipTooLarge,
        'io' => l10n.comicZipIoError,
        _ => l10n.comicZipCorrupted,
      };
    }
    return error.toString();
  }

  bool _isSameOrInsidePath(String path, String parent) {
    final pathKey = comicFolderKey(path);
    final parentKey = comicFolderKey(parent);
    if (pathKey == parentKey) return true;
    final prefix = parentKey.endsWith(p.separator)
        ? parentKey
        : '$parentKey${p.separator}';
    return pathKey.startsWith(prefix);
  }

  String? _comicSourceFilePath(ComicLocalContentEntry item) {
    final info = item.info;
    final cover = info.coverPath;
    if (cover != null && cover.isNotEmpty) {
      final decoded = ComicArchiveSource.decode(cover);
      if (decoded != null) return decoded.zipPath;
      final localFile = ComicFileSource.decode(cover);
      if (localFile != null) return localFile;
    }
    final sourceFolder = info.sourceFolder;
    if (sourceFolder != null && sourceFolder.isNotEmpty) return sourceFolder;
    final importRoot = info.importRoot;
    if (importRoot != null && importRoot.isNotEmpty) return importRoot;
    return null;
  }

  List<LocalContentGroup> _buildGroups(List<LocalContentEntry> items) {
    final registered = <String>[];
    for (final folder in _folderStore.folders) {
      final normalized = normalizeComicFolderPath(folder.path);
      if (!registered.any(
        (existing) => comicFolderKey(existing) == comicFolderKey(normalized),
      )) {
        registered.add(normalized);
      }
    }
    // 只保留最外层导入文件夹，避免已导入文件夹的子文件夹单独成为分组。
    final topRegistered = <String>[];
    for (final folder in registered) {
      final isNested = registered.any(
        (other) =>
            comicFolderKey(other) != comicFolderKey(folder) &&
            _isSameOrInsidePath(folder, other),
      );
      if (!isNested) topRegistered.add(folder);
    }

    final candidateByPathWord = <String, String>{};
    for (final item in items) {
      if (item is! ComicLocalContentEntry) continue;
      final filePath = _comicSourceFilePath(item);
      String? matchedFolder;
      if (filePath != null && filePath.isNotEmpty) {
        for (final folder in topRegistered) {
          if (!_isSameOrInsidePath(filePath, folder)) continue;
          if (matchedFolder == null ||
              comicFolderKey(folder).length >
                  comicFolderKey(matchedFolder).length) {
            matchedFolder = folder;
          }
        }
      }
      if (matchedFolder != null) {
        candidateByPathWord[item.pathWord] = matchedFolder;
        continue;
      }
      final resolved = resolveComicImportRoot(item.info);
      if (resolved != null && resolved.isNotEmpty) {
        candidateByPathWord[item.pathWord] = resolved;
      }
    }

    final allRoots = <String>[];
    void addRoot(String root) {
      final key = comicFolderKey(root);
      if (allRoots.any((existing) => comicFolderKey(existing) == key)) return;
      allRoots.add(root);
    }

    for (final folder in topRegistered) {
      addRoot(folder);
    }
    for (final root in candidateByPathWord.values) {
      addRoot(root);
    }

    // 把子文件夹路径合并到最外层文件夹，只有导入的顶层文件夹作为分组。
    final topRoots = <String>[];
    for (final root in allRoots) {
      final isNested = allRoots.any(
        (other) =>
            comicFolderKey(other) != comicFolderKey(root) &&
            _isSameOrInsidePath(root, other),
      );
      if (!isNested) topRoots.add(root);
    }

    final rootByPathWord = <String, String>{};
    for (final entry in candidateByPathWord.entries) {
      final root = entry.value;
      String? matched;
      for (final top in topRoots) {
        if (_isSameOrInsidePath(root, top)) {
          matched = top;
          break;
        }
      }
      if (matched != null) rootByPathWord[entry.key] = matched;
    }

    final groups = <LocalContentGroup>[];
    final used = <String>{};
    for (final root in topRoots) {
      final members = <LocalContentEntry>[];
      for (final item in items) {
        if (rootByPathWord[item.pathWord] == root) members.add(item);
      }
      used.addAll(members.map((item) => item.pathWord));
      groups.add(
        LocalContentGroup(
          key: root,
          title: p.basename(root),
          canRefresh: true,
          items: members,
        ),
      );
    }
    final others = items
        .where((item) => !used.contains(item.pathWord))
        .toList();
    if (others.isNotEmpty) {
      groups.add(LocalContentGroup(key: '', items: others));
    }
    return groups;
  }

  Future<void> _deleteFolder(String rootPath) async {
    if (_refreshingGroups.contains(rootPath)) return;
    final l10n = AppLocalizations.of(context)!;
    final folderName = p.basename(rootPath);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.comicFolderDeleteTitle),
        content: Text(l10n.comicFolderDeleteConfirm(folderName)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l10n.cancelButton),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.deleteButton),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _refreshingGroups.add(rootPath));
    try {
      await ComicFolderImporter(_downloads).deleteFolderComics(rootPath);
      await _folderStore.removeFolder(rootPath);
      if (mounted) {
        showToast(
          context,
          AppLocalizations.of(context)!.comicFolderDeleteSuccess(folderName),
        );
      }
    } catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'local_comics.delete_folder',
        ),
      );
      if (mounted) {
        showToast(
          context,
          AppLocalizations.of(
            context,
          )!.comicFolderImportFailed(_folderErrorText(error, l10n)),
          isError: true,
        );
      }
    } finally {
      if (mounted) {
        setState(() => _refreshingGroups.remove(rootPath));
      } else {
        _refreshingGroups.remove(rootPath);
      }
    }
  }

  Future<void> _refreshFolder(String rootPath) async {
    if (_refreshingGroups.contains(rootPath)) return;
    final l10n = AppLocalizations.of(context)!;
    setState(() => _refreshingGroups.add(rootPath));
    try {
      final outcome = await ComicFolderImporter(
        _downloads,
      ).syncFolder(rootPath, allowEmpty: true);
      await _folderStore.addFolder(rootPath);
      if (!mounted) return;
      if (outcome.failures.isNotEmpty) {
        final currentL10n = AppLocalizations.of(context)!;
        await showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            scrollable: true,
            title: Text(
              currentL10n.comicFolderImportPartial(
                outcome.total,
                outcome.failures.length,
              ),
            ),
            content: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final failure in outcome.failures)
                  Padding(
                    padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                    child: Text(
                      '${failure.title}\n'
                      '${_folderErrorText(failure.error, currentL10n)}',
                    ),
                  ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(currentL10n.closeButton),
              ),
            ],
          ),
        );
      } else if (mounted) {
        showToast(
          context,
          AppLocalizations.of(
            context,
          )!.comicFolderRefreshSuccess(outcome.imported),
        );
      }
    } catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'local_comics.refresh_folder',
        ),
      );
      if (mounted) {
        showToast(
          context,
          AppLocalizations.of(
            context,
          )!.comicFolderImportFailed(_folderErrorText(error, l10n)),
          isError: true,
        );
      }
    } finally {
      if (mounted) {
        setState(() => _refreshingGroups.remove(rootPath));
      } else {
        _refreshingGroups.remove(rootPath);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return LocalContentListPage(
      embedded: widget.embedded,
      asSliver: widget.asSliver,
      trailingAction: widget.trailingAction,
      title: l10n.localComicsTitle,
      emptyTitle: l10n.noLocalComicsTitle,
      emptySubtitle: l10n.noLocalComicsSubtitle,
      downloadFolderName: 'comic_downloads',
      downloadFolderPath: () => _downloads.rootPath,
      deleteDialogTitle: l10n.deleteLocalComicsTitle,
      deleteDialogContent: l10n.deleteLocalComicsContent,
      deleteToastPrefix: l10n.deleteToastPrefix,
      deleteToastSuffix: l10n.deleteToastSuffixComic,
      heroTagPrefix: 'local_comics',
      gridAspectRatio: 0.58,
      unitLabel: l10n.chapterUnit,
      downloadManager: _downloads,
      initDownloads: _downloads.init,
      getLocalItems: () => _downloads
          .localComics()
          .where(
            (entry) =>
                !RemoteComicSource.isRemotePathWord(entry.info.comic.pathWord),
          )
          .map(
            (entry) => ComicLocalContentEntry(
              entry,
              importedLabel: l10n.localZipComicSubtitle,
            ),
          )
          .toList(),
      deleteLocalItems: (pathWords) => _downloads.deleteLocalComics(pathWords),
      onOpenDetail: (context, pathWord) => context.pushNamed(
        AppRoutes.localComicDetail,
        pathParameters: {'pathWord': pathWord},
      ),
      buildGroups: _buildGroups,
      onRefreshGroup: _refreshFolder,
      onDeleteGroup: _deleteFolder,
      refreshingGroupKeys: _refreshingGroups,
    );
  }
}

class LocalComicDetailPage extends StatefulWidget {
  final String pathWord;
  final DownloadManager? downloads;

  const LocalComicDetailPage({
    super.key,
    required this.pathWord,
    this.downloads,
  });

  @override
  State<LocalComicDetailPage> createState() => _LocalComicDetailPageState();
}

class _LocalComicDetailPageState extends State<LocalComicDetailPage> {
  static const _continueReadingNameMaxLength = 10;
  static const _nextChapterNameMaxLength = 10;
  static const _locateBottomPadding = 80.0;

  late final _downloads = widget.downloads ?? DownloadManager();
  final _readerSettings = ReaderSettings();
  final _chapterGridKey = GlobalKey();
  final Set<String> _selectedChapterIds = {};
  bool _selectionMode = false;
  bool _reversed = false;
  bool _didPopAfterDeletion = false;
  bool _briefExpanded = false;
  bool _savingAutoLocate = false;
  String? _selectedGroup;
  String? _historyGroup;
  int _locateRequest = 0;
  String? _locateHighlightedId;
  Timer? _locateHighlightTimer;
  String? _lastBrowseId;
  String? _lastBrowseName;
  int _lastBrowsePage = 1;
  int _lastBrowseTotalPage = 0;
  Set<String> _readChapterUuids = const <String>{};

  @override
  void initState() {
    super.initState();
    _downloads.addListener(_handleChanged);
  }

  @override
  void dispose() {
    _locateHighlightTimer?.cancel();
    _downloads.removeListener(_handleChanged);
    super.dispose();
  }

  void _handleChanged() {
    if (!mounted) return;
    final info = _downloads.getLocalComicInfo(widget.pathWord);
    if (info == null ||
        _downloads.downloadedChapters(widget.pathWord).isEmpty) {
      if (_didPopAfterDeletion) return;
      _didPopAfterDeletion = true;
      Navigator.pop(context);
      return;
    }
    final validIds = _downloads
        .downloadedChapters(widget.pathWord)
        .map((item) => item.chapterUuid)
        .toSet();
    _selectedChapterIds.removeWhere((id) => !validIds.contains(id));
    if (_selectedChapterIds.isEmpty) {
      _selectionMode = false;
    }
    setState(() {});
  }

  Future<void> _loadHistory({
    String? group,
    bool locateAfterLoad = false,
  }) async {
    final targetGroup = group ?? _selectedGroup ?? ReadingHistory.defaultGroup;
    final record = await ReadingHistory.get(
      widget.pathWord,
      group: targetGroup,
    );
    if (!mounted || targetGroup != _selectedGroup) return;
    setState(() {
      _lastBrowseId = record?.chapterUuid;
      _lastBrowseName = record?.chapterName;
      _lastBrowsePage = record?.page ?? 1;
      _lastBrowseTotalPage = record?.totalPage ?? 0;
      _readChapterUuids = <String>{...?record?.readChapterUuids};
    });
    if (locateAfterLoad) _scheduleLastReadLocation();
  }

  void _reloadHistoryAfterReading() {
    unawaited(
      _loadHistory(
        group: _selectedGroup,
        locateAfterLoad: _readerSettings.autoLocateLastReadChapter,
      ),
    );
  }

  void _selectGroup(String group) {
    if (group == _selectedGroup) return;
    _locateRequest++;
    _locateHighlightTimer?.cancel();
    setState(() {
      _selectedGroup = group;
      _historyGroup = group;
      _lastBrowseId = null;
      _lastBrowseName = null;
      _lastBrowsePage = 1;
      _lastBrowseTotalPage = 0;
      _readChapterUuids = const <String>{};
      _locateHighlightedId = null;
    });
    unawaited(
      _loadHistory(
        group: group,
        locateAfterLoad: _readerSettings.autoLocateLastReadChapter,
      ),
    );
  }

  DownloadedChapterSummary? _chapterByUuid(String id) {
    for (final entry in _downloads.downloadedChaptersGrouped(widget.pathWord)) {
      if (entry.group != _selectedGroup) continue;
      for (final chapter in entry.chapters) {
        if (chapter.chapterUuid == id) return chapter;
      }
    }
    return null;
  }

  Future<void> _toggleAutoLocate() async {
    if (_savingAutoLocate) return;
    final enabled = !_readerSettings.autoLocateLastReadChapter;
    setState(() => _savingAutoLocate = true);
    try {
      await _readerSettings.setAutoLocateLastReadChapter(enabled);
      if (!mounted) return;
      if (enabled) {
        _scheduleLastReadLocation();
      } else {
        _locateRequest++;
        _locateHighlightTimer?.cancel();
        if (_locateHighlightedId != null) {
          setState(() => _locateHighlightedId = null);
        }
      }
    } catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'local_comic.auto_locate',
        ),
      );
      if (!mounted) return;
      showToast(
        context,
        NetworkError.message(error, l10n: AppLocalizations.of(context)),
        isError: true,
      );
    } finally {
      if (mounted) setState(() => _savingAutoLocate = false);
    }
  }

  void _scheduleLastReadLocation() {
    final id = _lastBrowseId;
    if (id == null ||
        !_readerSettings.autoLocateLastReadChapter ||
        _selectionMode ||
        _chapterByUuid(id) == null) {
      return;
    }
    final request = ++_locateRequest;
    final group = _selectedGroup;
    bool isCurrent() =>
        mounted &&
        request == _locateRequest &&
        _readerSettings.autoLocateLastReadChapter &&
        _lastBrowseId == id &&
        _selectedGroup == group &&
        !_selectionMode &&
        (ModalRoute.of(context)?.isCurrent ?? true);

    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) {
      if (!isCurrent()) return;
      // 下一帧再定位，等网格与底栏完成布局，避免目标卡片高度未定。
      binding.addPostFrameCallback((_) {
        if (isCurrent()) unawaited(_locateLastReadChapter(id, isCurrent));
      });
      binding.scheduleFrame();
    });
  }

  Future<void> _locateLastReadChapter(
    String id,
    bool Function() isCurrent,
  ) async {
    final gridContext = _chapterGridKey.currentContext;
    final grid = gridContext?.findRenderObject();
    if (gridContext == null || grid is! RenderSliverGrid || !grid.attached) {
      return;
    }
    final position = Scrollable.maybeOf(
      gridContext,
      axis: Axis.vertical,
    )?.position;
    if (position == null || !position.hasContentDimensions) return;

    final reversed = _reversed;
    final group = _selectedGroup;
    final chapters = _downloads
        .downloadedChaptersGrouped(widget.pathWord)
        .where((entry) => entry.group == group)
        .expand((entry) => entry.chapters)
        .toList(growable: false);
    final displayChapters = reversed
        ? chapters.reversed.toList(growable: false)
        : chapters;
    final index = displayChapters.indexWhere(
      (chapter) => chapter.chapterUuid == id,
    );
    if (index < 0) return;
    // 使用网格实际布局计算目标行，不要求离屏卡片已构建。
    final tile = grid.gridDelegate
        .getLayout(grid.constraints)
        .getGeometryForChildIndex(index);
    final gridStart = RenderAbstractViewport.of(
      grid,
    ).getOffsetToReveal(grid, 0).offset;
    final visibleExtent = (position.viewportDimension - _locateBottomPadding)
        .clamp(0.0, position.viewportDimension);
    final top = gridStart + tile.scrollOffset;
    final bottom = top + tile.mainAxisExtent;
    final current = position.pixels;
    if (top < current || bottom > current + visibleExtent) {
      final inset = ((visibleExtent - tile.mainAxisExtent) / 2).clamp(
        0.0,
        position.viewportDimension,
      );
      final offset = (top - inset).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      );
      final duration = adaptiveDuration(
        context,
        const Duration(milliseconds: 240),
      );
      if (duration == Duration.zero) {
        position.jumpTo(offset);
      } else {
        await position.animateTo(
          offset,
          duration: duration,
          curve: Curves.easeOutCubic,
        );
      }
      // 手势打断滚动、切换分组或排序时，不在旧位置高亮。
      if (!gridContext.mounted ||
          !isCurrent() ||
          _reversed != reversed ||
          !identical(_chapterGridKey.currentContext, gridContext) ||
          (position.pixels - offset).abs() > 1) {
        return;
      }
    }

    _locateHighlightTimer?.cancel();
    setState(() => _locateHighlightedId = id);
    _locateHighlightTimer = Timer(const Duration(milliseconds: 1500), () {
      if (mounted) setState(() => _locateHighlightedId = null);
    });
  }

  bool get _isLastBrowseComplete {
    if (_lastBrowseTotalPage <= 0) return false;
    final unreadThreshold = _lastBrowseTotalPage <= 1
        ? 1
        : _lastBrowseTotalPage - 1;
    return _lastBrowsePage >= unreadThreshold;
  }

  String _continueReadingLabel() {
    final name = _truncateContinueReadingName(_lastBrowseName ?? '');
    if (_lastBrowseTotalPage > 1) {
      return name.isEmpty
          ? '$_lastBrowsePage/$_lastBrowseTotalPage'
          : '$name · $_lastBrowsePage/$_lastBrowseTotalPage';
    }
    return name;
  }

  String _truncateContinueReadingName(String name) =>
      _truncateChapterName(name, maxLength: _continueReadingNameMaxLength);

  String _truncateNextChapterName(String name) =>
      _truncateChapterName(name, maxLength: _nextChapterNameMaxLength);

  String _truncateChapterName(String name, {required int maxLength}) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return '';
    final chars = trimmed.characters;
    if (chars.length <= maxLength) return trimmed;
    return '${chars.take(maxLength).toString()}...';
  }

  /// 在已下载章节中查找当前章节的下一章，未找到返回 null
  DownloadedChapterSummary? _findNextDownloadedChapter(
    List<DownloadedChapterSummary> chapters,
  ) {
    if (_lastBrowseId == null) return null;
    final index = chapters.indexWhere(
      (item) => item.chapterUuid == _lastBrowseId,
    );
    if (index < 0 || index + 1 >= chapters.length) return null;
    return chapters[index + 1];
  }

  /// 将 group key 映射为显示名（默认分组显示「本地」，其余优先取漫画分组表）。
  String _groupDisplayName(Comic comic, String group) {
    if (group == ReadingHistory.defaultGroup) {
      return AppLocalizations.of(context)!.historyModeLocal;
    }
    final named = comic.groups?[group]?.name;
    if (named != null && named.trim().isNotEmpty) return named;
    return group;
  }

  void _openAuthorWorks(comic_model.Author author) {
    final authorPathWord = author.pathWord.trim();
    if (authorPathWord.isEmpty) {
      showToast(
        context,
        AppLocalizations.of(context)!.comicDetailAuthorUnavailable,
        isError: true,
      );
      return;
    }

    final authorName = author.name.trim().isEmpty
        ? authorPathWord
        : author.name.trim();
    context.pushNamed(
      AppRoutes.ranking,
      extra: RankingExtra(
        authorPathWord: authorPathWord,
        authorName: authorName,
      ),
    );
  }

  void _openThemeWorks(comic_model.Theme theme) {
    final themePathWord = theme.pathWord.trim();
    if (themePathWord.isEmpty) {
      showToast(
        context,
        AppLocalizations.of(context)!.comicDetailThemeUnavailable,
        isError: true,
      );
      return;
    }

    final themeName = theme.name.trim().isEmpty
        ? themePathWord
        : theme.name.trim();
    context.pushNamed(
      AppRoutes.ranking,
      extra: RankingExtra(themePathWord: themePathWord, themeName: themeName),
    );
  }

  Widget _buildGroupSegments(
    Comic comic,
    List<({String group, List<DownloadedChapterSummary> chapters})> grouped,
    ColorScheme cs, {
    bool expanded = false,
  }) {
    return SegmentedButton<String>(
      key: const ValueKey('local-comic-group'),
      showSelectedIcon: false,
      expandedInsets: expanded ? EdgeInsets.zero : null,
      segments: grouped
          .map(
            (e) => ButtonSegment(
              value: e.group,
              label: Text(
                '${_groupDisplayName(comic, e.group)}(${e.chapters.length})',
                style: const TextStyle(fontSize: 13),
              ),
            ),
          )
          .toList(),
      selected: {_selectedGroup!},
      onSelectionChanged: (v) => _selectGroup(v.first),
      style: ButtonStyle(
        visualDensity: VisualDensity.compact,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        side: WidgetStatePropertyAll(
          BorderSide(color: controlOutlineColor(cs)),
        ),
      ),
    );
  }

  Widget _buildChapterListActions(ColorScheme cs) => Padding(
    padding: const EdgeInsets.only(left: AppSpacing.sm),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [_buildSortButton(cs), _buildAutoLocateButton(cs)],
    ),
  );

  Widget _buildSortButton(ColorScheme cs) {
    final l10n = AppLocalizations.of(context)!;
    return FilledButton.tonal(
      key: const ValueKey('local-comic-sort'),
      onPressed: () => setState(() => _reversed = !_reversed),
      style: chapterListActionStyle(cs),
      child: Tooltip(
        message: _reversed ? l10n.sortReverse : l10n.sortNormal,
        child: Icon(
          _reversed ? Icons.arrow_downward : Icons.arrow_upward,
          size: AppIconSize.lg,
        ),
      ),
    );
  }

  Widget _buildAutoLocateButton(ColorScheme cs) => ListenableBuilder(
    listenable: _readerSettings,
    builder: (context, _) {
      final l10n = AppLocalizations.of(context)!;
      final enabled = _readerSettings.autoLocateLastReadChapter;
      return Tooltip(
        message: enabled
            ? l10n.comicDetailDisableAutoLocate
            : l10n.comicDetailEnableAutoLocate,
        child: Semantics(
          toggled: enabled,
          child: FilledButton.tonal(
            key: const ValueKey('local-comic-locate'),
            onPressed: _savingAutoLocate ? null : _toggleAutoLocate,
            style: chapterListActionStyle(cs, active: enabled),
            child: Icon(
              enabled ? Icons.my_location : Icons.location_searching,
              size: AppIconSize.lg,
            ),
          ),
        ),
      );
    },
  );

  /// 渲染当前选中分组的章节网格。
  Widget _buildSelectedGroupChapterSliver(
    List<DownloadedChapterSummary> groupChapters,
    Comic comic,
    ColorScheme cs,
    TextTheme tt,
  ) {
    final displayChapters = _reversed
        ? groupChapters.reversed.toList()
        : groupChapters;
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      sliver: SliverGrid(
        key: _chapterGridKey,
        delegate: SliverChildBuilderDelegate((_, index) {
          final chapter = displayChapters[index];
          final selected = _selectedChapterIds.contains(chapter.chapterUuid);
          final isLastRead = _lastBrowseId == chapter.chapterUuid;
          final isRead = _readChapterUuids.contains(chapter.chapterUuid);
          return _LocalChapterCard(
            summary: chapter,
            selected: selected,
            isLastRead: isLastRead,
            isLocateHighlighted:
                isLastRead && _locateHighlightedId == chapter.chapterUuid,
            isRead: isRead,
            selectionMode: _selectionMode,
            onRetry: () => _retryChapter(chapter.chapterUuid),
            onTap: () {
              if (_selectionMode) {
                setState(() {
                  if (selected) {
                    _selectedChapterIds.remove(chapter.chapterUuid);
                  } else {
                    _selectedChapterIds.add(chapter.chapterUuid);
                  }
                  if (_selectedChapterIds.isEmpty) {
                    _selectionMode = false;
                  }
                });
                return;
              }
              context
                  .pushNamed(
                    AppRoutes.reader,
                    pathParameters: {
                      'pathWord': widget.pathWord,
                      'chapterUuid': chapter.chapterUuid,
                    },
                    extra: ReaderExtra(
                      comicName: comic.name,
                      group: _selectedGroup,
                      chapterName: chapter.chapterName,
                    ),
                  )
                  .then((_) => _reloadHistoryAfterReading());
            },
            onLongPress: () => setState(() {
              _selectionMode = true;
              _selectedChapterIds.add(chapter.chapterUuid);
            }),
          );
        }, childCount: displayChapters.length),
        gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 120,
          mainAxisExtent: chapterTileExtent(
            MediaQuery.textScalerOf(context).scale(1),
          ),
          mainAxisSpacing: 6,
          crossAxisSpacing: 6,
        ),
      ),
    );
  }

  Future<void> _deleteSelected() async {
    if (_selectedChapterIds.isEmpty) return;
    final count = _selectedChapterIds.length;
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.deleteLocalChaptersTitle),
        content: Text(l10n.deleteChaptersConfirm(count)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l10n.cancelButton),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.deleteButton),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    await _downloads.deleteChapters(widget.pathWord, _selectedChapterIds);
    if (!mounted) return;
    showToast(context, l10n.deletedChaptersCount(count));
    final remain = _downloads.downloadedChapters(widget.pathWord);
    if (remain.isEmpty) {
      return;
    }
    setState(() {
      _selectedChapterIds.clear();
      _selectionMode = false;
    });
  }

  Future<void> _retryChapter(String chapterUuid) async {
    final l10n = AppLocalizations.of(context)!;
    final queued = await _downloads.retryChapter(widget.pathWord, chapterUuid);
    if (!mounted) return;
    if (queued) showToast(context, l10n.retryButton);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final info = _downloads.getLocalComicInfo(widget.pathWord);
    final chapters = _downloads.downloadedChapters(widget.pathWord);
    final grouped = _downloads.downloadedChaptersGrouped(widget.pathWord);

    if (info == null || chapters.isEmpty) {
      return const Scaffold(body: Center(child: ExpressiveLoadingIndicator()));
    }

    final comic = info.comic;

    // 分组排序：默认分组固定置顶，其余按漫画分组表定义顺序，
    // 未登记在 groups 中的分组追加到末尾（按章节数倒序次要排序）。
    final groupOrder = comic.groups?.keys.toList(growable: false) ?? const [];
    int groupRank(String g) {
      if (g == ReadingHistory.defaultGroup) return -1;
      final idx = groupOrder.indexOf(g);
      return idx == -1 ? groupOrder.length : idx;
    }

    grouped.sort((a, b) {
      final ra = groupRank(a.group);
      final rb = groupRank(b.group);
      if (ra != rb) return ra.compareTo(rb);
      return b.chapters.length.compareTo(a.chapters.length);
    });

    // 初始化/校正当前选中分组：保持上次选择，否则回退到第一个分组。
    final groupKeys = grouped.map((e) => e.group).toSet();
    if (_selectedGroup == null || !groupKeys.contains(_selectedGroup)) {
      _selectedGroup = grouped.isNotEmpty
          ? grouped.first.group
          : ReadingHistory.defaultGroup;
    }
    final selectedGroup = _selectedGroup!;
    final selectedGroupChapters = grouped
        .firstWhere(
          (e) => e.group == selectedGroup,
          orElse: () => grouped.first,
        )
        .chapters;
    final nextChapter = _findNextDownloadedChapter(selectedGroupChapters);

    // 首次进入或删除导致分组变化时，按当前分组重新读取阅读记录。
    if (_historyGroup != selectedGroup) {
      _historyGroup = selectedGroup;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            _historyGroup != selectedGroup ||
            _selectedGroup != selectedGroup) {
          return;
        }
        unawaited(
          _loadHistory(
            group: selectedGroup,
            locateAfterLoad: _readerSettings.autoLocateLastReadChapter,
          ),
        );
      });
    }

    final l10n = AppLocalizations.of(context)!;
    // 宽屏（横屏/宽窗口）与漫画详情页同款双栏：左侧封面信息 + 简介，
    // 右侧章节标题/分组/网格，避免宽屏下内容被整行拉满。
    final size = MediaQuery.sizeOf(context);
    final isWide = comicDetailUsesTwoPane(size);
    final authors = comic.authors
        .where((author) => author.name.trim().isNotEmpty)
        .toList();

    final infoSlivers = <Widget>[
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          // 信息卡与漫画详情页同款：作者/状态/地区/主题 chips、热度、更新时间；
          // 以下载的 comic.json 实际包含的字段为准，缺失的行不显示。
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: AppRadius.lgR,
                  boxShadow: AppShadows.md(cs),
                ),
                child: ClipRRect(
                  borderRadius: AppRadius.lgR,
                  child: SizedBox(
                    width: 120,
                    height: 160,
                    child:
                        info.coverPath != null &&
                            LocalImageSource.exists(info.coverPath!)
                        ? CoverBrightnessFilter(
                            child: Image(
                              image: LocalImageSource.provider(info.coverPath!),
                              fit: BoxFit.cover,
                            ),
                          )
                        : Container(
                            color: cs.surfaceContainerHighest,
                            child: Icon(
                              Icons.broken_image,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.lg),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (authors.isNotEmpty ||
                        comic.status != null ||
                        comic.region != null ||
                        comic.themes.isNotEmpty)
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final author in authors)
                            AuthorChip(
                              author: author,
                              onTap: () => _openAuthorWorks(author),
                            ),
                          if (comic.status != null)
                            InfoChip(
                              icon: Icons.timelapse,
                              label: comic.status!['display']?.toString() ?? '',
                              color: cs.primary.withValues(alpha: 0.12),
                              textColor: cs.primary,
                            ),
                          if (comic.region != null)
                            InfoChip(
                              icon: Icons.public,
                              label: comic.region!['display']?.toString() ?? '',
                              color: cs.secondary.withValues(alpha: 0.12),
                              textColor: cs.secondary,
                            ),
                          for (final theme in comic.themes)
                            ThemeChip(
                              theme: theme,
                              onTap: () => _openThemeWorks(theme),
                              color: cs.tertiary.withValues(alpha: 0.12),
                              textColor: cs.tertiary,
                            ),
                        ],
                      ),
                    if (comic.popular > 0) ...[
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Icon(
                            Icons.local_fire_department,
                            size: 14,
                            color: cs.primary,
                          ),
                          const SizedBox(width: AppSpacing.xs),
                          Text(
                            formatPopularCount(context, comic.popular),
                            style: tt.labelSmall?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ],
                    if (comic.datetimeUpdated != null &&
                        comic.datetimeUpdated!.isNotEmpty) ...[
                      const SizedBox(height: AppSpacing.xs),
                      Row(
                        children: [
                          Icon(
                            Icons.update,
                            size: 14,
                            color: cs.onSurfaceVariant,
                          ),
                          const SizedBox(width: AppSpacing.xs),
                          Text(
                            TimeFormat.relativeOf(comic.datetimeUpdated!, l10n),
                            style: tt.labelSmall?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      if (comic.brief != null && comic.brief!.isNotEmpty)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            // 与漫画详情页一致：竖屏默认折叠 3 行，点击展开/收起；
            // 宽屏左栏空间充裕，默认展开。
            child: Builder(
              builder: (context) {
                final expanded =
                    _briefExpanded ||
                    comicDetailUsesTwoPane(MediaQuery.sizeOf(context));
                return GestureDetector(
                  onTap: () => setState(() => _briefExpanded = !_briefExpanded),
                  child: Text(
                    comic.brief!,
                    maxLines: expanded ? null : 3,
                    overflow: expanded ? null : TextOverflow.ellipsis,
                    style: tt.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                      height: 1.5,
                    ),
                  ),
                );
              },
            ),
          ),
        ),
    ];

    final chapterSlivers = <Widget>[
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 8, 8),
          child: Row(
            children: [
              Expanded(
                child: grouped.length == 1
                    ? _buildGroupSegments(comic, grouped, cs, expanded: true)
                    : SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: _buildGroupSegments(comic, grouped, cs),
                      ),
              ),
              _buildChapterListActions(cs),
            ],
          ),
        ),
      ),
      _buildSelectedGroupChapterSliver(selectedGroupChapters, comic, cs, tt),
    ];

    final Widget bodyContent;
    if (isWide) {
      final leftWidth = comicDetailInfoPaneWidth(size);
      bodyContent = Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: leftWidth,
            child: CustomScrollView(slivers: infoSlivers),
          ),
          VerticalDivider(
            width: 1,
            thickness: 1,
            color: cs.outlineVariant.withValues(alpha: 0.6),
          ),
          Expanded(child: CustomScrollView(slivers: chapterSlivers)),
        ],
      );
    } else {
      bodyContent = CustomScrollView(
        slivers: [...infoSlivers, ...chapterSlivers],
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(
          _selectionMode
              ? l10n.selectedCount(_selectedChapterIds.length, l10n.chapterUnit)
              : comic.name,
        ),
        actions: [
          if (!_selectionMode)
            IconButton(
              onPressed: () => context.pushNamed(
                AppRoutes.comicDetail,
                pathParameters: {'pathWord': widget.pathWord},
                extra: ComicDetailExtra(initialComic: comic),
              ),
              icon: const Icon(Icons.public),
              tooltip: l10n.viewOnlineDetail,
            ),
          if (!_selectionMode)
            IconButton(
              onPressed: () => setState(() => _selectionMode = true),
              icon: const Icon(Icons.checklist),
              tooltip: l10n.manageChapters,
            ),
          if (_selectionMode) ...[
            IconButton(
              onPressed: () => setState(() {
                _selectedChapterIds
                  ..clear()
                  ..addAll(chapters.map((item) => item.chapterUuid));
              }),
              icon: const Icon(Icons.select_all),
              tooltip: l10n.selectAll,
            ),
            IconButton(
              onPressed: _selectedChapterIds.isEmpty ? null : _deleteSelected,
              icon: const Icon(Icons.delete_outline),
              tooltip: l10n.deleteButton,
            ),
            IconButton(
              onPressed: () => setState(() {
                _selectionMode = false;
                _selectedChapterIds.clear();
              }),
              icon: const Icon(Icons.close),
              tooltip: l10n.cancelButton,
            ),
          ],
        ],
      ),
      body: Stack(
        children: [
          bodyContent,
          if (_lastBrowseId != null)
            Positioned(
              right: 16,
              bottom: 16,
              child: Wrap(
                spacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.end,
                children: [
                  if (nextChapter != null && _isLastBrowseComplete)
                    FloatingActionButton.extended(
                      heroTag: 'local_next_chapter',
                      onPressed: () => context
                          .pushNamed(
                            AppRoutes.reader,
                            pathParameters: {
                              'pathWord': widget.pathWord,
                              'chapterUuid': nextChapter.chapterUuid,
                            },
                            extra: ReaderExtra(
                              comicName: comic.name,
                              group: selectedGroup,
                              chapterName: nextChapter.chapterName,
                            ),
                          )
                          .then((_) => _reloadHistoryAfterReading()),
                      icon: const Icon(Icons.skip_next, size: 20),
                      label: Text(
                        _truncateNextChapterName(nextChapter.chapterName),
                        style: const TextStyle(fontSize: 13),
                      ),
                    ),
                  FloatingActionButton.extended(
                    heroTag: 'local_continue_reading',
                    onPressed: () => context
                        .pushNamed(
                          AppRoutes.reader,
                          pathParameters: {
                            'pathWord': widget.pathWord,
                            'chapterUuid': _lastBrowseId!,
                          },
                          extra: ReaderExtra(
                            comicName: comic.name,
                            group: selectedGroup,
                            chapterName: _lastBrowseName ?? '',
                            initialPage: _lastBrowsePage,
                          ),
                        )
                        .then((_) => _reloadHistoryAfterReading()),
                    icon: const Icon(Icons.play_arrow, size: 20),
                    label: Text(
                      _continueReadingLabel(),
                      style: const TextStyle(fontSize: 13),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _LocalChapterCard extends StatefulWidget {
  final DownloadedChapterSummary summary;
  final bool selected;
  final bool isLastRead;
  final bool isLocateHighlighted;
  final bool isRead;
  final bool selectionMode;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback? onRetry;

  const _LocalChapterCard({
    required this.summary,
    required this.selected,
    required this.isLastRead,
    this.isLocateHighlighted = false,
    required this.isRead,
    required this.selectionMode,
    required this.onTap,
    required this.onLongPress,
    this.onRetry,
  });

  @override
  State<_LocalChapterCard> createState() => _LocalChapterCardState();
}

class _LocalChapterCardState extends State<_LocalChapterCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final selected = widget.selected;
    final isLastRead = widget.isLastRead;
    final isRead = widget.isRead;

    final Color baseBackground;
    final Color foreground;
    final Color borderColor;
    final double borderWidth;
    final Color subtitleColor;

    if (selected) {
      baseBackground = cs.secondaryContainer;
      foreground = cs.onSecondaryContainer;
      borderColor = cs.primary;
      borderWidth = 1.4;
      subtitleColor = foreground.withValues(alpha: 0.8);
    } else if (isLastRead) {
      baseBackground = Color.alphaBlend(
        cs.primary.withValues(alpha: isDark ? 0.22 : 0.14),
        cs.surfaceContainerLow,
      );
      foreground = cs.primary;
      borderColor = cs.primary.withValues(alpha: 0.65);
      borderWidth = 1.2;
      subtitleColor = cs.primary.withValues(alpha: 0.78);
    } else if (isRead) {
      baseBackground = Color.alphaBlend(
        cs.primary.withValues(alpha: isDark ? 0.10 : 0.05),
        cs.surfaceContainerLow,
      );
      foreground = cs.onSurface.withValues(alpha: isDark ? 0.62 : 0.56);
      borderColor = cs.outlineVariant.withValues(alpha: isDark ? 0.62 : 0.56);
      borderWidth = 0.6;
      subtitleColor = cs.onSurfaceVariant.withValues(
        alpha: isDark ? 0.62 : 0.56,
      );
    } else {
      baseBackground = cs.surfaceContainerLow;
      foreground = cs.onSurface;
      borderColor = cs.outlineVariant.withValues(alpha: isDark ? 0.22 : 0.45);
      borderWidth = 0.6;
      subtitleColor = cs.onSurfaceVariant;
    }

    final hovered = _hovered && !selected;
    final background = hovered
        ? Color.alphaBlend(cs.primary.withValues(alpha: 0.06), baseBackground)
        : baseBackground;
    final effectiveBorder = hovered
        ? cs.primary.withValues(alpha: 0.35)
        : borderColor;

    final summary = widget.summary;
    final isPartial = summary.isPartial;
    final statusText = '${summary.pageCount}P';
    final partialText = isPartial
        ? l10n.downloadChapterPartialFailed(summary.failedIndices.length)
        : null;
    final subtitle = partialText != null
        ? '$statusText · $partialText'
        : statusText;
    final partialColor = cs.error;

    return MouseRegion(
      onEnter: (_) {
        if (!_hovered) setState(() => _hovered = true);
      },
      onExit: (_) {
        if (_hovered) setState(() => _hovered = false);
      },
      child: Stack(
        children: [
          AnimatedContainer(
            duration: adaptiveDuration(
              context,
              const Duration(milliseconds: 160),
            ),
            foregroundDecoration: BoxDecoration(
              borderRadius: AppRadius.mdR,
              border: Border.all(
                color: cs.primary.withValues(
                  alpha: widget.isLocateHighlighted ? 1 : 0,
                ),
                width: 2,
              ),
            ),
            decoration: BoxDecoration(
              color: background,
              borderRadius: AppRadius.mdR,
              border: Border.all(color: effectiveBorder, width: borderWidth),
              boxShadow: _hovered && !selected
                  ? AppShadows.md(cs)
                  : AppShadows.sm(cs),
            ),
            child: Material(
              color: Colors.transparent,
              borderRadius: AppRadius.mdR,
              child: InkWell(
                borderRadius: AppRadius.mdR,
                onTap: widget.onTap,
                onLongPress: widget.onLongPress,
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 6,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          summary.chapterName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: tt.bodySmall?.copyWith(
                            color: foreground,
                            fontWeight: isLastRead || selected
                                ? FontWeight.bold
                                : FontWeight.normal,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          textAlign: TextAlign.center,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: tt.labelSmall?.copyWith(
                            color: isPartial ? partialColor : subtitleColor,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (widget.selectionMode)
            Positioned(
              top: 6,
              right: 6,
              child: Icon(
                selected ? Icons.check_circle : Icons.radio_button_unchecked,
                size: 18,
                color: selected ? cs.primary : cs.onSurfaceVariant,
              ),
            ),
          if (isPartial && !widget.selectionMode && widget.onRetry != null)
            Positioned(
              top: 4,
              left: 4,
              child: InkWell(
                onTap: widget.onRetry,
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    color: cs.errorContainer,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.refresh,
                    size: 14,
                    color: cs.onErrorContainer,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
