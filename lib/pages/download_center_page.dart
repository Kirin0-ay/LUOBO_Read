import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../theme/app_radius.dart';
import '../theme/app_spacing.dart';
import '../theme/app_status_colors.dart';
import '../utils/download_manager.dart';
import '../utils/novel_download_manager.dart';
import '../utils/toast.dart';
import '../widgets/download_settings_sheet.dart';
import '../widgets/select_tile.dart';

part 'download_center_page_parts/queue_view.dart';
part 'download_center_page_parts/queue_cards.dart';

/// 下载中心：专注于下载队列管理与下载设置。
/// 本地漫画与本地轻小说已统一收敛在「书架 → 本地」中，这里不再重复展示。
class DownloadCenterPage extends StatefulWidget {
  /// 保留参数以兼容既有路由调用。
  final int initialTab;
  final DownloadManager? comicDownloads;
  final NovelDownloadManager? novelDownloads;

  const DownloadCenterPage({
    super.key,
    this.initialTab = 0,
    this.comicDownloads,
    this.novelDownloads,
  });

  @override
  State<DownloadCenterPage> createState() => _DownloadCenterPageState();
}

class _DownloadCenterPageState extends State<DownloadCenterPage> {
  late final _comicDownloads = widget.comicDownloads ?? DownloadManager();
  late final _novelDownloads = widget.novelDownloads ?? NovelDownloadManager();

  @override
  void initState() {
    super.initState();
    _comicDownloads.addListener(_onQueueChanged);
    _novelDownloads.addListener(_onQueueChanged);
    unawaited(_novelDownloads.init());
  }

  @override
  void dispose() {
    _comicDownloads.removeListener(_onQueueChanged);
    _novelDownloads.removeListener(_onQueueChanged);
    super.dispose();
  }

  void _onQueueChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final queueCount =
        _comicDownloads.tasks.length + _novelDownloads.tasks.length;
    final summary = _comicDownloads.lastBatchSummary;

    return Scaffold(
      appBar: AppBar(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(l10n.downloadCenterTitle),
            if (queueCount > 0) ...[
              const SizedBox(width: AppSpacing.sm),
              Badge(label: Text('$queueCount')),
            ],
          ],
        ),
        actions: [
          IconButton(
            tooltip: l10n.downloadSettingsTitle,
            onPressed: _openDownloadSettings,
            icon: const Icon(Icons.settings_outlined),
          ),
        ],
      ),
      body: Column(
        children: [
          if (summary != null)
            _BatchSummaryBanner(
              summary: summary,
              onRetry: _retryFailedBatch,
              onDismiss: _comicDownloads.clearBatchSummary,
            ),
          Expanded(
            child: _UnifiedDownloadQueueView(
              comicDownloads: _comicDownloads,
              novelDownloads: _novelDownloads,
            ),
          ),
        ],
      ),
    );
  }

  void _openDownloadSettings() {
    showDownloadSettingsSheet(
      context,
      downloads: _comicDownloads,
      novelDownloads: _novelDownloads,
    );
  }

  Future<void> _retryFailedBatch() async {
    final added = await _comicDownloads.retryFailedBatch();
    if (!mounted || added == 0) return;
    showToast(
      context,
      AppLocalizations.of(context)!.downloadBatchRequeued(added),
    );
  }
}
