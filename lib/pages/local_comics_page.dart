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
import '../sources/builtin/jm_manga_source.dart';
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
import '../utils/local_comic_favorite_store.dart';
import '../utils/network_error.dart';
import '../utils/reading_history.dart';
import '../utils/time_format.dart';
import '../utils/toast.dart';
import '../widgets/comic_info_chips.dart';
import '../widgets/liquid_ui_controls.dart';
import '../widgets/local_content_list_page.dart';
import '../widgets/studio_motion.dart';
import 'comic_detail_page.dart'
    show comicDetailUsesTwoPane, comicDetailInfoPaneWidth, chapterTileExtent;

part 'local_comics/local_comic_detail_page.dart';
part 'local_comics/local_chapter_card.dart';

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
