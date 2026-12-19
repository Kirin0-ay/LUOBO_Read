import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../l10n/app_localizations.dart';
import '../providers/local_bookshelf_providers.dart';
import '../repositories/comic_detail_repository.dart';
import '../routing/app_router.dart';
import '../theme/app_icon_sizes.dart';
import '../theme/app_icons.dart';
import '../theme/app_radius.dart';
import '../theme/app_shadows.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';
import '../utils/adaptive_motion.dart';
import '../utils/app_logger.dart';
import '../utils/comic_folder_importer.dart';
import '../utils/comic_folder_scanner.dart';
import '../utils/comic_folder_store.dart';
import '../utils/comic_zip_importer.dart';
import '../utils/download_manager.dart';
import '../utils/local_bookshelf_state.dart';
import '../utils/local_library_server.dart';
import '../utils/reading_history.dart';
import '../utils/remote_library_client.dart';
import '../utils/screen_layout.dart';
import '../utils/toast.dart';
import '../widgets/branch_bottom_slack.dart';
import '../widgets/collapsible_content.dart';
import '../widgets/epub_import_fab.dart';
import '../widgets/hover_marquee_text.dart';
import '../widgets/nav_bar_inset.dart';
import '../widgets/section_header.dart';
import 'epub_library_page.dart';
import 'local_comics_page.dart';
import 'local_novels_page.dart';
import 'remote_library_page.dart';

enum _ImportChoice { files, folder }

/// One scrollable offline shelf; each source retains its own cards and actions.
class LocalBookshelfPage extends ConsumerStatefulWidget {
  const LocalBookshelfPage({super.key});

  @override
  ConsumerState<LocalBookshelfPage> createState() => _LocalBookshelfPageState();
}

class _LocalBookshelfPageState extends ConsumerState<LocalBookshelfPage> {
  late final _state = ref.read(localBookshelfStateProvider);
  Set<LocalBookshelfSection> _collapsed = Set.of(
    LocalBookshelfState.defaultCollapsed,
  );
  final _visited = <LocalBookshelfSection>{};
  bool _loading = true;
  bool _updating = false;
  bool _importingFolder = false;
  int _folderImportDone = 0;
  int _folderImportTotal = 0;
  ({String pathWord, ReadingRecord record, String comicName})? _lastRead;

  @override
  void initState() {
    super.initState();
    ReadingHistory.changes.addListener(_onReadingHistoryChanged);
    unawaited(_load());
    unawaited(_loadLastRead());
  }

  @override
  void dispose() {
    ReadingHistory.changes.removeListener(_onReadingHistoryChanged);
    super.dispose();
  }

  void _onReadingHistoryChanged() {
    unawaited(_loadLastRead());
  }

  Future<void> _loadLastRead() async {
    final recent = await ReadingHistory.readRecent();
    if (!mounted) return;
    if (recent.isEmpty) {
      setState(() => _lastRead = null);
      return;
    }
    final downloads = ref.read(comicDownloadManagerProvider);
    try {
      await downloads.init();
    } catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'local_bookshelf.load_last_read_local',
        ),
      );
    }
    if (!mounted) return;

    ({String pathWord, ReadingRecord record})? latestLocal;
    LocalComicInfo? localInfo;
    for (final item in recent) {
      final info = downloads.getLocalComicInfo(item.pathWord);
      if (info != null) {
        latestLocal = item;
        localInfo = info;
        break;
      }
    }
    if (latestLocal == null) {
      setState(() => _lastRead = null);
      return;
    }

    final record = latestLocal.record;
    var comicName = record.comicName.trim();
    if (comicName.isEmpty) {
      comicName = localInfo?.comic.name.trim() ?? '';
    }
    if (comicName.isEmpty) {
      try {
        final cached = await ComicDetailRepository(
          latestLocal.pathWord,
        ).loadFromCache();
        comicName = cached?.comic.name.trim() ?? '';
      } catch (error, stack) {
        unawaited(
          AppLogger.instance.recordWarning(
            error,
            stackTrace: stack,
            source: 'local_bookshelf.load_last_read_cache',
          ),
        );
      }
    }
    if (comicName.isEmpty) comicName = latestLocal.pathWord;
    if (!mounted) return;
    setState(() {
      _lastRead = (
        pathWord: latestLocal!.pathWord,
        record: record,
        comicName: comicName,
      );
    });
  }

  String _lastReadLabel(AppLocalizations l10n) {
    final entry = _lastRead;
    if (entry == null) return l10n.lastReadPosition;
    return entry.comicName.isEmpty ? entry.pathWord : entry.comicName;
  }

  String _lastReadTooltip(AppLocalizations l10n) {
    final entry = _lastRead;
    if (entry == null) return l10n.lastReadPosition;
    final record = entry.record;
    final chapter = record.chapterName.trim().isEmpty
        ? l10n.continueReadingChapterFallback
        : record.chapterName.trim();
    return '${entry.comicName} · $chapter · '
        '${l10n.continueReadingPageLabel(record.page)}';
  }

  Future<void> _openLastRead() async {
    final entry = _lastRead;
    if (entry == null) {
      if (mounted) {
        showToast(context, AppLocalizations.of(context)!.lastReadNoRecord);
      }
      return;
    }
    final record = entry.record;
    if (!mounted) return;
    await context.pushNamed(
      AppRoutes.reader,
      pathParameters: {
        'pathWord': entry.pathWord,
        'chapterUuid': record.chapterUuid,
      },
      extra: ReaderExtra(
        comicName: entry.comicName.isEmpty ? null : entry.comicName,
        group: record.group,
        chapterName: record.chapterName,
        chapterListPage: record.chapterListPage,
        initialPage: record.page,
        noCatalogBelow: true,
      ),
    );
    if (mounted) await _loadLastRead();
  }

  Future<void> _showImportOptions(VoidCallback? onImportFiles) async {
    final l10n = AppLocalizations.of(context)!;
    final choice = await showModalBottomSheet<_ImportChoice>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                0,
                AppSpacing.lg,
                AppSpacing.xs,
              ),
              child: Text(
                l10n.importMenuTitle,
                style: Theme.of(
                  ctx,
                ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.library_add_outlined),
              title: Text(l10n.epubImportBook),
              subtitle: Text(l10n.importFilesSubtitle),
              onTap: () => Navigator.pop(ctx, _ImportChoice.files),
            ),
            ListTile(
              leading: AppSvgIcon(
                AppIcons.localComic,
                size: 22,
                color: Theme.of(ctx).colorScheme.primary,
              ),
              title: Text(l10n.comicFolderImport),
              subtitle: Text(l10n.comicFolderImportSubtitle),
              onTap: () => Navigator.pop(ctx, _ImportChoice.folder),
            ),
            const SizedBox(height: AppSpacing.sm),
          ],
        ),
      ),
    );
    if (choice == null || !mounted) return;
    if (choice == _ImportChoice.files) {
      onImportFiles?.call();
    } else {
      unawaited(_importComicFolder());
    }
  }

  Future<void> _load() async {
    try {
      final collapsed = await _state.readCollapsed();
      if (!mounted) return;
      setState(() => _collapsed = collapsed);
    } catch (error, stack) {
      _reportFailure(error, stack);
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
          _visited.addAll(
            LocalBookshelfSection.values.where(
              (section) => !_collapsed.contains(section),
            ),
          );
        });
      }
    }
  }

  Future<void> _toggle(LocalBookshelfSection section) async {
    if (_loading || _updating) return;
    final previous = Set<LocalBookshelfSection>.of(_collapsed);
    setState(() {
      _updating = true;
      if (!_collapsed.add(section)) _collapsed.remove(section);
      if (!_collapsed.contains(section)) _visited.add(section);
    });
    try {
      await _state.saveCollapsed(_collapsed);
    } catch (error, stack) {
      if (mounted) setState(() => _collapsed = previous);
      _reportFailure(error, stack);
    } finally {
      if (mounted) setState(() => _updating = false);
    }
  }

  String _folderImportError(Object error, AppLocalizations l10n) {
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

  Future<void> _importComicFolder() async {
    if (_importingFolder) return;
    final l10n = AppLocalizations.of(context)!;
    String? dirPath;
    try {
      dirPath = await FilePicker.getDirectoryPath(
        dialogTitle: l10n.comicFolderImport,
      );
    } catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'local_bookshelf.pick_folder',
        ),
      );
      if (mounted) {
        showToast(
          context,
          l10n.comicFolderImportFailed(error.toString()),
          isError: true,
        );
      }
      return;
    }
    if (dirPath == null || dirPath.isEmpty || !mounted) return;
    dirPath = normalizeComicFolderPath(dirPath);

    setState(() {
      _importingFolder = true;
      _folderImportDone = 0;
      _folderImportTotal = 0;
    });
    final downloads = ref.read(comicDownloadManagerProvider);
    final failures = <(String, String)>[];
    var imported = 0;
    var total = 0;
    try {
      final outcome = await ComicFolderImporter(downloads).syncFolder(
        dirPath,
        onTotal: (value) {
          if (mounted) setState(() => _folderImportTotal = value);
        },
        onProgress: (done, value) {
          if (mounted) {
            setState(() {
              _folderImportTotal = value;
              _folderImportDone = done;
            });
          }
        },
      );
      await ComicFolderStore().addFolder(dirPath);
      imported = outcome.imported;
      total = outcome.total;
      failures.addAll([
        for (final failure in outcome.failures)
          (failure.title, _folderImportError(failure.error, l10n)),
      ]);
      if (imported > 0 && mounted) {
        final previous = Set<LocalBookshelfSection>.of(_collapsed);
        setState(() {
          _collapsed.remove(LocalBookshelfSection.comic);
          _visited.add(LocalBookshelfSection.comic);
        });
        try {
          await _state.saveCollapsed(_collapsed);
        } catch (error, stack) {
          if (mounted) setState(() => _collapsed = previous);
          _reportFailure(error, stack);
        }
        if (mounted) {
          showToast(
            context,
            AppLocalizations.of(context)!.comicZipImportSuccess(imported),
          );
        }
      }
    } catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'local_bookshelf.scan_folder',
        ),
      );
      if (mounted) {
        showToast(
          context,
          AppLocalizations.of(
            context,
          )!.comicFolderImportFailed(_folderImportError(error, l10n)),
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _importingFolder = false);
    }
    if (failures.isNotEmpty && mounted) {
      final currentL10n = AppLocalizations.of(context)!;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: Text(
            currentL10n.comicFolderImportPartial(total, failures.length),
          ),
          content: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final (name, reason) in failures)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                  child: Text('$name\n$reason'),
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
    }
  }

  void _reportFailure(Object error, StackTrace stack) {
    unawaited(
      AppLogger.instance.recordWarning(
        error,
        stackTrace: stack,
        source: 'local_bookshelf.fold',
      ),
    );
    if (mounted) {
      showToast(
        context,
        AppLocalizations.of(
          context,
        )!.bookshelfLocalStateFailed(error.toString()),
        isError: true,
      );
    }
  }

  Widget _source(LocalBookshelfSection section, Widget imported) =>
      switch (section) {
        LocalBookshelfSection.comic => LocalComicsPage(
          embedded: true,
          asSliver: true,
          downloads: ref.read(comicDownloadManagerProvider),
        ),
        LocalBookshelfSection.novel => const LocalNovelsPage(
          embedded: true,
          asSliver: true,
        ),
        LocalBookshelfSection.imported => KeyedSubtree(
          key: const ValueKey('local_bookshelf_imported_content'),
          child: imported,
        ),
      };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final hp = ScreenLayout.horizontalPadding(MediaQuery.sizeOf(context).width);
    final reducedMotion = prefersReducedMotion(context);
    final canToggle = !_loading && !_updating;
    String label(LocalBookshelfSection section) => switch (section) {
      LocalBookshelfSection.comic => l10n.comicTabLabel,
      LocalBookshelfSection.novel => l10n.novelTitle,
      LocalBookshelfSection.imported => l10n.bookshelfLocalImportedSection,
    };
    IconData icon(LocalBookshelfSection section) => switch (section) {
      LocalBookshelfSection.comic => Icons.menu_book_outlined,
      LocalBookshelfSection.novel => Icons.auto_stories_outlined,
      LocalBookshelfSection.imported => Icons.library_add_outlined,
    };

    Widget sectionSliver(LocalBookshelfSection section, Widget imported) {
      final expanded = !_loading && !_collapsed.contains(section);
      return SliverMainAxisGroup(
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                hp,
                AppSpacing.sm,
                hp,
                AppSpacing.sm,
              ),
              child: Material(
                color: expanded ? Colors.transparent : cs.surfaceBright,
                borderRadius: AppRadius.lgR,
                clipBehavior: Clip.antiAlias,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.sm,
                  ),
                  child: Semantics(
                    key: ValueKey('local_bookshelf_section_${section.name}'),
                    expanded: expanded,
                    enabled: canToggle,
                    child: SectionHeader(
                      title: label(section),
                      icon: icon(section),
                      onTap: () => unawaited(_toggle(section)),
                      tapEnabled: canToggle,
                      trailing: AnimatedRotation(
                        key: ValueKey(reducedMotion),
                        turns: expanded ? 0.5 : 0,
                        duration: adaptiveDuration(
                          context,
                          const Duration(milliseconds: 180),
                        ),
                        curve: Curves.easeOut,
                        child: Icon(
                          Icons.expand_more,
                          size: AppIconSize.xl,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          CollapsibleContent.sliver(
            expanded: expanded,
            child: _visited.contains(section)
                ? _source(section, imported)
                : const SliverToBoxAdapter(child: SizedBox.shrink()),
          ),
        ],
      );
    }

    return EpubLibraryPage(
      sectionExpanded:
          !_loading && !_collapsed.contains(LocalBookshelfSection.imported),
      shelfBuilder: (context, imported, fab) => SafeArea(
        top: false,
        bottom: false,
        child: Stack(
          fit: StackFit.expand,
          children: [
            CustomScrollView(
              key: const PageStorageKey('local_bookshelf_sections'),
              slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      hp,
                      AppSpacing.sm,
                      hp,
                      AppSpacing.sm,
                    ),
                    child: const _RemoteLibraryEntryTile(),
                  ),
                ),
                for (final section in LocalBookshelfSection.values)
                  sectionSliver(section, imported),
                SliverToBoxAdapter(
                  child: BranchBottomSlack(
                    extra: fab == null
                        ? AppSpacing.lg
                        : EpubImportFab.bottomSlack + AppSpacing.xxl,
                  ),
                ),
              ],
            ),
            if (_importingFolder)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: LinearProgressIndicator(
                  value: _folderImportTotal > 0
                      ? _folderImportDone / _folderImportTotal
                      : null,
                  semanticsLabel: _folderImportTotal > 0
                      ? AppLocalizations.of(context)!.comicFolderImportProgress(
                          _folderImportDone,
                          _folderImportTotal,
                        )
                      : AppLocalizations.of(context)!.comicFolderScanning,
                ),
              ),
            if (fab != null)
              Positioned(
                right: AppSpacing.lg,
                bottom: AppSpacing.lg + NavBarInset.of(context),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    if (_lastRead != null) ...[
                      FloatingActionButton.extended(
                        heroTag: 'last_read_position',
                        onPressed: _openLastRead,
                        tooltip: _lastReadTooltip(l10n),
                        icon: const Icon(
                          Icons.history_rounded,
                          size: AppIconSize.lg,
                        ),
                        label: HoverMarqueeText(
                          text: _lastReadLabel(l10n),
                          style: AppTypography.fabLabel(
                            Theme.of(context).textTheme,
                          ),
                          maxWidth: math.min(
                            MediaQuery.sizeOf(context).width / 2,
                            240,
                          ),
                        ),
                      ),
                      const SizedBox(height: AppSpacing.md),
                    ],
                    Builder(
                      builder: (context) {
                        final epubFab = fab is EpubImportFab ? fab : null;
                        final importingEpub = epubFab?.importing ?? false;
                        final busy = _importingFolder || importingEpub;
                        final progress = _importingFolder
                            ? (_folderImportTotal > 0
                                  ? l10n.comicFolderImportProgress(
                                      _folderImportDone,
                                      _folderImportTotal,
                                    )
                                  : l10n.comicFolderScanning)
                            : importingEpub
                            ? l10n.epubImporting
                            : l10n.importButton;
                        return FloatingActionButton.extended(
                          heroTag: 'import_comic',
                          onPressed: busy
                              ? null
                              : () => _showImportOptions(epubFab?.onPressed),
                          tooltip: l10n.importMenuTitle,
                          icon: busy
                              ? const SizedBox.square(
                                  dimension: AppIconSize.lg,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(
                                  Icons.add_rounded,
                                  size: AppIconSize.lg,
                                ),
                          label: ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: MediaQuery.sizeOf(context).width / 2,
                            ),
                            child: Text(
                              progress,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTypography.fabLabel(
                                Theme.of(context).textTheme,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _RemoteLibraryEntryTile extends StatefulWidget {
  const _RemoteLibraryEntryTile();

  @override
  State<_RemoteLibraryEntryTile> createState() =>
      _RemoteLibraryEntryTileState();
}

class _RemoteLibraryEntryTileState extends State<_RemoteLibraryEntryTile> {
  final _server = LocalLibraryServer();
  String _savedUrl = '';

  bool get _isMobile => Platform.isAndroid || Platform.isIOS;

  @override
  void initState() {
    super.initState();
    _server.addListener(_handleServerChanged);
    unawaited(_loadSavedUrl());
  }

  @override
  void dispose() {
    _server.removeListener(_handleServerChanged);
    super.dispose();
  }

  void _handleServerChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _loadSavedUrl() async {
    final url = await RemoteLibraryClient.loadUrl();
    if (!mounted) return;
    setState(() => _savedUrl = url);
  }

  Future<void> _open() async {
    if (_isMobile) {
      await context.pushNamed(AppRoutes.remoteLibrary);
      await _loadSavedUrl();
      return;
    }
    await showLocalLibraryAccessDialog(context);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final subtitle = _isMobile
        ? (_savedUrl.isEmpty ? l10n.remoteLibrarySetupHint : _savedUrl)
        : (_server.running
              ? l10n.remoteLibraryDesktopEntryRunning
              : l10n.remoteLibraryDesktopEntryStopped);
    final accent = _isMobile ? cs.primary : cs.tertiary;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: AppRadius.lgR,
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.9)),
        boxShadow: AppShadows.sm(cs),
      ),
      child: Material(
        color: cs.surfaceBright,
        borderRadius: AppRadius.lgR,
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          leading: Container(
            width: 36,
            height: 36,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.12),
              borderRadius: AppRadius.mdR,
            ),
            child: AppSvgIcon(AppIcons.pcLibrary, size: 20, color: accent),
          ),
          title: Text(
            _isMobile
                ? l10n.remoteLibraryTitle
                : l10n.remoteLibraryDesktopEntryTitle,
          ),
          subtitle: Text(
            subtitle,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => unawaited(_open()),
        ),
      ),
    );
  }
}
