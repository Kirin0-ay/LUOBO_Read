import 'dart:async';
import 'dart:io' show Platform;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../l10n/app_localizations.dart';
import '../models/novel_reading_progress.dart';
import '../models/user_manager.dart';
import '../providers/epub_providers.dart';
import '../repositories/comic_detail_repository.dart';
import '../repositories/epub_library.dart';
import '../routing/app_router.dart';
import '../theme/app_icons.dart';
import '../theme/app_radius.dart';
import '../theme/app_typography.dart';
import '../utils/adaptive_motion.dart';
import '../utils/app_logger.dart';
import '../utils/novel_chapter_display.dart';
import '../utils/novel_reading_store.dart';
import '../utils/reading_history.dart';
import '../widgets/branch_bottom_slack.dart';
import '../widgets/setting_tile_group.dart';
import '../widgets/studio_motion.dart';
import 'about_page.dart' show AboutPage;
import 'appearance_page.dart';
import 'backup_page.dart';
import 'general_page.dart';
import 'network_page.dart';
import 'remote_library_page.dart';
import 'source_manager_page.dart';
import 'upscale_manager_page.dart';

part 'profile/profile_cards.dart';

const _desktopWorkbenchBreakpoint = 840.0;

enum _DesktopProfilePane {
  general,
  appearance,
  network,
  sources,
  backup,
  about,
  upscaleManager,
  remoteLibrary,
}

class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key});

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  final _user = UserManager();

  /// PC 宽屏工作台当前右侧激活的子面板。
  _DesktopProfilePane _selectedPane = _DesktopProfilePane.general;

  /// 最近一次阅读记录，供「继续阅读」入口展示。null 表示无本地阅读记录。
  ({String pathWord, ReadingRecord record, String comicName})? _continueRecord;

  /// 最近一次轻小说阅读进度，供「继续阅读轻小说」入口展示。
  NovelReadingProgress? _continueNovel;

  @override
  void initState() {
    super.initState();
    _user.addListener(_onUserChanged);
    ReadingHistory.changes.addListener(_onReadingHistoryChanged);
    NovelReadingStore.changes.addListener(_onReadingHistoryChanged);
    unawaited(_loadContinueRecord());
    unawaited(_loadContinueNovel());
  }

  @override
  void dispose() {
    NovelReadingStore.changes.removeListener(_onReadingHistoryChanged);
    ReadingHistory.changes.removeListener(_onReadingHistoryChanged);
    _user.removeListener(_onUserChanged);
    super.dispose();
  }

  void _onReadingHistoryChanged() {
    unawaited(_loadContinueRecord());
    unawaited(_loadContinueNovel());
  }

  void _onUserChanged() {
    if (!mounted) return;
    setState(() {});
    if (_user.showNovel) unawaited(_loadContinueNovel());
  }

  void _selectDesktopPane(_DesktopProfilePane pane) {
    if (_selectedPane == pane) return;
    setState(() => _selectedPane = pane);
  }

  /// 载入最近一条本地阅读记录。
  Future<void> _loadContinueRecord() async {
    final latest = await ReadingHistory.latestRecord();
    final record = latest?.record;
    if (latest == null || record == null) {
      if (!mounted) return;
      setState(() => _continueRecord = null);
      return;
    }
    var comicName = record.comicName;
    if (comicName.isEmpty) {
      try {
        final data = await ComicDetailRepository(
          latest.pathWord,
        ).loadFromCache();
        comicName = data?.comic.name ?? '';
      } catch (e, stack) {
        unawaited(
          AppLogger.instance.recordWarning(
            e,
            stackTrace: stack,
            source: 'profile.load_continue_record',
          ),
        );
      }
    }
    if (!mounted) return;
    setState(() {
      _continueRecord = (
        pathWord: latest.pathWord,
        record: record,
        comicName: comicName,
      );
    });
  }

  /// 载入本机最近一条轻小说阅读进度，只读本地存储。
  Future<void> _loadContinueNovel() async {
    if (!_user.showNovel) return;
    try {
      final recent = await NovelReadingStore().readRecent(limit: 1);
      if (!mounted) return;
      setState(() => _continueNovel = recent.isEmpty ? null : recent.first);
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'profile.load_continue_novel',
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: StudioAmbientBackdrop(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final isDesktop =
                constraints.maxWidth >= _desktopWorkbenchBreakpoint;
            return isDesktop
                ? _buildDesktopWorkbench(context)
                : _buildMobileProfile(context);
          },
        ),
      ),
    );
  }
}

class _SettingIcon extends StatelessWidget {
  final IconData? icon;
  final String? assetPath;
  final Color? tint;
  final double boxSize;

  const _SettingIcon({this.icon, this.assetPath, this.tint, this.boxSize = 36});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final color = tint ?? cs.primary;
    return Container(
      width: boxSize,
      height: boxSize,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: AppRadius.mdR,
      ),
      child: assetPath != null
          ? AppSvgIcon(assetPath!, size: 20, color: color)
          : Icon(icon, size: 20, color: color),
    );
  }
}
