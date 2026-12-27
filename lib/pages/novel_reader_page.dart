import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material3_expressive_loading_indicator/material3_expressive_loading_indicator.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../api/novel/novel_api.dart';
import '../l10n/app_localizations.dart';
import '../models/novel.dart';
import '../models/novel_reader_rich.dart';
import '../models/novel_reader_settings.dart';
import '../models/novel_reader_status_settings.dart';
import '../models/novel_reading_progress.dart';
import '../models/reader_settings.dart';
import '../providers/epub_providers.dart';
import '../providers/novel_providers.dart';
import '../repositories/epub_library.dart';
import '../repositories/novel_reader_source.dart';
import '../repositories/novel_repository.dart';
import '../routing/app_router.dart';
import '../theme/app_icons.dart';
import '../theme/app_radius.dart';
import '../theme/app_shadows.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';
import '../theme/novel_reader_theme.dart';
import '../theme/reader_chrome.dart';
import '../utils/adaptive_motion.dart';
import '../utils/app_logger.dart';
import '../utils/app_platform.dart';
import '../utils/novel_bookmark_store.dart';
import '../utils/novel_chapter_display.dart';
import '../utils/novel_reading_store.dart';
import '../utils/reader_system_ui.dart';
import '../utils/reading_stats.dart';
import '../utils/toast.dart';
import '../widgets/app_sheet.dart';
import '../widgets/error_retry_view.dart';
import '../widgets/reader_status_overlay.dart';
import '../widgets/studio_motion.dart';
import 'novel_reader/novel_chapter_slider_track_shape.dart';
import 'novel_reader/novel_focus_mask.dart';
import 'novel_reader/novel_reader_contents_sheet.dart';
import 'novel_reader/novel_reader_dialogue.dart';
import 'novel_reader/novel_reader_document.dart';
import 'novel_reader/novel_reader_epub_contents.dart';
import 'novel_reader/novel_reader_font.dart';
import 'novel_reader/novel_reader_illustrations.dart';
import 'novel_reader/novel_reader_original_epub.dart';
import 'novel_reader/novel_reader_page_view.dart';
import 'novel_reader/novel_reader_settings_sheet.dart';
import 'novel_reader/novel_reader_viewport.dart';
import 'novel_reader/novel_visible_text_range.dart';

part 'novel_reader_page_parts/continuous.dart';
part 'novel_reader_page_parts/epub_layout.dart';
part 'novel_reader_page_parts/reading_stats.dart';
part 'novel_reader_page_parts/loader.dart';
part 'novel_reader_page_parts/sheets.dart';
part 'novel_reader_page_parts/view.dart';

class NovelReaderPage extends ConsumerStatefulWidget {
  const NovelReaderPage({
    super.key,
    required this.pathWord,
    required this.volumeId,
    this.name = '',
    this.cover = '',
    this.tags = const [],
    this.initialEntryIndex = 0,
    this.initialParagraphIndex = 0,
    this.initialParagraphAlignment = 0,
    this.resume = false,
    this.preferDownloads = false,
    this.noDetailBelow = false,
    this.highlightOnEntry = false,
    this.source,
  });

  final String pathWord;
  final String volumeId;
  final String name;
  final String cover;
  final List<String> tags;
  final int initialEntryIndex;
  final int initialParagraphIndex;
  final double initialParagraphAlignment;
  final bool resume;

  /// 本地入口先初始化下载目录，缺失内容仍允许在线加载。
  final bool preferDownloads;

  /// 栈底是否没有小说详情页（书架/历史/书签/继续阅读等直达入口）。
  /// 「总目录」退出时据此决定 pop 还是原地替换成详情页。
  final bool noDetailBelow;

  /// 从书签进入：目标段落短暂高亮，提示书签指向的具体位置。
  final bool highlightOnEntry;

  final NovelReaderSource? source;

  @override
  ConsumerState<NovelReaderPage> createState() => _NovelReaderPageState();
}

class _NovelReaderPageState extends ConsumerState<NovelReaderPage>
    with WidgetsBindingObserver, TickerProviderStateMixin {
  /// 与漫画阅读器共用同一个音量键通道；同一时刻只有一个阅读页在前台，
  /// 各自在 init/dispose 与设置变化时同步 enable/disable，避免双重拦截。
  static const _volumeChannel = MethodChannel('io.github.caolib.kira/volume');
  final _systemUi = ReaderSystemUi();
  final FocusNode _desktopFocusNode = FocusNode(
    debugLabel: 'novel_reader_desktop',
  );
  Timer? _desktopWheelCooldown;
  late final NovelRepository _repository;
  late NovelReaderSource _source;
  late final NovelApi _api;
  late final NovelReadingStore _store;
  late final NovelBookmarkStore _bookmarks;
  // 状态组件配置与漫画阅读器相互独立（开关/位置/段位/颜色）。
  late final NovelReaderStatusSettings _statusSettings =
      NovelReaderStatusSettings()..addListener(_onStatusSettingsChanged);
  bool _bookmarksLoaded = false;
  bool _bookmarking = false;
  GlobalKey<NovelReaderViewportState> _viewportKey = GlobalKey();
  GlobalKey<NovelReaderPageViewState> _pageViewKey = GlobalKey();
  NovelReaderSettings _settings = const NovelReaderSettings();
  String? _contentFontFamily;
  NovelVolumeContent? _content;
  NovelVolumeDetail? _accessDetail;
  NovelTextDocument? _document;

  // ── 滚动模式连续阅读（卷尾下滑进入下一卷、卷首回滑拼接上一卷）──
  /// 卷栈：当前卷及相邻卷（最多两卷）。手动跳卷/换卷时重置。
  final _stackVolumes = <NovelReaderVolumeDocument>[];
  final _stackContents = <String, NovelVolumeContent>{};
  final _stackLoads = <String, Future<NovelVolumeContent>>{};

  /// 只读缓存的预取结果：与实际阅读加载分开，缓存未命中不能挡住正常加载。
  final _stackPrefetches = <String, Future<NovelVolumeContent>>{};
  NovelReaderStack? _stack;
  EpubOriginalLayout? _epubLayout;
  Set<int> _epubFallbackEntries = const {};
  _EpubChapterStarts _epubChapterStarts = const {};
  NovelReaderWindow? _epubWindow;
  // Restoring a position in a different layout is not a reading action.
  bool _preserveLayoutLanding = false;
  int _contentRevision = 0;
  bool _appending = false;
  bool _prepending = false;
  Object? _seamError;
  bool _seamUnavailable = false;
  Object? _headSeamError;
  bool _headSeamUnavailable = false;
  NovelReaderLocation? _location;
  NovelReaderAnchor? _linkOrigin;
  NovelReaderAnchor _target = const NovelReaderAnchor(entryIndex: 0);
  NovelReadingProgress? _pendingProgress;
  List<NovelVolume> _volumes = [];
  bool _volumesReady = false;
  Future<List<NovelVolume>>? _volumesLoad;
  final _volumeDetails = <String, NovelVolumeDetail>{};
  Object? _error;
  Timer? _saveTimer;
  Future<void> _lastWrite = Future<void>.value();
  Future<void> _statsQueue = Future<void>.value();
  Future<List<String>>? _localStatsTags;
  final _statsSettings = ReaderSettings();
  bool _statsEnabled = ReadingStats.isEnabled;
  bool _statsForeground = true;
  ModalRoute<dynamic>? _statsRoute;
  static Future<void>? _wakeQueue;
  DateTime _lastTimestamp = DateTime.fromMillisecondsSinceEpoch(0);
  late String _pathWord;
  late String _volumeId;
  late String _fallbackName;
  late String _fallbackCover;
  int _session = 0;
  int _request = 0;
  int _settingsRevision = 0;
  int _jumpRevision = 0;

  /// 阅读位置只通知进度与工具栏，不带动正文重新构建。
  final _locationRevision = ValueNotifier<int>(0);
  ThemeData? _readerTheme;
  ThemeData? _readerThemeBase;
  NovelReaderPalette? _readerThemePalette;
  bool _volumeChannelAvailable = true;
  bool _loading = true;
  bool _toolbarVisible = false;
  bool _settingsDragPreview = false;

  /// 工具栏滑出屏幕的位移倍数（留一点余量，避免边缘露出）。
  static const _hiddenToolbarSlideOffset = 1.05;

  /// 短暂高亮的书签段落；定时自动清除，滚动或跳转提前清除。
  static const _highlightDuration = Duration(milliseconds: 2500);
  NovelReaderAnchor? _highlight;
  Timer? _highlightTimer;

  /// 高亮卡片的淡入淡出：出现 180ms、消失 400ms；「减少动画」时直接
  /// 跳到目标值。画笔挂在该动画上逐帧重绘，高亮不触发整树 rebuild。
  AnimationController? _highlightFade;

  /// 高亮代数：新一次高亮会使上一次未完成的淡出作废，防止迟到的
  /// whenComplete 把新高亮一并清掉。
  int _highlightGen = 0;

  /// 从书签进入时待生效的高亮锚点：等卷内容加载、锚点解析后再应用，
  /// 避免高亮显示在错误位置（如 resume 改变了落点时丢弃）。
  NovelReaderAnchor? _pendingEntryHighlight;

  /// 进入页面时的系统栏内边距快照。工具栏显隐会切换沉浸模式，
  /// MediaQuery.padding 随之变化；正文用它作列表内容层的固定 inset
  /// （viewport 本身全屏恒定），避免触发 anchor restoration。
  EdgeInsets? _systemPadding;

  bool _disposed = false;
  bool _offline = false;
  double? _sliderValue;

  @override
  void initState() {
    super.initState();
    _repository = ref.read(novelRepositoryProvider);
    _api = ref.read(novelApiProvider);
    _store = ref.read(novelReadingStoreProvider);
    NovelReadingStore.restored.addListener(_onNovelProgressRestored);
    _bookmarks = ref.read(novelBookmarkStoreProvider)
      ..addListener(_onBookmarksChanged);
    unawaited(_loadBookmarks());
    WidgetsBinding.instance.addObserver(this);
    _statsSettings.addListener(_onReadingStatsSettingChanged);
    _initializeReadingStats();
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _statsForeground =
        lifecycle == null || lifecycle == AppLifecycleState.resumed;
    // 与漫画阅读器一致：阅读期间窗口允许延伸进刘海/挖孔区（SHORT_EDGES）。
    // 否则沉浸模式下挖孔区域不随窗口扩展，露出一条纯黑的窗口背景。
    _systemUi.enter();
    _volumeChannel.setMethodCallHandler(_handleVolumeMethod);
    _updateVolumeIntercept();
    _beginSession();
  }

  @override
  void didUpdateWidget(NovelReaderPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pathWord != widget.pathWord ||
        oldWidget.volumeId != widget.volumeId ||
        oldWidget.initialEntryIndex != widget.initialEntryIndex ||
        oldWidget.initialParagraphIndex != widget.initialParagraphIndex ||
        oldWidget.initialParagraphAlignment !=
            widget.initialParagraphAlignment ||
        oldWidget.resume != widget.resume ||
        oldWidget.preferDownloads != widget.preferDownloads ||
        oldWidget.highlightOnEntry != widget.highlightOnEntry ||
        oldWidget.source != widget.source) {
      // Capture against the old book's identity, not the new widget fields.
      unawaited(_flush());
      _beginSession();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _statsRoute = ModalRoute.of(context);
    if (_systemPadding == null) {
      _systemPadding = MediaQuery.paddingOf(context);
      // 先保存常规系统栏 inset，再同步首次进入的沉浸模式。
      _syncSystemUi();
    }
  }

  Future<void> _loadBookmarks() async {
    try {
      await _bookmarks.ensureLoaded();
      if (mounted) setState(() => _bookmarksLoaded = true);
    } catch (error, stack) {
      _warn(error, stack, 'bookmarks.load');
    }
  }

  void _onBookmarksChanged() {
    if (mounted) setState(() {});
  }

  void _onStatusSettingsChanged() {
    if (mounted) setState(() {});
  }

  // ── 阅读视图（滚动 / 翻页二选一）──

  bool get _usesOriginalLayout =>
      _isOriginalEntry(_target.entryIndex, _epubLayout, _settings);

  bool get _paged =>
      !_usesOriginalLayout && _settings.mode == NovelReaderMode.paged;

  /// 当前生效视图的位置快照；恢复中返回 null（由调用方回退到上次快照）。
  NovelReaderLocation? get _viewerLocation => _usesOriginalLayout
      ? _location
      : _fullLocation(
          _paged
              ? _pageViewKey.currentState?.currentLocation
              : _viewportKey.currentState?.currentLocation,
        );

  /// 当前生效视图垂直中点处的段落（工具栏书签以此为准）。
  NovelReaderLocation? get _viewerCenter => _usesOriginalLayout
      ? _location
      : _fullLocation(
          _paged
              ? _pageViewKey.currentState?.anchorAtViewportCenter()
              : _viewportKey.currentState?.anchorAtViewportCenter(),
        );

  // ── 音量键翻页（仅翻页模式且开关开启时拦截）──

  Future<dynamic> _handleVolumeMethod(MethodCall call) async {
    if (!_settings.volumeKey || !_paged || _loading) return;
    if (call.method == 'volumeUp') {
      _pageViewKey.currentState?.prevPage();
    } else if (call.method == 'volumeDown') {
      _pageViewKey.currentState?.nextPage();
    }
  }

  void _updateVolumeIntercept() {
    unawaited(_setVolumeIntercept(_paged && _settings.volumeKey));
  }

  Future<void> _setVolumeIntercept(bool enabled) async {
    if (!AppPlatform.supportsReaderVolumeKeys || !_volumeChannelAvailable) {
      return;
    }
    try {
      await _volumeChannel.invokeMethod(enabled ? 'enable' : 'disable');
    } on MissingPluginException {
      // 桌面/测试环境没有音量键实现：静默降级，不再尝试。
      _volumeChannelAvailable = false;
    } on PlatformException catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'novel_reader.volume_keys',
        ),
      );
      _volumeChannelAvailable = false;
    }
  }

  /// 工具栏显隐的唯一入口（正文点击 / 滚动 / 状态浮层）。与漫画阅读器一致：
  /// 显示时回到常规系统栏，隐藏时进入沉浸模式（状态栏与导航栏收起）。
  void _setToolbarVisible(bool visible) {
    if (_toolbarVisible == visible) return;
    setState(() => _toolbarVisible = visible);
    _syncSystemUi();
  }

  void _syncSystemUi() {
    _systemUi.setToolbarVisible(_toolbarVisible);
  }

  /// 工具栏显隐过渡：隐藏时滑出屏幕，并交回点击（隐藏态不拦正文手势）。
  /// 时长走 [adaptiveDuration]，开启「减少动画」时直接切换。
  Widget _slideOnToolbar(Widget child, {required bool fromTop}) {
    final visible = _toolbarVisible && !_settingsDragPreview;
    final hiddenOffset = _hiddenToolbarSlideOffset * (fromTop ? -1 : 1);
    return IgnorePointer(
      ignoring: !visible,
      child: AnimatedSlide(
        duration: adaptiveDuration(context, const Duration(milliseconds: 200)),
        curve: adaptiveCurve(context, Curves.easeOutCubic),
        offset: Offset(0, visible ? 0 : hiddenOffset),
        child: child,
      ),
    );
  }

  /// 工具栏书签按钮的参照段落：视口垂直中点覆盖的段落（阅读习惯以
  /// 屏幕中间为基准），顶部首段仅在视口状态不可用时兜底。
  NovelReaderAnchor? get _bookmarkAnchor =>
      _viewerCenter?.anchor ?? _location?.anchor;

  /// 当前正在读的卷。连续阅读跨过接缝后正文属于下一卷，工具栏、
  /// 书签、目录与上/下一卷都要跟着它走。锚点自带卷 id 时直接采信，
  /// 避免回收旧卷后 item 下标短暂错位。
  String get _currentVolumeId {
    final located = (_viewerLocation ?? _location)?.anchor.volumeId ?? '';
    if (located.isNotEmpty) return located;
    final document = _document;
    if (document == null || document.itemCount == 0) return _volumeId;
    final item = (_location?.itemIndex ?? document.itemFor(_target)).clamp(
      0,
      document.itemCount - 1,
    );
    final volumeId = document.volumeIdForItem(item);
    return volumeId.isEmpty ? _volumeId : volumeId;
  }

  /// Current volume metadata, including volumes stitched in by continuous
  /// reading. Falls back to the entry detail before the first load completes.
  NovelVolumeDetail? get _currentVolumeDetail {
    final volumeId = _currentVolumeId;
    return _volumeDetails[volumeId] ??
        (_accessDetail?.volume.id == volumeId ? _accessDetail : null);
  }

  bool get _hasCurrentVolumeIllustrations =>
      _currentVolumeDetail?.volume.contents.any((entry) => entry.isImage) ??
      false;

  bool get _isBookmarked {
    final anchor = _bookmarkAnchor;
    return anchor != null &&
        _bookmarks.isBookmarked(
          pathWord: _pathWord,
          volumeId: anchor.volumeId.isEmpty ? _volumeId : anchor.volumeId,
          entryIndex: anchor.entryIndex,
          paragraphIndex: anchor.paragraphIndex,
        );
  }

  Future<void> _toggleBookmark() async {
    if (_loading || _bookmarking) return;
    final location = _viewerCenter ?? _viewerLocation;
    if (location == null || _content == null || _document == null) return;
    final progress = _progressAt(location, DateTime.now());
    final session = _session;
    setState(() => _bookmarking = true);
    try {
      final added = await _bookmarks.toggle(progress: progress);
      if (!mounted || !_active(session)) return;
      setState(() => _bookmarksLoaded = true);
      // 添加/取消书签都不弹提示：添加有段落闪光确认，取消时书签
      // 标记消失本身已可见。
      if (added) {
        _showHighlight(location.anchor);
      } else if (_isSameAnchor(_highlight, location.anchor)) {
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
      if (mounted) setState(() => _bookmarking = false);
    }
  }

  /// 闪光高亮一个段落（书签指向处）：淡入后保持，到期/滚动/跳转淡出。
  void _showHighlight(NovelReaderAnchor anchor) {
    _highlightTimer?.cancel();
    setState(() => _highlight = anchor);
    _startHighlightFade();
  }

  /// 长按菜单打开期间的段落选中态：同高亮卡片样式，但不自动过期，
  /// 随菜单关闭淡出。传 null 清除。
  void _selectParagraph(NovelReaderAnchor? anchor) {
    _highlightTimer?.cancel();
    if (anchor == null) {
      _clearHighlight();
      return;
    }
    setState(() => _highlight = anchor);
    _startHighlightFade(expire: false);
  }

  /// 启动一次高亮生命周期：淡入 → 保持 [_highlightDuration]。
  /// [expire] 为 false 时不安排自动清除（长按选中态由调用方控制）。
  void _startHighlightFade({bool expire = true}) {
    ++_highlightGen;
    final fade =
        _highlightFade ??
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 180),
          reverseDuration: const Duration(milliseconds: 400),
        );
    if (prefersReducedMotion(context)) {
      fade.stop();
      fade.value = 1;
    } else {
      fade.forward(from: 0);
    }
    if (expire) {
      _highlightTimer = Timer(_highlightDuration, _clearHighlight);
    }
  }

  void _clearHighlight() {
    _highlightTimer?.cancel();
    if (_highlight == null) return;
    final fade = _highlightFade;
    final gen = ++_highlightGen;
    if (fade == null || prefersReducedMotion(context)) {
      fade?.stop();
      fade?.value = 0;
      setState(() => _highlight = null);
      return;
    }
    fade.reverse().whenCompleteOrCancel(() {
      // 淡出期间又打了新书签：旧淡出作废，新高亮不受影响。
      if (gen != _highlightGen) return;
      if (mounted && !_disposed && _highlight != null) {
        setState(() => _highlight = null);
      }
    });
  }

  /// 高亮锚点与某段落是否同一位置（连续阅读下卷 id 也参与判定）。
  bool _isSameAnchor(NovelReaderAnchor? a, NovelReaderAnchor b) =>
      a != null &&
      a.entryIndex == b.entryIndex &&
      a.paragraphIndex == b.paragraphIndex &&
      (a.volumeId.isEmpty || b.volumeId.isEmpty || a.volumeId == b.volumeId);

  void _releaseLayoutLanding() {
    if (!_preserveLayoutLanding) return;
    final current = _viewerLocation ?? _location;
    if (current != null) {
      _recordLocation(current, releaseLanding: true);
    } else {
      _preserveLayoutLanding = false;
    }
  }

  void _stepOriginal(int direction) {
    final entry = _epubLayout?.adjacent(_target.entryIndex, direction);
    if (entry == null) return;
    _stepEpub(entry, direction);
  }

  void _onSliderValueChanged(double value) {
    setState(() => _sliderValue = value);
  }

  void _jumpTo(NovelReaderAnchor anchor, {bool flushBeforeJump = true}) {
    final document = _document;
    if (document == null || document.itemCount == 0) return;
    final wasPaged = _paged;
    if (flushBeforeJump) unawaited(_flush());
    _clearHighlight();
    setState(() {
      _preserveLayoutLanding = false;
      final wasOriginal = _usesOriginalLayout;
      final window = _epubWindow;
      final entry = anchor.entryIndex;
      final layout = _epubLayout;
      final landing =
          _isOriginalEntry(entry, layout, _settings) && layout!.isFixed(entry)
          ? NovelReaderAnchor(entryIndex: entry, volumeId: anchor.volumeId)
          : anchor;
      _target = document.anchorFor(
        document.itemFor(landing),
        alignment: landing.alignment,
      );
      _updateEpubWindow();
      if (wasOriginal ||
          _usesOriginalLayout ||
          !identical(window, _epubWindow)) {
        _location = null;
      }
      ++_jumpRevision;
      _sliderValue = null;
    });
    if (wasPaged != _paged) _updateVolumeIntercept();
  }

  void _followLocalLink(NovelReaderTarget target) {
    if (_document == null) return;
    final origin = _viewerLocation?.anchor ?? _location?.anchor ?? _target;
    final destination = NovelReaderAnchor(
      entryIndex: target.entryIndex,
      paragraphIndex: target.paragraphIndex,
      volumeId: _currentVolumeId,
    );
    if (_isSameAnchor(origin, destination)) return;
    if (_isSameAnchor(_linkOrigin, destination)) {
      _returnToLinkOrigin();
      return;
    }
    _linkOrigin ??= origin;
    _setToolbarVisible(false);
    _jumpTo(destination);
  }

  void _returnToLinkOrigin() {
    final origin = _linkOrigin;
    if (origin == null) return;
    _linkOrigin = null;
    _jumpTo(origin);
  }

  String? _adjacentVolume(int direction) =>
      _adjacentVolumeOf(_currentVolumeId, direction);

  /// 供分片扩展方法更新界面（扩展方法不能直接调用受保护的 setState）。
  void _refresh(VoidCallback update) {
    if (mounted && !_disposed) setState(update);
  }

  bool _canStepVolume(int direction) =>
      !_loading && !_disposed && _adjacentVolume(direction) != null;

  /// 工具栏与翻页卷界都直接切换相邻卷，不做卷内章跳。
  /// 下一卷从首页开始，回翻上一卷落在末尾；卷内章节通过目录选择。
  void _stepVolume(int direction) {
    if (_loading || _disposed) return;
    final volume = _adjacentVolume(direction);
    if (volume == null) return;
    unawaited(
      _loadVolume(
        volume,
        anchor: NovelReaderAnchor(entryIndex: 0, volumeId: volume),
        lastEntry: direction < 0,
      ),
    );
  }

  /// 工具栏「插图」入口：直接打开当前卷插图，不关闭阅读页、不改进度。

  void _setScreenOn(bool enabled) {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    final shouldEnable =
        enabled &&
        (lifecycle == null || lifecycle == AppLifecycleState.resumed);
    Future<void> toggle() async {
      try {
        await WakelockPlus.toggle(enable: shouldEnable);
      } catch (error, stack) {
        // Desktop/tests may not provide this plugin. Reading must still work.
        _warn(error, stack, 'screen_on');
      }
    }

    final operation = _wakeQueue?.then((_) => toggle()) ?? toggle();
    late final Future<void> tail;
    tail = operation.whenComplete(() {
      if (identical(_wakeQueue, tail)) _wakeQueue = null;
    });
    _wakeQueue = tail;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      // 在关闭前台闸门前补采最后一帧；之后连恢复/分页迟到回调也不可记账。
      unawaited(_flush());
      if (_statsForeground) setState(() => _statsForeground = false);
      _setScreenOn(false);
    } else {
      if (!_statsForeground) setState(() => _statsForeground = true);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _sampleReadingStats();
      });
      _setScreenOn(_settings.keepScreenOn);
    }
  }

  Future<void> _back() async {
    await _flush();
    if (mounted) await Navigator.of(context).maybePop();
  }

  Future<void> _login() async {
    final session = _session;
    final request = _request;
    await context.pushNamed(
      AppRoutes.login,
      queryParameters: {'copyOnly': 'true'},
    );
    if (_active(session) && request == _request) {
      await _loadVolume(_volumeId, anchor: _target, refresh: true);
    }
  }

  void _warn(Object error, StackTrace stack, String action) {
    unawaited(
      AppLogger.instance.recordWarning(
        error,
        stackTrace: stack,
        source: 'novel_reader.$action',
      ),
    );
  }

  @override
  void dispose() {
    unawaited(_flush());
    _disposed = true;
    ++_session;
    ++_request;
    _saveTimer?.cancel();
    _desktopWheelCooldown?.cancel();
    _desktopFocusNode.dispose();
    _locationRevision.dispose();
    _highlightTimer?.cancel();
    _highlightFade?.dispose();
    NovelReadingStore.restored.removeListener(_onNovelProgressRestored);
    _bookmarks.removeListener(_onBookmarksChanged);
    _statusSettings.removeListener(_onStatusSettingsChanged);
    _statsSettings.removeListener(_onReadingStatsSettingChanged);
    WidgetsBinding.instance.removeObserver(this);
    _setScreenOn(false);
    // 正常返回已在 pop 时恢复；直接移除页面时仍需兜底。
    _systemUi.restore();
    unawaited(_setVolumeIntercept(false));
    _volumeChannel.setMethodCallHandler(null);
    super.dispose();
  }

  bool get _desktopInputReady =>
      !_loading &&
      _error == null &&
      _document != null &&
      _document!.itemCount > 0 &&
      ModalRoute.isCurrentOf(context) != false;

  void _handleDesktopWheel(PointerSignalEvent event) {
    if (!_paged || event is! PointerScrollEvent || !_desktopInputReady) return;
    final delta = event.scrollDelta.dy;
    if (delta == 0 || !delta.isFinite) return;
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isControlPressed ||
        keyboard.isAltPressed ||
        keyboard.isMetaPressed) {
      return;
    }
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      event.respond(allowPlatformDefault: false);
      if (_desktopWheelCooldown?.isActive == true) return;
      _desktopWheelCooldown = Timer(const Duration(milliseconds: 140), () {
        _desktopWheelCooldown = null;
      });
      if (delta > 0) {
        _pageViewKey.currentState?.nextPage();
      } else {
        _pageViewKey.currentState?.prevPage();
      }
    });
  }

  KeyEventResult _handleDesktopKey(FocusNode node, KeyEvent event) {
    if (!node.hasPrimaryFocus || !_desktopInputReady) {
      return KeyEventResult.ignored;
    }
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isControlPressed ||
        keyboard.isAltPressed ||
        keyboard.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (!keyboard.isShiftPressed &&
        (key == LogicalKeyboardKey.keyF || key == LogicalKeyboardKey.keyM)) {
      if (event is KeyDownEvent && !event.synthesized) {
        _setToolbarVisible(!_toolbarVisible);
      }
      return KeyEventResult.handled;
    }
    if (!_paged) return KeyEventResult.ignored;

    final bool? forward;
    if (key == LogicalKeyboardKey.space) {
      forward = !keyboard.isShiftPressed;
    } else if (keyboard.isShiftPressed) {
      return KeyEventResult.ignored;
    } else {
      forward = switch (key) {
        LogicalKeyboardKey.arrowRight ||
        LogicalKeyboardKey.arrowDown ||
        LogicalKeyboardKey.pageDown => true,
        LogicalKeyboardKey.arrowLeft ||
        LogicalKeyboardKey.arrowUp ||
        LogicalKeyboardKey.pageUp => false,
        _ => null,
      };
    }
    if (forward == null) return KeyEventResult.ignored;
    if (event is KeyDownEvent && !event.synthesized) {
      if (forward) {
        _pageViewKey.currentState?.nextPage();
      } else {
        _pageViewKey.currentState?.prevPage();
      }
    }
    return KeyEventResult.handled;
  }

  Widget _wrapDesktopInput(Widget child) {
    if (!AppPlatform.supportsDesktopReaderInput) return child;
    return Focus(
      focusNode: _desktopFocusNode,
      autofocus: true,
      onKeyEvent: _handleDesktopKey,
      child: Stack(
        fit: StackFit.expand,
        children: [
          child,
          Positioned.fill(
            child: Listener(
              behavior: HitTestBehavior.translucent,
              onPointerSignal: _handleDesktopWheel,
              onPointerDown: (event) {
                if (event.kind == PointerDeviceKind.mouse &&
                    _desktopInputReady &&
                    !_desktopFocusNode.hasPrimaryFocus) {
                  _desktopFocusNode.requestFocus();
                }
              },
            ),
          ),
        ],
      ),
    );
  }

  ThemeData _themeForPalette(NovelReaderPalette palette) {
    final base = Theme.of(context);
    final cached = _readerTheme;
    if (cached != null &&
        _readerThemeBase == base &&
        _readerThemePalette?.background == palette.background &&
        _readerThemePalette?.foreground == palette.foreground) {
      return cached;
    }
    _readerThemeBase = base;
    _readerThemePalette = palette;
    return _readerTheme = palette.applyTo(base);
  }

  @override
  Widget build(BuildContext context) {
    final appBrightness = Theme.of(context).brightness;
    final chrome = ReaderChrome.of(context);
    final palette = NovelReaderPalette.resolve(_settings, appBrightness);
    final useAmbientBackdrop =
        chrome.isDark &&
        ThemeData.estimateBrightnessForColor(palette.background) ==
            Brightness.dark;
    final document = _document;
    final reading =
        !_loading &&
        _error == null &&
        document != null &&
        document.itemCount > 0;
    // 隐藏的工具栏复用 child；位置变化只更新可见的阅读 chrome。
    final header = ValueListenableBuilder<int>(
      valueListenable: _locationRevision,
      child: _toolbarVisible ? null : _buildHeader(),
      builder: (context, revision, child) => child ?? _buildHeader(),
    );
    final body = _buildBody();
    final toolbar = ValueListenableBuilder<int>(
      valueListenable: _locationRevision,
      child: _toolbarVisible ? null : _buildToolbar(),
      builder: (context, revision, child) => child ?? _buildToolbar(),
    );
    final scaffold = Scaffold(
      backgroundColor: useAmbientBackdrop
          ? Colors.transparent
          : palette.background,
      body: reading
          ? Stack(
              fit: StackFit.expand,
              children: [
                // 正文 viewport 铺满全屏（纸张延伸到屏幕顶/底，与漫画
                // 一致）：安全区 inset 经 contentPadding 交给列表内容
                // 层，viewport 尺寸恒定，不会触发 anchor restoration。
                body,
                // 默认遮罩压暗状态组件；开启「不遮挡状态组件」后
                // 将浮层画在遮罩上方，显隐与点按规则保持不变。
                if (_statusSettings.statusOverlay &&
                    !_settings.focusKeepStatusVisible)
                  _buildStatusOverlay(),
                NovelFocusMask(
                  key: const ValueKey('novel-focus-mask-widget'),
                  enabled:
                      _settings.focusModeEnabled || _settingsDragPreview,
                  topRatio: _settings.focusTopRatio,
                  bottomRatio: _settings.focusBottomRatio,
                  opacity: _settings.focusOpacity,
                ),
                if (_statusSettings.statusOverlay &&
                    _settings.focusKeepStatusVisible)
                  _buildStatusOverlay(),
                if (_linkOrigin != null && !_toolbarVisible)
                  PositionedDirectional(
                    top: (_systemPadding?.top ?? 0) + AppSpacing.sm,
                    end: AppSpacing.md,
                    child: IconButton.filledTonal(
                      key: const ValueKey('epub-return-to-text'),
                      tooltip: AppLocalizations.of(
                        context,
                      )!.epubReturnToText,
                      onPressed: _returnToLinkOrigin,
                      icon: const Icon(Icons.reply_outlined),
                    ),
                  ),
                // 显隐都留在树里做滑动过渡（与漫画阅读器同一套规则）。
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: _slideOnToolbar(header, fromTop: true),
                ),
                Positioned(
                  bottom: 0,
                  left: 0,
                  right: 0,
                  child: _slideOnToolbar(toolbar, fromTop: false),
                ),
              ],
            )
          // Loading / retry actions remain outside the chrome so they
          // are reachable even in a short viewport with large text.
          : Column(
              children: [
                // chrome 自带 SafeArea，黑色底板必须覆盖系统栏区域。
                if (_toolbarVisible) header,
                Expanded(child: SafeArea(child: body)),
                if (_toolbarVisible) toolbar,
              ],
            ),
    );
    return Theme(
      data: _themeForPalette(palette),
      child: PopScope(
        onPopInvokedWithResult: (didPop, result) {
          if (!didPop) return;
          _systemUi.restore();
          unawaited(_flush());
        },
        child: AnnotatedRegion<SystemUiOverlayStyle>(
          value: _toolbarVisible
              ? chrome.systemUiToolbar
              : chrome.systemUiImmersive,
          child: _wrapDesktopInput(
            useAmbientBackdrop
                ? StudioAmbientBackdrop(intensity: 0.9, child: scaffold)
                : scaffold,
          ),
        ),
      ),
    );
  }
}
