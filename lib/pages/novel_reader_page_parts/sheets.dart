part of '../novel_reader_page.dart';

extension _NovelReaderSheetsPart on _NovelReaderPageState {
  Future<void> _openIllustrations() async {
    final detail = _currentVolumeDetail;
    if (detail == null) return;
    final illustrations = detail.volume.contents
        .where((entry) => entry.isImage)
        .toList(growable: false);
    if (illustrations.isEmpty) return;
    await showDialog<void>(
      context: context,
      useSafeArea: false,
      builder: (_) => NovelReaderIllustrations(
        volumeName: detail.volume.name,
        illustrations: illustrations,
        loadBytes: (url) =>
            _source.loadImageBytes(_pathWord, detail.volume.id, url),
        onClosed: _syncSystemUi,
      ),
    );
  }

  Future<void> _showContents() async {
    final session = _session;
    final current = _currentVolumeId;
    final toc = _currentVolumeDetail?.toc;
    final document = _document;
    if (toc != null && document != null) {
      final target = await showAppSheet<NovelReaderTarget>(
        context,
        heightFactor: 0.85,
        child: NovelReaderEpubContents(
          items: toc,
          document: document,
          position: _viewerLocation?.anchor ?? _location?.anchor ?? _target,
        ),
      );
      if (!_active(session)) return;
      _syncSystemUi();
      if (target != null) {
        _linkOrigin = null;
        _setToolbarVisible(false);
        _jumpTo(
          NovelReaderAnchor(
            entryIndex: target.entryIndex,
            paragraphIndex: target.paragraphIndex,
            volumeId: current,
          ),
        );
      }
      return;
    }
    if (_source is EpubNovelReaderSource) return;
    final selection = await showAppSheet<Object?>(
      context,
      heightFactor: 0.85,
      child: NovelReaderContentsSheet(
        repository: _repository,
        source: _source,
        pathWord: _pathWord,
        volumeId: current,
        entryIndex: _location?.anchor.entryIndex ?? _target.entryIndex,
        detail: _accessDetail,
        volumes: _volumesReady ? _volumes : null,
        loadVolumes: () => _ensureVolumes(session, _pathWord),
        volumeDetails: _volumeDetails,
        onDetailLoaded: (detail) {
          if (_active(session)) _volumeDetails[detail.volume.id] = detail;
        },
      ),
    );
    if (!_active(session)) return;
    _syncSystemUi();
    if (selection == null) return;
    if (selection is NovelReaderCatalogExit) {
      await _exitToDetail();
      return;
    }
    if (selection case (final String volume, final int entry)) {
      if (volume == current && _document != null) {
        _jumpTo(NovelReaderAnchor(entryIndex: entry, volumeId: current));
      } else {
        await _loadVolume(
          volume,
          anchor: NovelReaderAnchor(entryIndex: entry, volumeId: volume),
        );
      }
    }
  }

  /// 「总目录」出口：目录抽屉的悬浮按钮统一收口到这里。
  /// 正常入口下详情页在栈底，pop 即可；无详情页直入时 pop 只会落回来源
  /// 列表页，不符「总目录」语义，改为原地替换成详情页（与漫画阅读器的
  /// _exitToCatalog 同一套规则）。
  Future<void> _exitToDetail() async {
    await _flush();
    if (!mounted) return;
    if (!widget.noDetailBelow) {
      await Navigator.of(context).maybePop();
      return;
    }
    // 替换路由不会触发 PopScope，必须在目标页面开始布局前恢复。
    _systemUi.restore();
    // pushReplacementNamed 返回 void：路由替换同步生效，无需 await。
    context.pushReplacementNamed(
      AppRoutes.novelDetail,
      pathParameters: {'pathWord': _pathWord},
    );
  }

  Future<void> _prepareDialogueContent(NovelVolumeContent content) async {
    while (!_disposed && _settings.dialogueEnabled) {
      final quotes = _settings.dialogueQuotes;
      await novelDialogueCache.prepare(content.entries, quotes: quotes);
      // 预热期间设置可能已提交，换卷时也要使用新的选择。
      if (quotes == _settings.dialogueQuotes) return;
    }
  }

  Future<String?> _loadContentFont(String selection) async {
    try {
      return await loadNovelReaderFont(selection);
    } catch (error, stack) {
      _warn(error, stack, 'font.load');
      if (mounted && !_disposed) {
        showToast(
          context,
          AppLocalizations.of(
            context,
          )!.appearanceFontLoadFailed(error.toString()),
          isError: true,
        );
      }
      return null;
    }
  }

  Future<void> _changeSettings(NovelReaderSettings settings) async {
    if (!mounted || _disposed) return;
    final revision = ++_settingsRevision;
    final session = _session;
    final fontFamily = settings.fontFamily == _settings.fontFamily
        ? _contentFontFamily
        : await _loadContentFont(settings.fontFamily);
    if (!_active(session) || revision != _settingsRevision) return;
    final source = _source;
    var layout = _epubLayout;
    if (source is EpubNovelReaderSource &&
        layout == null &&
        settings.epubOriginalLayout &&
        NovelReaderOriginalEpub.supported) {
      try {
        layout = await source.loadOriginalLayout(_pathWord, allowLegacy: true);
      } catch (error, stack) {
        _warn(error, stack, 'epub.layout.load');
        if (mounted && _active(session) && revision == _settingsRevision) {
          showToast(
            context,
            epubErrorMessage(error, l10n: AppLocalizations.of(context)!),
            isError: true,
          );
        }
        return;
      }
      if (!_active(session) || revision != _settingsRevision) return;
    }
    final original =
        layout != null &&
        settings.epubOriginalLayout &&
        NovelReaderOriginalEpub.supported;
    final switchingLayout =
        original !=
        (_epubLayout != null &&
            _settings.epubOriginalLayout &&
            NovelReaderOriginalEpub.supported);
    if (!original &&
        settings.dialogueEnabled &&
        !settings.dialogueQuotes.isEmpty &&
        (switchingLayout ||
            !_settings.dialogueEnabled ||
            settings.dialogueQuotes != _settings.dialogueQuotes)) {
      int contentRevision;
      do {
        contentRevision = _contentRevision;
        await novelDialogueCache.prepare([
          for (final content in _stackContents.values) ...content.entries,
        ], quotes: settings.dialogueQuotes);
        if (!_active(session) || revision != _settingsRevision) return;
      } while (contentRevision != _contentRevision);
    }
    unawaited(_flush());
    // 切换阅读模式：以当前位置为锚点，新视图接管后进度与落点连续。
    final anchor = switchingLayout && _preserveLayoutLanding
        ? _target
        : switchingLayout || settings.mode != _settings.mode
        ? (_viewerLocation?.anchor ?? _location?.anchor)
        : null;
    // 空行显隐改变文档形状：以当前位置为落点重建，锚点身份不变。
    // 连续阅读的卷栈逐卷重建，已追加的下一卷不会被丢掉。
    final reflow =
        switchingLayout ||
        !original &&
            settings.ignoreBlankParagraphs != _settings.ignoreBlankParagraphs;
    final current = _document;
    _refresh(() {
      _settings = settings;
      _epubLayout = layout;
      _contentFontFamily = fontFamily;
      if (switchingLayout) {
        _location = null;
        _preserveLayoutLanding = true;
      }
      if (anchor != null) _target = anchor;
      if (reflow &&
          _stackVolumes.isNotEmpty &&
          current != null &&
          current.itemCount > 0) {
        for (var index = 0; index < _stackVolumes.length; index++) {
          _stackVolumes[index] = _stackVolumes[index].rebuilt(
            ignoreBlankParagraphs: !original && settings.ignoreBlankParagraphs,
          );
        }
        _stack = NovelReaderStack(List.of(_stackVolumes));
        _document = _stack;
        ++_contentRevision;
        // 文档形状变了，必须重新定位（与单纯追加下一卷区分开）。
        ++_jumpRevision;
        final base = anchor ?? _target;
        _target = _document!.anchorFor(
          _document!.itemFor(base),
          alignment: base.alignment,
        );
      }
      _updateEpubWindow();
    });
    _setScreenOn(settings.keepScreenOn);
    _updateVolumeIntercept();
    unawaited(
      settings.save().catchError((Object error, StackTrace stack) {
        _warn(error, stack, 'settings.save');
      }),
    );
  }

  Future<void> _showSettings() async {
    final dragPreview = ValueNotifier<bool>(false);
    ModalRoute<void>? sheetRoute;
    void syncDragPreview() {
      if (!mounted || _settingsDragPreview == dragPreview.value) return;
      // 临时显示专注遮罩并收起阅读 chrome；不改开关或系统栏，保持正文尺寸。
      _refresh(() => _settingsDragPreview = dragPreview.value);
    }

    dragPreview.addListener(syncDragPreview);
    final useDesktopPanel =
        AppPlatform.supportsDesktopReaderInput &&
        MediaQuery.sizeOf(context).width >= 680;
    final reducedMotion = prefersReducedMotion(context);
    try {
      if (useDesktopPanel) {
        await showGeneralDialog<void>(
          context: context,
          barrierDismissible: true,
          barrierLabel: AppLocalizations.of(context)!.novelReaderSettings,
          barrierColor: Colors.black.withValues(alpha: 0.22),
          transitionDuration: reducedMotion
              ? Duration.zero
              : const Duration(milliseconds: 220),
          pageBuilder: (dialogContext, _, _) {
            sheetRoute = ModalRoute.of<void>(dialogContext);
            return Align(
              alignment: Alignment.centerRight,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 48, 16, 16),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: ValueListenableBuilder<bool>(
                    valueListenable: dragPreview,
                    builder: (_, dragging, child) => AnimatedOpacity(
                      duration: adaptiveDuration(
                        dialogContext,
                        const Duration(milliseconds: 180),
                      ),
                      opacity: dragging ? 0.08 : 1.0,
                      child: child,
                    ),
                    child: NovelReaderSettingsSheet(
                      settings: _settings,
                      fontFamily: _contentFontFamily,
                      systemBrightness: Theme.of(dialogContext).brightness,
                      dragPreview: dragPreview,
                      isDesktopPanel: true,
                      showEpubLayout:
                          _source is EpubNovelReaderSource &&
                          NovelReaderOriginalEpub.supported,
                      onChanged: _changeSettings,
                    ),
                  ),
                ),
              ),
            );
          },
          transitionBuilder: (context, animation, _, child) {
            if (reducedMotion) return child;
            final curved = CurvedAnimation(
              parent: animation,
              curve: Curves.easeOutCubic,
              reverseCurve: Curves.easeInCubic,
            );
            return FadeTransition(
              opacity: curved,
              child: SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(0.14, 0),
                  end: Offset.zero,
                ).animate(curved),
                child: child,
              ),
            );
          },
        );
      } else {
        await showAppSheet<void>(
          context,
          maxHeightFactor: 0.7,
          barrierColor: Colors.transparent,
          fadeOutWhen: dragPreview,
          child: Builder(
            builder: (context) {
              sheetRoute = ModalRoute.of<void>(context);
              return NovelReaderSettingsSheet(
                settings: _settings,
                fontFamily: _contentFontFamily,
                systemBrightness: Theme.of(context).brightness,
                dragPreview: dragPreview,
                showEpubLayout:
                    _source is EpubNovelReaderSource &&
                    NovelReaderOriginalEpub.supported,
                onChanged: _changeSettings,
              );
            },
          ),
        );
      }
    } finally {
      dragPreview.removeListener(syncDragPreview);
      if (mounted && _settingsDragPreview) {
        _refresh(() => _settingsDragPreview = false);
      }
      // pop 先结束返回值 Future；退出动画期间滑块仍可能收到手势回调。
      if (sheetRoute case final route?) await route.completed;
      dragPreview.dispose();
    }
  }

  /// 长按段落弹出的轻量上下文菜单：复制、书签。两种阅读模式同一手势
  /// （点按在翻页模式要翻页，双击识别会给单击引入延迟或先翻两页）。
  /// 菜单贴着落点弹出；书签 id 与按钮书签一致（同段落仅一个）。
  Future<void> _showParagraphMenu(
    NovelReaderParagraph paragraph,
    Offset position,
  ) async {
    final document = _document;
    if (document == null || _loading) return;
    final session = _session;
    final request = _request;
    final anchor = NovelReaderAnchor(
      entryIndex: paragraph.entry.entryIndex,
      paragraphIndex: paragraph.paragraphIndex,
      volumeId: paragraph.volumeId,
    );
    final bookmarked = _bookmarks.isBookmarked(
      pathWord: _pathWord,
      volumeId: paragraph.volumeId.isEmpty ? _volumeId : paragraph.volumeId,
      entryIndex: anchor.entryIndex,
      paragraphIndex: anchor.paragraphIndex,
    );
    final overlay =
        Overlay.of(context, rootOverlay: true).context.findRenderObject()!
            as RenderBox;
    // 菜单打开期间给目标段落挂选中态（同书签高亮卡片，但由菜单生命
    // 周期控制）：长按到「操作哪个段落」一目了然。
    _selectParagraph(anchor);
    final action = await showMenu<_ParagraphAction>(
      context: context,
      position: RelativeRect.fromRect(
        Rect.fromPoints(position, position.translate(0.01, 0.01)),
        Offset.zero & overlay.size,
      ),
      items: _paragraphMenuItems(paragraph, bookmarked),
    );
    final stillHere = _active(session) && request == _request;
    if (stillHere) _selectParagraph(null);
    if (!stillHere || action == null) return;
    switch (action) {
      case _ParagraphAction.copy:
        await Clipboard.setData(ClipboardData(text: paragraph.text));
        if (mounted && _active(session)) {
          showToast(
            context,
            AppLocalizations.of(context)!.chapterCommentsCopied,
          );
        }
      case _ParagraphAction.toggleBookmark:
        await _toggleParagraphBookmark(anchor);
    }
  }

  List<PopupMenuEntry<_ParagraphAction>> _paragraphMenuItems(
    NovelReaderParagraph paragraph,
    bool bookmarked,
  ) {
    final l10n = AppLocalizations.of(context)!;
    // 空行/空章节占位没有正文：复制无内容，也不允许打书签。
    final hasText = paragraph.text.trim().isNotEmpty;
    return [
      PopupMenuItem(
        value: _ParagraphAction.copy,
        enabled: hasText,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.copy_outlined),
            const SizedBox(width: AppSpacing.md),
            Text(l10n.copyButton),
          ],
        ),
      ),
      PopupMenuItem(
        value: _ParagraphAction.toggleBookmark,
        enabled: hasText,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 与阅读页书签按钮一致：书签色不随正文配色改变，已收藏
            // 状态由图标颜色表达，文案统一为「书签」。
            Icon(
              bookmarked ? Icons.bookmark : Icons.bookmark_border,
              color: bookmarked ? Colors.amberAccent : null,
            ),
            const SizedBox(width: AppSpacing.md),
            Text(l10n.novelReaderBookmark),
          ],
        ),
      ),
    ];
  }

  /// 对任意段落打/取消书签：进度取该段落在卷内的位置，对齐值用段首。
  /// 空行/空章节占位不接受书签（菜单项已禁用，这里再兜底）。
  Future<void> _toggleParagraphBookmark(NovelReaderAnchor anchor) async {
    final document = _document;
    if (_bookmarking || document == null || document.itemCount == 0) return;
    if (document.paragraphAt(document.itemFor(anchor)).text.trim().isEmpty) {
      return;
    }
    final item = document.itemFor(anchor);
    final location = NovelReaderLocation(
      anchor: anchor,
      itemIndex: item,
      // 段落书签落在段首：进度按该段落在所属卷内的位置计算。
      progress: document.progressAt(item, 0),
    );
    final session = _session;
    _refresh(() => _bookmarking = true);
    try {
      final added = await _bookmarks.toggle(
        progress: _progressAt(location, DateTime.now()),
      );
      if (!mounted || !_active(session)) return;
      _refresh(() => _bookmarksLoaded = true);
      if (added) {
        _showHighlight(anchor);
      } else if (_isSameAnchor(_highlight, anchor)) {
        _clearHighlight();
      }
    } catch (error, stack) {
      _warn(error, stack, 'bookmarks.toggle');
      if (mounted && _active(session)) {
        showToast(
          context,
          AppLocalizations.of(
            context,
          )!.bookmarksUpdateFailedDetail(novelErrorMessage(error)),
          isError: true,
        );
      }
    } finally {
      if (mounted) _refresh(() => _bookmarking = false);
    }
  }
}

enum _ParagraphAction { copy, toggleBookmark }
