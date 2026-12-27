part of '../reader_page.dart';

extension _ReaderPageMode on _ReaderPageState {
  Future<void> _prevPage() async {
    final detail = _detail;
    if (detail == null) return;
    // 双页模式按整屏跨页翻动：一次退一组两页。
    if (_isDoublePageMode) return _prevSpread();
    if (_chainIndex >= 0 && _chainIndex < _chain.length) {
      final chapter = _chain[_chainIndex];
      if (_isWideSplitPage(chapter, _currentPage - 1)) {
        final key = _wideSplitKey(chapter, _currentPage - 1);
        final half = _wideSplitHalfState[key] ?? 0;
        if (half == 1) {
          _setState(() => _wideSplitHalfState[key] = 0);
          return;
        }
      }
    }
    if (_currentPage > 1) {
      return _jumpPageControllerTo(
        _chainChapterStart(_chainIndex) + _currentPage - 2,
      );
    }
    if (_chainIndex > 0) {
      final prevChapter = _chain[_chainIndex - 1];
      final target = _chainChapterStart(_chainIndex) - 1;
      _syncActiveChapterFromGlobal(_chainIndex - 1);
      _setState(() => _currentPage = prevChapter.contents.length);
      final turn = _jumpPageControllerTo(target);
      _saveReadingHistory();
      return turn;
    }
    final prevUuid = detail.prev;
    final l10n = AppLocalizations.of(context)!;
    if (prevUuid == null) {
      showToast(context, l10n.readerNoPreviousChapter);
      return;
    }
    if (_loadingPrevChainChapter) {
      showToast(context, l10n.readerLoadingPrevChapter);
      return;
    }
    final prepended = await _prependPrevChapterToChain();
    if (!mounted ||
        _loading ||
        !_isPageMode ||
        _isDoublePageMode ||
        _detail != detail) {
      return;
    }
    if (!prepended) {
      // 拼接失败：降级为整章跳转。
      _goChapter(prevUuid);
      return;
    }
    final prevChapter = _chain.first;
    _syncActiveChapterFromGlobal(0);
    _setState(() => _currentPage = prevChapter.contents.length);
    _saveReadingHistory();
    return _jumpPageControllerAfterLayout();
  }

  /// 等待新章节进入 PageView，再按当前章节锚点换算控制器索引。
  Future<void> _jumpPageControllerAfterLayout() async {
    final detail = _detail;
    final page = _currentPage;
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted ||
        _loading ||
        !_isPageMode ||
        _detail != detail ||
        _currentPage != page) {
      return;
    }
    return _jumpPageControllerTo(
      _pageControllerIndexFor(_chainIndex, page - 1),
    );
  }

  Future<void> _jumpPageControllerTo(int globalIndex) async {
    if (!_isPageMode || !_pageController.hasClients) return;
    if (_user.readerInstantPageTurn ||
        (AppPlatform.supportsDesktopReaderInput &&
            prefersReducedMotion(context))) {
      _pageController.jumpToPage(globalIndex);
      return;
    }
    await _pageController.animateToPage(
      globalIndex,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeInOut,
    );
  }

  Future<void> _nextPage() async {
    final detail = _detail;
    if (detail == null) return;
    if (_isDoublePageMode) return _nextSpread();
    if (_chainIndex >= 0 && _chainIndex < _chain.length) {
      final chapter = _chain[_chainIndex];
      if (_isWideSplitPage(chapter, _currentPage - 1)) {
        final key = _wideSplitKey(chapter, _currentPage - 1);
        final half = _wideSplitHalfState[key] ?? 0;
        if (half == 0) {
          _setState(() => _wideSplitHalfState[key] = 1);
          return;
        }
      }
    }
    final imageCount = detail.contents.length;
    if (_currentPage < imageCount) {
      return _jumpPageControllerTo(
        _chainChapterStart(_chainIndex) + _currentPage,
      );
    }
    if (_chainIndex < _chain.length - 1) {
      final target = _chainChapterStart(_chainIndex + 1);
      _syncActiveChapterFromGlobal(_chainIndex + 1);
      _setState(() => _currentPage = 1);
      final turn = _jumpPageControllerTo(target);
      _saveReadingHistory();
      return turn;
    }
    final nextUuid = _chain.last.next;
    if (nextUuid == null) {
      // 最后一话：末尾空白页统一触发返回目录。
      return _jumpPageControllerTo(_chainImageCount);
    }
    if (_loadingNextChainChapter) {
      showToast(
        context,
        AppLocalizations.of(context)!.readerLoadingNextChapter,
      );
      return;
    }
    final appended = await _appendNextChapterToChain();
    if (!mounted ||
        !appended ||
        _loading ||
        !_isPageMode ||
        _isDoublePageMode ||
        _detail != detail) {
      return;
    }
    final nextIndex = _chain.indexWhere((chapter) => chapter.uuid == nextUuid);
    if (nextIndex < 0) return;
    _syncActiveChapterFromGlobal(nextIndex);
    _setState(() => _currentPage = 1);
    _saveReadingHistory();
    return _jumpPageControllerAfterLayout();
  }

  // ── 翻页模式 ──

  void _handlePageModeTapAt(Offset globalPosition) {
    _dispatchReaderTap(globalPosition);
  }

  /// 拖动位移是否代表"向下一页前进"。
  /// 左到右: 向左拖前进; 右到左: 向右拖前进; 垂直: 向上拖前进（与 PageView 一致）。
  bool _instantTurnForward(double delta) {
    if (_isVerticalPageMode) return delta < 0;
    final rtl = _user.readerScrollDirection == 1;
    return rtl ? delta > 0 : delta < 0;
  }

  void _onInstantTurnDragStart(DragStartDetails details) {
    _instantTurnDragDelta = 0;
    _instantTurnCommitted = false;
  }

  void _onInstantTurnDragUpdate(DragUpdateDetails details) {
    if (_instantTurnCommitted || _detail == null) return;
    _instantTurnDragDelta += _isVerticalPageMode
        ? details.delta.dy
        : details.delta.dx;
    final viewport = _isVerticalPageMode
        ? MediaQuery.sizeOf(context).height
        : MediaQuery.sizeOf(context).width;
    // 越过视口约五分之一即翻页；一次拖动只翻一页，抬手后才能再翻。
    if (_instantTurnDragDelta.abs() >= viewport * 0.2) {
      _instantTurnCommitted = true;
      if (_instantTurnForward(_instantTurnDragDelta)) {
        unawaited(_nextPage());
      } else {
        unawaited(_prevPage());
      }
    }
  }

  void _onInstantTurnDragEnd(DragEndDetails details) {
    _instantTurnDragDelta = 0;
    _instantTurnCommitted = false;
  }

  void _onInstantTurnDragCancel() {
    _instantTurnDragDelta = 0;
    _instantTurnCommitted = false;
  }

  Widget _wrapPageModeGestures(Widget pageView) {
    final instantDrag = _user.readerInstantPageTurn && !_pageImageZoomed;
    final horizontal = instantDrag && !_isVerticalPageMode;
    final vertical = instantDrag && _isVerticalPageMode;
    return Listener(
      onPointerDown: (_) => _flingBrakeGuard.onPointerDown(DateTime.now()),
      child: GestureDetector(
        onTapUp: (details) => _handlePageModeTapAt(details.globalPosition),
        onHorizontalDragStart: horizontal ? _onInstantTurnDragStart : null,
        onHorizontalDragUpdate: horizontal ? _onInstantTurnDragUpdate : null,
        onHorizontalDragEnd: horizontal ? _onInstantTurnDragEnd : null,
        onHorizontalDragCancel: horizontal ? _onInstantTurnDragCancel : null,
        onVerticalDragStart: vertical ? _onInstantTurnDragStart : null,
        onVerticalDragUpdate: vertical ? _onInstantTurnDragUpdate : null,
        onVerticalDragEnd: vertical ? _onInstantTurnDragEnd : null,
        onVerticalDragCancel: vertical ? _onInstantTurnDragCancel : null,
        child: pageView,
      ),
    );
  }

  Widget _buildPageMode() {
    // 双页阅读是另一套「按跨页分页」的构建逻辑，与单页路径互不影响。
    if (_isDoublePageMode) return _buildDoublePageSpreadMode();
    final instantTurn = _user.readerInstantPageTurn;
    final totalChapters = _chainImageCount;
    // 最后一话无下一话时，末尾追加一个空白页用于返回目录
    final hasEndBlank = _chain.last.next == null;
    final itemCount = totalChapters + (hasEndBlank ? 1 : 0);
    final pageView = NotificationListener<ScrollNotification>(
      onNotification: (n) {
        _recordFlingBrakeScroll(n);
        // 回翻意图才拼接上一话（竖向上拖 / 横向反向拖，均产生 overscroll < 0，
        // 符号只取决于滚动轴方向与 reverse 无关）。进入一话不预取，章节数据
        // 请求数与不预取时一致：翻回第一页由 onPageChanged 触发，在第一页
        // 立即回翻由这里触发。无动画翻页模式拖动走 _prevPage，无此通知。
        if (n is OverscrollNotification && n.overscroll < 0) {
          _maybePrependPrevForPageMode();
        }
        return false;
      },
      child: PageView.builder(
        // 连续阅读：章切换不重建 PageView，避免丢位置；用稳定 key。
        key: ValueKey('page-continuous-$_scrollWidgetVersion'),
        controller: _pageController,
        scrollDirection: _isVerticalPageMode ? Axis.vertical : Axis.horizontal,
        reverse: !_isVerticalPageMode && _user.readerScrollDirection == 1,
        allowImplicitScrolling: true,
        physics: instantTurn || _pageImageZoomed || _splitWideTurnManual
            ? const NeverScrollableScrollPhysics()
            : null,
        itemCount: itemCount,
        onPageChanged: (index) {
          // 末尾空白页：返回目录
          if (hasEndBlank && index == totalChapters) {
            if (!_autoAdvancingChapter) {
              _autoAdvancingChapter = true;
              _exitToCatalog();
            }
            return;
          }
          final previousGlobal =
              _chainChapterStart(_chainIndex) + (_currentPage - 1);
          final (ci, li) = _resolveChainImage(index);
          final targetChapter = _chain[ci];
          if (_isWideSplitPage(targetChapter, li)) {
            final wideKey = _wideSplitKey(targetChapter, li);
            _wideSplitHalfState.putIfAbsent(
              wideKey,
              () => index < previousGlobal ? 1 : 0,
            );
          }
          final chapterChanged = _syncActiveChapterFromGlobal(ci);
          _setState(() {
            _currentPage = li + 1;
            // 跳页（滑块等）后当前页未放大，恢复翻页手势。
            _pageImageZoomed = false;
            if (!_isDraggingSlider) {
              _showToolbar = false;
              _systemUi.setToolbarVisible(false);
            }
          });
          _saveReadingHistory();
          _preloadChainImages(ci, li);
          // 接近链尾且有下一话：预加载下一话到链中，翻页时即可无缝衔接
          if (ci == _chain.length - 1 &&
              li >= _chain.last.contents.length - 4 &&
              _chain.last.next != null &&
              !_loadingNextChainChapter) {
            _appendNextChapterToChain();
          }
          if (chapterChanged) {
            _preloadComments();
          }
          // 停在链首话第一页且还有上一话：预拼接上一话，让索引 0 之前有
          // 真实页面，拖动即可回翻（否则 PageView 无前页，拖动无响应）。
          _maybePrependPrevForPageMode();
        },
        itemBuilder: (_, i) {
          // 末尾空白页
          if (hasEndBlank && i == totalChapters) {
            return const SizedBox.expand();
          }
          final (ci, li) = _resolveChainImage(i);
          final chapter = _chain[ci];
          // 每章末页均显示底部操作（目录/评论/下一章），便于随时切换。
          final isChapterLastPage = li == chapter.contents.length - 1;
          // 只有当前页允许保持放大状态；切走的页自动复位缩放，
          // 避免滑回时页面仍处于放大却无法平移的不一致状态。
          final zoomActive =
              i == _chainChapterStart(_chainIndex) + (_currentPage - 1);
          final Widget child;
          if (_isWideSplitPage(chapter, li)) {
            final wideKey = _wideSplitKey(chapter, li);
            final half = _wideSplitHalfState[wideKey] ?? 0;
            child = _WideSplitPagePager(
              key: ValueKey('wide-split-${chapter.uuid}-$li'),
              half: half,
              axis: _isVerticalPageMode ? Axis.vertical : Axis.horizontal,
              reverse: !_isVerticalPageMode && _user.readerScrollDirection == 1,
              instantTurn: instantTurn || _pageImageZoomed,
              onHalfChanged: (value) {
                if (_wideSplitHalfState[wideKey] == value) return;
                _setState(() => _wideSplitHalfState[wideKey] = value);
              },
              onPrevBoundary: () => unawaited(_prevPage()),
              onNextBoundary: () => unawaited(_nextPage()),
              builder: (context, halfIndex) => _buildReaderImageGesture(
                chapter,
                li,
                retryKey: i,
                zoomActive: zoomActive,
                splitHalfOverride: halfIndex == 0
                    ? WideSpreadHalf.right
                    : WideSpreadHalf.left,
              ),
            );
          } else {
            child = Center(
              child: _buildReaderImageGesture(
                chapter,
                li,
                retryKey: i,
                zoomActive: zoomActive,
              ),
            );
          }
          if (isChapterLastPage) {
            return Column(
              children: [
                Expanded(child: child),
                _PageModeEndActions(
                  hasNext: chapter.next != null,
                  commentCount: _commentCountFor(chapter),
                  onCatalog: _showCatalogDialog,
                  onComments: () => _showChapterComments(chapter: chapter),
                  onNextChapter: chapter.next != null
                      ? () => _goChapter(chapter.next)
                      : null,
                ),
              ],
            );
          }
          return child;
        },
      ),
    );
    return _wrapPageModeGestures(pageView);
  }
}

/// 双页跨页图按单页显示时，当前这一张宽图内部的两页（右半、左半）用
/// 与普通翻页相同的 PageView 承载，保证拖动跟随手指、惯性翻页动画一致。
class _WideSplitPagePager extends StatefulWidget {
  const _WideSplitPagePager({
    super.key,
    required this.half,
    required this.axis,
    required this.reverse,
    required this.instantTurn,
    required this.onHalfChanged,
    required this.onPrevBoundary,
    required this.onNextBoundary,
    required this.builder,
  });

  final int half;
  final Axis axis;
  final bool reverse;
  final bool instantTurn;
  final ValueChanged<int> onHalfChanged;
  final VoidCallback onPrevBoundary;
  final VoidCallback onNextBoundary;
  final Widget Function(BuildContext context, int halfIndex) builder;

  @override
  State<_WideSplitPagePager> createState() => _WideSplitPagePagerState();
}

class _WideSplitPagePagerState extends State<_WideSplitPagePager> {
  late final PageController _controller;
  bool _overscrolledPrev = false;
  bool _overscrolledNext = false;

  @override
  void initState() {
    super.initState();
    _controller = PageController(initialPage: widget.half.clamp(0, 1));
  }

  @override
  void didUpdateWidget(covariant _WideSplitPagePager oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.half != widget.half) {
      _moveTo(widget.half);
    }
  }

  void _moveTo(int half) {
    final target = half.clamp(0, 1);
    if (!_controller.hasClients) return;
    final current = _controller.page?.round() ?? _controller.initialPage;
    if (current == target) return;
    if (widget.instantTurn) {
      _controller.jumpToPage(target);
      return;
    }
    unawaited(
      _controller.animateToPage(
        target,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeInOut,
      ),
    );
  }

  bool _onScrollNotification(ScrollNotification notification) {
    if (notification is OverscrollNotification) {
      final metrics = notification.metrics;
      if (notification.overscroll < 0 &&
          metrics.pixels <= metrics.minScrollExtent + 0.5) {
        _overscrolledPrev = true;
      } else if (notification.overscroll > 0 &&
          metrics.pixels >= metrics.maxScrollExtent - 0.5) {
        _overscrolledNext = true;
      }
    } else if (notification is ScrollEndNotification) {
      final prev = _overscrolledPrev;
      final next = _overscrolledNext;
      _overscrolledPrev = false;
      _overscrolledNext = false;
      if (prev) {
        widget.onPrevBoundary();
      } else if (next) {
        widget.onNextBoundary();
      }
    }
    return false;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return NotificationListener<ScrollNotification>(
      onNotification: _onScrollNotification,
      child: PageView.builder(
        controller: _controller,
        scrollDirection: widget.axis,
        reverse: widget.reverse,
        physics: widget.instantTurn
            ? const NeverScrollableScrollPhysics()
            : null,
        itemCount: 2,
        onPageChanged: (index) => widget.onHalfChanged(index),
        itemBuilder: (context, index) =>
            Center(child: widget.builder(context, index)),
      ),
    );
  }
}
