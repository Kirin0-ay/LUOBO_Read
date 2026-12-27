import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../l10n/app_localizations.dart';
import '../providers/epub_providers.dart';
import '../providers/local_bookshelf_providers.dart';
import '../providers/novel_providers.dart';
import '../repositories/comic_detail_repository.dart';
import '../routing/app_router.dart';
import '../theme/app_icons.dart';
import '../theme/app_radius.dart';
import '../theme/app_spacing.dart';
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
import 'epub_library_page.dart';
import 'local_comics_page.dart';
import 'local_novels_page.dart';
import 'remote_library_page.dart';

/// One scrollable offline shelf; each source retains its own cards and actions.
class LocalBookshelfPage extends ConsumerStatefulWidget {
  const LocalBookshelfPage({super.key});

  @override
  ConsumerState<LocalBookshelfPage> createState() => _LocalBookshelfPageState();
}

class _LocalBookshelfPageState extends ConsumerState<LocalBookshelfPage> {
  static const _visibleSections = [
    LocalBookshelfSection.comic,
    LocalBookshelfSection.novel,
  ];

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
            _visibleSections.where(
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

  Widget _source(LocalBookshelfSection section, Widget epubSliver) =>
      switch (section) {
        LocalBookshelfSection.comic => LocalComicsPage(
          embedded: true,
          asSliver: true,
          downloads: ref.read(comicDownloadManagerProvider),
        ),
        LocalBookshelfSection.novel => _buildNovelCombinedSliver(epubSliver),
        LocalBookshelfSection.imported => const SliverToBoxAdapter(
          child: SizedBox.shrink(),
        ),
      };

  Widget _buildNovelCombinedSliver(Widget epubSliver) {
    final epubGroups =
        ref.watch(epubBookGroupsProvider).asData?.value ?? const [];
    final novelDownloads = ref.watch(novelDownloadManagerProvider);
    final hasDownloadedNovels = novelDownloads.localNovels.isNotEmpty;
    final hasImportedEpubs = epubGroups.isNotEmpty;
    if (hasImportedEpubs && !hasDownloadedNovels) {
      return epubSliver;
    }
    if (hasImportedEpubs && hasDownloadedNovels) {
      return SliverMainAxisGroup(
        slivers: [
          const LocalNovelsPage(embedded: true, asSliver: true),
          const SliverToBoxAdapter(child: SizedBox(height: 12)),
          epubSliver,
        ],
      );
    }
    return SliverMainAxisGroup(
      slivers: [
        const LocalNovelsPage(embedded: true, asSliver: true),
        epubSliver,
      ],
    );
  }

  Widget _buildSectionImportButton({
    required ColorScheme cs,
    required TextTheme tt,
    required bool importing,
    required VoidCallback? onPressed,
    String? progressLabel,
  }) {
    final isDark = cs.brightness == Brightness.dark;
    final label = importing ? (progressLabel ?? '导入中...') : '导入';
    return Material(
      color: cs.primary.withValues(alpha: isDark ? 0.16 : 0.12),
      shape: StadiumBorder(
        side: BorderSide(
          color: cs.primary.withValues(alpha: isDark ? 0.38 : 0.28),
          width: 0.85,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: importing ? null : onPressed,
        child: SizedBox(
          height: 30,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (importing)
                  SizedBox.square(
                    dimension: 13,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.8,
                      color: cs.primary,
                    ),
                  )
                else
                  Icon(
                    Icons.add_rounded,
                    size: 16,
                    color: cs.primary,
                  ),
                const SizedBox(width: 4),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tt.labelMedium?.copyWith(
                    color: cs.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLastReadButton(
    AppLocalizations l10n,
    ColorScheme cs,
    TextTheme tt,
  ) {
    final isDark = cs.brightness == Brightness.dark;
    return Tooltip(
      message: _lastReadTooltip(l10n),
      child: Material(
        color: isDark
            ? Colors.white.withValues(alpha: 0.06)
            : Colors.white.withValues(alpha: 0.76),
        shape: StadiumBorder(
          side: BorderSide(
            color: isDark
                ? Colors.white.withValues(alpha: 0.11)
                : cs.outlineVariant.withValues(alpha: 0.65),
            width: 0.9,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: _openLastRead,
          child: SizedBox(
            height: 44,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.history_rounded,
                    size: 17,
                    color: cs.primary,
                  ),
                  const SizedBox(width: 8),
                  HoverMarqueeText(
                    text: _lastReadLabel(l10n),
                    style: tt.labelLarge?.copyWith(
                      color: cs.onSurface.withValues(alpha: 0.92),
                      fontWeight: FontWeight.w500,
                    ),
                    maxWidth: math.min(
                      MediaQuery.sizeOf(context).width * 0.25,
                      200,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final isDark = cs.brightness == Brightness.dark;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final wide = screenWidth >= 760;
    final hp = ScreenLayout.horizontalPadding(screenWidth);
    final reducedMotion = prefersReducedMotion(context);
    final canToggle = !_loading && !_updating;
    String label(LocalBookshelfSection section) => switch (section) {
      LocalBookshelfSection.comic => l10n.comicTabLabel,
      LocalBookshelfSection.novel => l10n.novelTitle,
      LocalBookshelfSection.imported => l10n.bookshelfLocalImportedSection,
    };
    IconData icon(LocalBookshelfSection section) => switch (section) {
      LocalBookshelfSection.comic => Icons.menu_book_rounded,
      LocalBookshelfSection.novel => Icons.auto_stories_rounded,
      LocalBookshelfSection.imported => Icons.library_add_outlined,
    };

    final panelBg = isDark
        ? Colors.white.withValues(alpha: 0.045)
        : Colors.white.withValues(alpha: 0.74);
    final panelBorder = isDark
        ? Colors.white.withValues(alpha: 0.09)
        : cs.outlineVariant.withValues(alpha: 0.55);

    return EpubLibraryPage(
      sectionExpanded: !_loading && !_collapsed.contains(LocalBookshelfSection.novel),
      hideEmptyWhenEmbedded: true,
      shelfBuilder: (context, epubSliver, fab) {
        final epubFab = fab is EpubImportFab ? fab : null;

        Widget sectionSliver(LocalBookshelfSection section) {
          final expanded = !_loading && !_collapsed.contains(section);
          final Widget? importButton = switch (section) {
            LocalBookshelfSection.comic => _buildSectionImportButton(
              cs: cs,
              tt: tt,
              importing: _importingFolder,
              progressLabel: _folderImportTotal > 0
                  ? l10n.comicFolderImportProgress(
                      _folderImportDone,
                      _folderImportTotal,
                    )
                  : l10n.comicFolderScanning,
              onPressed: () {
                if (_collapsed.contains(LocalBookshelfSection.comic)) {
                  unawaited(_toggle(LocalBookshelfSection.comic));
                }
                unawaited(_importComicFolder());
              },
            ),
            LocalBookshelfSection.novel => _buildSectionImportButton(
              cs: cs,
              tt: tt,
              importing: epubFab?.importing ?? false,
              onPressed: epubFab?.onPressed == null
                  ? null
                  : () {
                      if (_collapsed.contains(LocalBookshelfSection.novel)) {
                        unawaited(_toggle(LocalBookshelfSection.novel));
                      }
                      epubFab!.onPressed!.call();
                    },
            ),
            LocalBookshelfSection.imported => null,
          };

          return SliverPadding(
            padding: EdgeInsets.fromLTRB(hp, 0, hp, 14),
            sliver: DecoratedSliver(
              decoration: BoxDecoration(
                color: panelBg,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: panelBorder),
              ),
              sliver: SliverMainAxisGroup(
                slivers: [
                  SliverToBoxAdapter(
                    child: Semantics(
                      key: ValueKey('local_bookshelf_section_${section.name}'),
                      expanded: expanded,
                      enabled: canToggle,
                      child: Material(
                        color: Colors.transparent,
                        borderRadius: expanded
                            ? const BorderRadius.vertical(
                                top: Radius.circular(20),
                              )
                            : BorderRadius.circular(20),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: canToggle
                              ? () => unawaited(_toggle(section))
                              : null,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 18,
                              vertical: 14,
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 32,
                                  height: 32,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: cs.primary.withValues(
                                      alpha: isDark ? 0.16 : 0.12,
                                    ),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Icon(
                                    icon(section),
                                    size: 18,
                                    color: cs.primary,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    label(section),
                                    style: tt.titleMedium?.copyWith(
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: -0.2,
                                    ),
                                  ),
                                ),
                                if (importButton != null) ...[
                                  importButton,
                                  const SizedBox(width: 10),
                                ],
                                Container(
                                  width: 30,
                                  height: 30,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: isDark
                                        ? Colors.white.withValues(alpha: 0.06)
                                        : cs.surfaceContainerHighest.withValues(
                                            alpha: 0.7,
                                          ),
                                    shape: BoxShape.circle,
                                  ),
                                  child: AnimatedRotation(
                                    key: ValueKey(reducedMotion),
                                    turns: expanded ? 0.5 : 0,
                                    duration: adaptiveDuration(
                                      context,
                                      const Duration(milliseconds: 180),
                                    ),
                                    curve: Curves.easeOut,
                                    child: Icon(
                                      Icons.expand_more_rounded,
                                      size: 20,
                                      color: cs.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (expanded)
                    SliverToBoxAdapter(
                      child: Divider(
                        height: 1,
                        thickness: 1,
                        indent: 18,
                        endIndent: 18,
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.07)
                            : cs.outlineVariant.withValues(alpha: 0.45),
                      ),
                    ),
                  CollapsibleContent.sliver(
                    expanded: expanded,
                    child: _visited.contains(section)
                        ? SliverPadding(
                            padding: const EdgeInsets.only(top: 6, bottom: 14),
                            sliver: _source(section, epubSliver),
                          )
                        : const SliverToBoxAdapter(child: SizedBox.shrink()),
                  ),
                ],
              ),
            ),
          );
        }

        return SafeArea(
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
                      padding: EdgeInsets.fromLTRB(hp, 8, hp, 16),
                      child: wide
                          ? Row(
                              children: [
                                const Expanded(
                                  child: _RemoteLibraryEntryTile(),
                                ),
                                if (_lastRead != null) ...[
                                  const SizedBox(width: 10),
                                  _buildLastReadButton(l10n, cs, tt),
                                ],
                              ],
                            )
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                const _RemoteLibraryEntryTile(),
                                if (_lastRead != null) ...[
                                  const SizedBox(height: 10),
                                  Align(
                                    alignment: Alignment.centerLeft,
                                    child: _buildLastReadButton(l10n, cs, tt),
                                  ),
                                ],
                              ],
                            ),
                    ),
                  ),
                  for (final section in _visibleSections)
                    sectionSliver(section),
                  SliverToBoxAdapter(
                    child: BranchBottomSlack(
                      extra: AppSpacing.xl + NavBarInset.of(context),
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
                        ? AppLocalizations.of(
                            context,
                          )!.comicFolderImportProgress(
                            _folderImportDone,
                            _folderImportTotal,
                          )
                        : AppLocalizations.of(context)!.comicFolderScanning,
                  ),
                ),
            ],
          ),
        );
      },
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

  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final isDark = cs.brightness == Brightness.dark;
    final subtitle = _isMobile
        ? (_savedUrl.isEmpty ? l10n.remoteLibrarySetupHint : _savedUrl)
        : (_server.running
              ? l10n.remoteLibraryDesktopEntryRunning
              : l10n.remoteLibraryDesktopEntryStopped);
    final accent = _isMobile ? cs.primary : cs.tertiary;
    final bg = isDark
        ? Colors.white.withValues(alpha: _hovered ? 0.08 : 0.05)
        : Colors.white.withValues(alpha: _hovered ? 0.92 : 0.76);
    final border = isDark
        ? (_hovered
              ? accent.withValues(alpha: 0.42)
              : Colors.white.withValues(alpha: 0.10))
        : (_hovered
              ? accent.withValues(alpha: 0.35)
              : cs.outlineVariant.withValues(alpha: 0.58));

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: border),
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(16),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => unawaited(_open()),
            hoverColor: Colors.transparent,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: isDark ? 0.16 : 0.12),
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: AppSvgIcon(
                      AppIcons.pcLibrary,
                      size: 19,
                      color: accent,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                _isMobile
                                    ? l10n.remoteLibraryTitle
                                    : l10n.remoteLibraryDesktopEntryTitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: tt.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            if (!_isMobile && _server.running) ...[
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(
                                    0xFF34D399,
                                  ).withValues(alpha: 0.16),
                                  borderRadius: AppRadius.fullR,
                                  border: Border.all(
                                    color: const Color(
                                      0xFF34D399,
                                    ).withValues(alpha: 0.35),
                                    width: 0.8,
                                  ),
                                ),
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    SizedBox(
                                      width: 6,
                                      height: 6,
                                      child: DecoratedBox(
                                        decoration: BoxDecoration(
                                          color: Color(0xFF34D399),
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                    ),
                                    SizedBox(width: 5),
                                    Text(
                                      'ON',
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: 0.6,
                                        color: Color(0xFF34D399),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: tt.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 20,
                    color: cs.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
