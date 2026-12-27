part of '../novel_reader_page.dart';

extension _NovelReaderLoaderPart on _NovelReaderPageState {
  void _beginSession() {
    final session = ++_session;
    ++_request;
    _pathWord = widget.pathWord;
    _localStatsTags = null;
    _volumeId = widget.volumeId;
    _source = widget.source ?? RepositoryNovelReaderSource(_repository);
    _fallbackName = widget.name;
    _fallbackCover = widget.cover;
    _loading = true;
    _content = null;
    _document = null;
    _epubLayout = null;
    _epubWindow = null;
    _epubFallbackEntries = const {};
    _epubChapterStarts = const {};
    _preserveLayoutLanding = false;
    _accessDetail = null;
    _location = null;
    _linkOrigin = null;
    _pendingProgress = null;
    _error = null;
    _volumes = [];
    _volumesReady = false;
    _volumesLoad = null;
    _volumeDetails.clear();
    _highlightTimer?.cancel();
    _highlight = null;
    _saveTimer?.cancel();
    final initial = NovelReaderAnchor(
      entryIndex: widget.initialEntryIndex,
      paragraphIndex: widget.initialParagraphIndex,
      alignment: widget.initialParagraphAlignment,
    );
    _pendingEntryHighlight = widget.highlightOnEntry
        ? NovelReaderAnchor(
            entryIndex: initial.entryIndex,
            paragraphIndex: initial.paragraphIndex,
          )
        : null;
    unawaited(_initialize(session, widget.resume, initial));
  }

  bool _active(int session) => mounted && !_disposed && session == _session;

  Future<void> _initialize(
    int session,
    bool resume,
    NovelReaderAnchor initial,
  ) async {
    final path = _pathWord;
    final volume = _volumeId;
    final request = _request;
    var anchor = initial;
    var restoringProgress = false;
    try {
      final settings = await NovelReaderSettings.load();
      final fontFamily = await _loadContentFont(settings.fontFamily);
      if (!_active(session)) return;
      _settings = settings;
      _contentFontFamily = fontFamily;
      _setScreenOn(settings.keepScreenOn);
      _updateVolumeIntercept();
    } catch (error, stack) {
      _warn(error, stack, 'settings.load');
    }
    if (!_active(session)) return;
    if (resume) {
      try {
        final progress = await _store.readProgress(path);
        if (!_active(session) || request != _request) return;
        // Resume is deliberately scoped to the requested book AND volume.
        // Explicit navigation to a different volume must not be hijacked.
        if (progress != null &&
            progress.pathWord == path &&
            progress.volumeId == volume) {
          restoringProgress = true;
          anchor = NovelReaderAnchor(
            entryIndex: progress.entryIndex,
            paragraphIndex: progress.paragraphIndex,
            alignment: progress.paragraphAlignment,
          );
          if (progress.updatedAt.isAfter(_lastTimestamp)) {
            _lastTimestamp = progress.updatedAt;
          }
        }
      } catch (error, stack) {
        _warn(error, stack, 'progress.load');
      }
    }
    if (!_active(session) || request != _request) return;
    if (widget.source == null) {
      final downloads = ref.read(novelDownloadStoreProvider);
      if (widget.preferDownloads) {
        try {
          await downloads.init();
        } catch (error, stack) {
          _warn(error, stack, 'downloads.resolve');
        }
      }
      if (!_active(session) || request != _request) return;
      _source = DownloadFirstNovelReaderSource(downloads, _source);
    }
    if (!_active(session) || request != _request) return;
    unawaited(_loadVolumes(session, path));
    await _loadVolume(
      volume,
      anchor: anchor,
      preserveLanding: restoringProgress,
    );
  }

  Future<List<NovelVolume>> _ensureVolumes(int session, String path) {
    if (_volumesReady) return Future.value(_volumes);
    if (_volumesLoad case final pending?) return pending;
    final source = _source;
    final loading = source
        .loadVolumes(path)
        .then(
          (volumes) {
            if (_active(session)) {
              _refresh(() {
                _volumes = volumes;
                _volumesReady = true;
              });
            }
            return volumes;
          },
          onError: (Object error, StackTrace stack) {
            if (_active(session)) _volumesLoad = null;
            Error.throwWithStackTrace(error, stack);
          },
        );
    _volumesLoad = loading;
    return loading;
  }

  Future<void> _loadVolumes(int session, String path) async {
    try {
      await _ensureVolumes(session, path);
    } catch (error, stack) {
      if (_active(session)) _volumesLoad = null;
      // A missing remote directory must not prevent cached text from opening.
      _warn(error, stack, 'volumes.load');
    }
  }

  Future<void> _loadVolume(
    String volume, {
    required NovelReaderAnchor anchor,
    bool refresh = false,
    bool cachedOnly = false,
    bool lastEntry = false,
    bool preserveLanding = false,
    bool flushBeforeLoad = true,
  }) async {
    if (flushBeforeLoad) unawaited(_flush());
    // 异常/空卷页为返回而展开的工具栏，重试时重新收起；正常换卷不重置。
    if (!_loading &&
        (_error != null || _document == null || _document!.itemCount == 0)) {
      _setToolbarVisible(false);
    }
    final session = _session;
    final request = ++_request;
    final path = _pathWord;
    _refresh(() {
      _volumeId = volume;
      _target = anchor;
      _loading = true;
      _content = null;
      _document = null;
      _epubLayout = null;
      _epubWindow = null;
      _epubFallbackEntries = const {};
      _epubChapterStarts = const {};
      _preserveLayoutLanding = false;
      _location = null;
      _accessDetail = null;
      _error = null;
      _sliderValue = null;
      _offline = cachedOnly || _source.localOnly;
      _viewportKey = GlobalKey();
      _pageViewKey = GlobalKey();
      _highlightTimer?.cancel();
      _highlight = null;
      // 手动换卷是跳跃式跳转，不是连续下滑：卷栈重置为单卷。
      _stackVolumes.clear();
      _stackContents.clear();
      _stackLoads.clear();
      _stackPrefetches.clear();
      _stack = null;
      ++_contentRevision;
      _appending = false;
      _prepending = false;
      _seamError = null;
      _seamUnavailable = false;
      _headSeamError = null;
      _headSeamUnavailable = false;
    });
    try {
      final content = await _source.loadContent(
        path,
        volume,
        refresh: refresh,
        cachedOnly: cachedOnly,
      );
      if (!_active(session) || request != _request) return;
      if (content == null) {
        _refresh(() => _error = const _NoCachedVolume());
        return;
      }
      if (content.detail.isLocked) throw NovelAccessException(content.detail);
      final source = _source;
      final epubLayout = source is EpubNovelReaderSource
          ? await source.loadOriginalLayout(
              path,
              allowLegacy:
                  _settings.epubOriginalLayout &&
                  NovelReaderOriginalEpub.supported,
            )
          : null;
      final preferOriginal =
          epubLayout != null &&
          _settings.epubOriginalLayout &&
          NovelReaderOriginalEpub.supported;
      if (!preferOriginal) await _prepareDialogueContent(content);
      if (!_active(session) || request != _request) return;
      _volumeDetails[volume] = content.detail;
      // 卷栈以当前卷起步；滚动模式下可原位追加下一卷 / 拼接上一卷。
      final stackVolume = NovelReaderVolumeDocument(
        volumeId: volume,
        volumeName: content.detail.volume.name,
        document: NovelReaderDocument(
          content.entries,
          ignoreBlankParagraphs:
              !preferOriginal && _settings.ignoreBlankParagraphs,
        ),
      );
      final stack = NovelReaderStack([stackVolume]);
      final document = stack;
      _refresh(() {
        _content = content;
        _epubLayout = epubLayout;
        _indexEpubReading(content, epubLayout);
        _preserveLayoutLanding = epubLayout != null && preserveLanding;
        _stackVolumes
          ..clear()
          ..add(stackVolume);
        _stackContents
          ..clear()
          ..[volume] = content;
        _stack = stack;
        _document = document;
        _accessDetail = content.detail;
        if (document.itemCount > 0) {
          _target = lastEntry
              // 回翻到上一卷：落在文档末段（最后一页附近），而不是末章开头。
              ? document.anchorFor(document.itemCount - 1)
              : document.anchorFor(
                  document.itemFor(anchor),
                  alignment: anchor.alignment,
                );
        }
        // 书签进入的高亮：只在实际落点与书签段落一致时生效，避免
        // resume 等情况改写落点后高亮到别的段落。命中时把落点改为
        // 视口中部（阅读习惯），不再贴顶显示。
        final pending = _pendingEntryHighlight;
        _pendingEntryHighlight = null;
        if (pending != null &&
            document.itemCount > 0 &&
            pending.entryIndex == _target.entryIndex &&
            pending.paragraphIndex == _target.paragraphIndex) {
          _target = document.anchorFor(
            document.itemFor(pending),
            alignment: 0.5,
          );
          // 这里已处于 setState 内，直接改字段即可；动画启动交给
          // 帧回调，避免在同一次 build 里触发 vsync 断言。
          _highlight = pending;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && !_disposed && _highlight == pending) {
              _startHighlightFade();
            }
          });
        }
        _updateEpubWindow();
      });
    } catch (error, stack) {
      _warn(error, stack, 'volume.load');
      if (_active(session) && request == _request) {
        _refresh(() {
          _error = error;
          if (error is NovelAccessException) _accessDetail = error.detail;
        });
      }
    } finally {
      if (_active(session) && request == _request) {
        _refresh(() => _loading = false);
        _updateVolumeIntercept();
        if (_error != null || _document == null || _document!.itemCount == 0) {
          _setToolbarVisible(true);
        }
      }
    }
  }

  /// 进度按「当前正在读的卷」记录。连续阅读跨过接缝后，卷元数据跟着
  /// 段落所属卷走，进度条与恢复定位始终对应同一卷。
  NovelReadingProgress _progressAt(
    NovelReaderLocation location,
    DateTime updatedAt,
  ) {
    final document = _document!;
    final volumeId = document.volumeIdForItem(location.itemIndex);
    final content = _stackContents[volumeId] ?? _content!;
    final detail = content.detail;
    final book = detail.book;
    final volume = detail.volume;
    return NovelReadingProgress(
      pathWord: _pathWord,
      name: book.name.isEmpty ? _fallbackName : book.name,
      cover: book.cover.isEmpty ? _fallbackCover : book.cover,
      volumeId: volume.id.isEmpty ? _volumeId : volume.id,
      volumeName: volume.name,
      chapterName: detail.toc == null
          ? document.paragraphAt(location.itemIndex).entry.name
          : epubChapterName(
              detail,
              entryIndex: location.anchor.entryIndex,
              paragraphIndex: location.anchor.paragraphIndex,
            ),
      entryIndex: location.anchor.entryIndex,
      paragraphIndex: location.anchor.paragraphIndex,
      paragraphAlignment: location.anchor.alignment,
      progress: location.progress,
      txtAddr: volume.txtAddr,
      updatedAt: updatedAt,
    );
  }

  void _recordLocation(
    NovelReaderLocation location, {
    bool rebuild = true,
    bool debounce = true,
    bool releaseLanding = false,
  }) {
    final content = _content;
    final document = _document;
    if (_disposed || content == null || document == null || _loading) return;
    final previous = _location;
    final released = releaseLanding && _preserveLayoutLanding;
    if (released) _preserveLayoutLanding = false;
    _location = location;
    // 连续阅读时 entryIndex 会跨卷重复，卷 id 必须一起比较。
    final changed =
        previous == null ||
        previous.anchor.entryIndex != location.anchor.entryIndex ||
        previous.anchor.paragraphIndex != location.anchor.paragraphIndex ||
        previous.anchor.volumeId != location.anchor.volumeId ||
        (previous.anchor.alignment - location.anchor.alignment).abs() >
            0.0001 ||
        (_usesOriginalLayout && previous.progress != location.progress);
    if (!changed && !released) return;
    if (!_preserveLayoutLanding) {
      final now = DateTime.now();
      _lastTimestamp = now.isAfter(_lastTimestamp)
          ? now
          : _lastTimestamp.add(const Duration(microseconds: 1));
      _pendingProgress = _progressAt(location, _lastTimestamp);
      if (debounce) {
        _saveTimer?.cancel();
        _saveTimer = Timer(
          const Duration(milliseconds: 350),
          () => unawaited(_flush(flushStats: false)),
        );
      }
    }
    if (rebuild &&
        mounted &&
        (previous == null ||
            previous.itemIndex != location.itemIndex ||
            (previous.progress * 100).round() !=
                (location.progress * 100).round())) {
      ++_locationRevision.value;
    }
  }

  /// Enqueue synchronously, before the route's returned Future is completed.
  /// The store serializes reads/writes; every operation owns an immutable book /
  /// volume snapshot, so slow saves never acquire a newer volume's metadata.
  Future<void> _flush({bool flushStats = true}) {
    _saveTimer?.cancel();
    _sampleReadingStats();
    Future<void> finish() async {
      await _lastWrite;
      if (flushStats) await _flushReadingStats();
    }

    final current = _viewerLocation;
    if (current != null) {
      _recordLocation(current, rebuild: false, debounce: false);
    }
    final progress = _pendingProgress;
    if (progress == null) return finish();
    _pendingProgress = null;
    final request = _request;
    _lastWrite = _store.saveProgress(progress).catchError((
      Object error,
      StackTrace stack,
    ) {
      _warn(error, stack, 'progress.save');
      // Retry on the next lifecycle/navigation flush, but never resurrect a
      // failed old-volume write after the reader has already moved elsewhere.
      if (!_disposed && request == _request && _pendingProgress == null) {
        _pendingProgress = progress;
      }
    });
    return finish();
  }

  void _onNovelProgressRestored() {
    unawaited(_syncRestoredNovelProgress());
  }

  Future<void> _syncRestoredNovelProgress() async {
    // 丢弃旧页面待落盘进度，防止退出或翻页把旧位置反写覆盖刚同步的新进度。
    _saveTimer?.cancel();
    _pendingProgress = null;
    final progress = await _store.readProgress(_pathWord);
    if (!mounted || _disposed || progress == null) return;
    if (progress.updatedAt.isAfter(_lastTimestamp)) {
      _lastTimestamp = progress.updatedAt;
    }
    final currentAnchor = (_viewerLocation ?? _location)?.anchor ?? _target;
    if (progress.volumeId == _currentVolumeId &&
        progress.entryIndex == currentAnchor.entryIndex &&
        progress.paragraphIndex == currentAnchor.paragraphIndex) {
      return;
    }
    final targetAnchor = NovelReaderAnchor(
      entryIndex: progress.entryIndex,
      paragraphIndex: progress.paragraphIndex,
      alignment: progress.paragraphAlignment,
      volumeId: progress.volumeId,
    );
    if (progress.volumeId == _currentVolumeId && _document != null) {
      _jumpTo(targetAnchor, flushBeforeJump: false);
    } else {
      await _loadVolume(
        progress.volumeId,
        anchor: targetAnchor,
        preserveLanding: true,
        flushBeforeLoad: false,
      );
    }
  }
}

class _NoCachedVolume {
  const _NoCachedVolume();
}

/// 长按段落菜单的动作。
