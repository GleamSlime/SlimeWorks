import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/painting.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:slime_works/core/utils/reader_annotation_render.dart';

/// Android 的 SelectableText 会以 eagerVictory 抢走横滑，分页器需自行接管。
class ReaderPageDragTracker {
  int? _pointer;
  Offset? _down;
  Offset? _last;
  bool _startedWithSelection = false;
  bool _longPressStarted = false;
  bool _active = false;
  Timer? _longPressTimer;

  bool get isActive => _active;
  Offset? get delta {
    final down = _down;
    final last = _last;
    return down == null || last == null ? null : last - down;
  }

  void onPointerDown(PointerDownEvent event, {required bool hasSelection}) {
    if (_pointer != null || event.buttons != kPrimaryButton) return;
    _pointer = event.pointer;
    _down = event.localPosition;
    _last = _down;
    _startedWithSelection = hasSelection;
    _longPressStarted = false;
    _active = false;
    _longPressTimer?.cancel();
    _longPressTimer = Timer(kLongPressTimeout, () {
      _longPressStarted = true;
    });
  }

  bool onPointerMove(PointerMoveEvent event) {
    if (event.pointer != _pointer) return _active;
    _last = event.localPosition;
    final movement = delta;
    if (!_active &&
        !_startedWithSelection &&
        !_longPressStarted &&
        event.kind != PointerDeviceKind.mouse &&
        defaultTargetPlatform != TargetPlatform.iOS &&
        movement != null &&
        movement.dx.abs() > movement.dy.abs() &&
        movement.dx.abs() > kTouchSlop) {
      _active = true;
    }
    return _active;
  }

  void reset() {
    _longPressTimer?.cancel();
    _longPressTimer = null;
    _pointer = null;
    _down = null;
    _last = null;
    _startedWithSelection = false;
    _longPressStarted = false;
    _active = false;
  }
}

/// 桌面正文可读行宽。
///
/// 不能再死守 820：16:9 的宽窗口下两侧会各留出半屏空白，所以按窗口宽度
/// 铺开一档，同时保留行长上限，避免「整屏一行读到眼酸」。
double desktopReaderMaxContentWidth(
  double availableWidth, {
  bool twoColumns = false,
}) {
  if (!availableWidth.isFinite || availableWidth <= 0) {
    return twoColumns ? 1600 : 820;
  }
  if (twoColumns) {
    // 双栏时正文区可以铺得更宽，但单栏仍保留可读行长上限，
    // 避免在超宽显示器上一行横穿半个屏幕。
    final widest = math.max(availableWidth - 112, 720);
    return math.min(widest, 1720.0).clamp(720.0, 1720.0).toDouble();
  }
  final desired = availableWidth <= 1180 ? 820.0 : availableWidth * 0.72;
  // 窄窗口不能把行宽顶到边，至少留两侧各 56 的呼吸。
  final widest = math.max(availableWidth - 112, 320);
  return math.min(desired, widest).clamp(320.0, 1320.0).toDouble();
}

/// 桌面分页正文的左右留白：按可读区真实宽度居中，不用整窗宽度。
double desktopReaderHorizontalPadding(
  double availableWidth, {
  bool twoColumns = false,
}) {
  final maxTextWidth = desktopReaderMaxContentWidth(
    availableWidth,
    twoColumns: twoColumns,
  );
  return math.max(32, (availableWidth - maxTextWidth) / 2);
}

/// 桌面滚轮翻页：把纵向滚轮增量累积成一页，并给触控板惯性留冷却。
///
/// PageView 是横向的，`Scrollable` 只消费 `scrollDelta.dx`，鼠标滚轮的
/// `dy` 会被整条链路丢掉，所以必须自己接管；页面里若还有可纵向滚动的
/// 子级（长图），它会先在 PointerSignalResolver 里吃掉事件，翻不动是预期。
/// 一次物理滚动只该翻一页，否则手指轻轻一划就连翻好几页。
class ReaderWheelPageTurner {
  ReaderWheelPageTurner({
    required this.turnPage,
    this.threshold = 60,
    this.turnCooldown = const Duration(milliseconds: 280),
    this.idleReset = const Duration(milliseconds: 180),
  });

  /// direction > 0 向后翻，< 0 向前翻。
  final void Function(int direction) turnPage;
  final double threshold;
  final Duration turnCooldown;
  final Duration idleReset;

  double _accum = 0;
  int? _lastTurnMs;
  Timer? _resetTimer;

  void handle(PointerScrollEvent event) {
    final horizontal = event.scrollDelta.dx.abs() > event.scrollDelta.dy.abs();
    final delta = horizontal ? -event.scrollDelta.dx : event.scrollDelta.dy;
    if (delta == 0) return;
    final now = event.timeStamp.inMilliseconds;
    if (_lastTurnMs != null &&
        now - _lastTurnMs! < turnCooldown.inMilliseconds) {
      _accum = 0;
      return;
    }
    if (_accum != 0 && _accum.sign != delta.sign) _accum = 0;
    _accum += delta;
    _resetTimer?.cancel();
    _resetTimer = Timer(idleReset, () => _accum = 0);
    if (_accum.abs() < threshold) return;
    final direction = _accum > 0 ? 1 : -1;
    _accum = 0;
    _lastTurnMs = now;
    turnPage(direction);
  }

  void reset() {
    _resetTimer?.cancel();
    _resetTimer = null;
    _accum = 0;
    _lastTurnMs = null;
  }
}

/// 把一段长正文按「可视区域 + 排版样式」切成若干页。
///
/// ═══════════════════════════════════════════════════════════════════════════
/// 为什么要自己切页
/// ═══════════════════════════════════════════════════════════════════════════
/// 微信读书那类阅读器是**分页**的：左右滑动翻页、底部显示「3/12」，
/// 而不是一条长列表上下滚。分页必须知道「这段文字在给定宽高下能排几行、
/// 每行多高」，这只有 `TextPainter` 能算准（中英混排、标点避头尾、
/// 行高 1.8 这类都不能用字数估算）。
///
/// ═══════════════════════════════════════════════════════════════════════════
/// 实现要点（踩过的坑）
/// ═══════════════════════════════════════════════════════════════════════════
/// 1. `LineMetrics` **不带字符索引**，所以不能直接拿行号换算切点。
/// 2. 用「上一行末尾坐标去 getPositionForOffset」推算切点会偏一行，
///    实测会出现某页高度 609 > 页高 600（渲染时被裁）。
/// 3. 可靠做法：**按整段排一次版，再从第一行开始一行行累加高度**，
///    累加到超过页高就把这一行**之前**的字符全部归为一页。
///    切点用「该行首字符」的偏移，由 `getPositionForOffset` 在该行
///    垂直中心、x=0 处取得——这个位置稳定落在行首。
/// 4. 最后用「拼回去等于原文」做兜底校验：万一某个切点算错，
///    宁可退化成整段一页，也不要静默丢字。
/// 5. **别整章一次排版**：无章节 TXT 一章就是整本书（上百万字符、几千页），
///    一次 layout 会占住几百 MB 并卡死 UI；`getPositionForOffset` 每行一次
///    也是几万次命中测试。现在按 [windowChars] 分段排版，探测只发生在
///    「页的首行」和「窗口衔接处」，拼页则天然是连续子串，不再做全文正则重拼。
class ReaderPaginator {
  /// 单次 `TextPainter` 覆盖的字符数。
  ///
  /// 窗口越大测量次数越少，但单次 layout 的停顿也越长；1.2 万字约 10~20 页，
  /// 在移动端是「一次几毫秒」的量级。
  static const int windowChars = 12000;

  /// 正文超过这个长度就走异步分页（分片 + 让帧），避免打开章节时整段卡死。
  static const int asyncPaginationThreshold = 40000;

  /// 把 [text] 切成每页一个字符串。
  ///
  /// - [size]：正文可视区域尺寸（已扣掉工具栏/安全区/内边距）
  /// - [style]：与最终渲染**完全一致**的文字样式（字号/行高/字族都要一致，
  ///   否则算出的换行与真实渲染不符，页面会出现半行或大段空白）
  /// - [textScale]：系统字体缩放因子
  ///
  /// 返回至少一页；空文本返回 `['']`，让 UI 不用处理空列表。
  static List<String> paginate({
    required String text,
    required Size size,
    required TextStyle style,
    double textScale = 1.0,
    TextScaler? scaler,
  }) {
    return paginateWithOffsets(
      text: text,
      size: size,
      style: style,
      textScale: textScale,
      scaler: scaler,
    ).map((page) => page.text).toList();
  }

  /// 返回每页正文及其在原文中的 UTF-16 起始偏移。
  static List<({String text, int startOffset})> paginateWithOffsets({
    required String text,
    required Size size,
    required TextStyle style,
    double textScale = 1.0,
    TextScaler? scaler,
  }) {
    final job = _TextPaginationJob(
      text: _normalizeLineBreaks(text),
      size: size,
      style: style,
      scaler: scaler ?? TextScaler.linear(textScale),
    );
    while (job.step()) {}
    return job.pages;
  }

  /// [paginateWithOffsets] 的分片版本：每切完一个窗口让一次事件循环，
  /// 大章节打开时界面仍能刷新（显示「正在分页」而不是整体冻结）。
  static Future<List<({String text, int startOffset})>>
  paginateWithOffsetsAsync({
    required String text,
    required Size size,
    required TextStyle style,
    double textScale = 1.0,
    TextScaler? scaler,
    bool Function()? isCancelled,
    void Function(double progress)? onProgress,
  }) async {
    final job = _TextPaginationJob(
      text: _normalizeLineBreaks(text),
      size: size,
      style: style,
      scaler: scaler ?? TextScaler.linear(textScale),
    );
    while (job.step()) {
      if (isCancelled?.call() ?? false) return const [];
      onProgress?.call(job.progress);
      await Future<void>.delayed(Duration.zero);
    }
    if (isCancelled?.call() ?? false) return const [];
    onProgress?.call(1);
    return job.pages;
  }

  static String _normalizeLineBreaks(String text) {
    // CRLF 必须保留两个码元，否则桌面选区偏移无法直接用于移动端分页。
    return text.replaceAll(RegExp(r'\r(?!\n)'), '\n');
  }

  /// 按 HTML 块高度切页，保留图片与标签；偏移仍以可见文本计。
  static List<({String text, int startOffset})> paginateHtmlWithOffsets({
    required String html,
    required Size size,
    required TextStyle style,
    double textScale = 1.0,
    TextScaler? scaler,
  }) {
    final job = _HtmlPaginationJob(
      html: html,
      size: size,
      style: style,
      scaler: scaler ?? TextScaler.linear(textScale),
    );
    while (job.step()) {}
    return job.finish();
  }

  /// [paginateHtmlWithOffsets] 的分片版本，作用同 [paginateWithOffsetsAsync]。
  static Future<List<({String text, int startOffset})>>
  paginateHtmlWithOffsetsAsync({
    required String html,
    required Size size,
    required TextStyle style,
    double textScale = 1.0,
    TextScaler? scaler,
    bool Function()? isCancelled,
    void Function(double progress)? onProgress,
  }) async {
    final job = _HtmlPaginationJob(
      html: html,
      size: size,
      style: style,
      scaler: scaler ?? TextScaler.linear(textScale),
    );
    while (job.step()) {
      if (isCancelled?.call() ?? false) return const [];
      onProgress?.call(job.progress);
      await Future<void>.delayed(Duration.zero);
    }
    if (isCancelled?.call() ?? false) return const [];
    onProgress?.call(1);
    return job.finish();
  }

  static String _serializeNode(dom.Node node) {
    if (node is dom.Element) return node.outerHtml;
    if (node is dom.Text) {
      return const HtmlEscape(HtmlEscapeMode.element).convert(node.data);
    }
    if (node is dom.Comment) return '<!--${node.data}-->';
    return node.toString();
  }

  static double _measureHtmlNode(
    dom.Node node, {
    required String visibleText,
    required Size size,
    required TextStyle style,
    required TextScaler scaler,
  }) {
    var height = 0.0;
    if (visibleText.isNotEmpty) {
      final painter = TextPainter(
        text: TextSpan(text: visibleText, style: style),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
      )..layout(maxWidth: size.width);
      height = painter.height;
      painter.dispose();
    }

    void addImages(dom.Node current) {
      if (current is dom.Element && current.localName == 'img') {
        height += _estimatedImageHeight(current, viewport: size);
      }
      for (final child in current.nodes) {
        addImages(child);
      }
    }

    addImages(node);
    if (node is dom.Element &&
        (node.localName == 'p' || node.localName == 'div') &&
        visibleText.isNotEmpty) {
      height += 16;
    }
    return height;
  }

  static double _estimatedImageHeight(
    dom.Element image, {
    required Size viewport,
  }) {
    double? parseLength(String? value, {bool percentWidth = false}) {
      if (value == null) return null;
      final match = RegExp(
        r'([0-9]+(?:\.[0-9]+)?)\s*(px|%)?',
      ).firstMatch(value);
      if (match == null) return null;
      final number = double.tryParse(match.group(1)!);
      if (number == null) return null;
      if (match.group(2) == '%') {
        return percentWidth ? viewport.width * number / 100 : null;
      }
      return number;
    }

    final inline = image.attributes['style'] ?? '';
    final width = parseLength(
      image.attributes['width'] ??
          RegExp(
            r'(?:^|;)\s*width\s*:\s*([^;]+)',
            caseSensitive: false,
          ).firstMatch(inline)?.group(1),
      percentWidth: true,
    );
    final height = parseLength(
      image.attributes['height'] ??
          RegExp(
            r'(?:^|;)\s*height\s*:\s*([^;]+)',
            caseSensitive: false,
          ).firstMatch(inline)?.group(1),
    );
    final estimated = height ?? width ?? viewport.width;
    return estimated.clamp(1.0, double.infinity);
  }

  /// 估算一页能放多少行（仅用于日志/调试，切页以 [paginate] 为准）
  static int estimateLinesPerPage({
    required Size size,
    required TextStyle style,
    double textScale = 1.0,
  }) {
    final probe = TextPainter(
      text: TextSpan(text: '字', style: style),
      textDirection: TextDirection.ltr,
      textScaler: TextScaler.linear(textScale),
    )..layout();
    final lineHeight = probe.height;
    probe.dispose();
    if (lineHeight <= 0) return 0;
    return (size.height / lineHeight).floor();
  }
}

/// 纯文本分页的窗口状态机：一次 [step] 处理一个窗口。
///
/// 窗口切点必须落在行首：窗口最后一行可能被窗口边界截断，所以把它留到下一个
/// 窗口从该行行首重新排版——贪心换行只看当前行，因此结果与整段一次排版一致。
class _TextPaginationJob {
  _TextPaginationJob({
    required this.text,
    required this.size,
    required this.style,
    required this.scaler,
  }) : length = text.length;

  final String text;
  final Size size;
  final TextStyle style;
  final TextScaler scaler;
  final int length;

  final List<({String text, int startOffset})> pages =
      <({String text, int startOffset})>[];

  int _windowStart = 0;
  int _pageStart = 0;
  double _pageHeight = 0;
  bool _pageHasLine = false;
  bool _done = false;

  double get progress =>
      length == 0 ? 1.0 : (_windowStart / length).clamp(0.0, 1.0);

  /// 处理一个窗口；返回 true 表示还有后续窗口。
  bool step() {
    if (_done) return false;
    if (length == 0) {
      pages.add((text: '', startOffset: 0));
      _done = true;
      return false;
    }
    if (size.width <= 0 || size.height <= 0) {
      pages.add((text: text, startOffset: 0));
      _done = true;
      return false;
    }
    if (_windowStart >= length) {
      _flush();
      _done = true;
      return false;
    }

    var windowEnd = math.min(
      _windowStart + ReaderPaginator.windowChars,
      length,
    );
    if (windowEnd < length) {
      final lastUnit = text.codeUnitAt(windowEnd - 1);
      // 不把代理对劈成两半，否则窗口末行会多出一个替换符
      if (lastUnit >= 0xD800 && lastUnit <= 0xDBFF) windowEnd -= 1;
    }

    TextPainter painter;
    List<LineMetrics> metrics;
    while (true) {
      painter = TextPainter(
        text: TextSpan(
          text: text.substring(_windowStart, windowEnd),
          style: style,
        ),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
      )..layout(maxWidth: size.width);
      metrics = painter.computeLineMetrics();
      // 只有一行说明这 1.2 万字都没能折行（超长无断点串），扩大窗口直到能切出完整行
      if (metrics.length > 1 || windowEnd >= length) break;
      painter.dispose();
      // 扩窗不可能不前进；走到这里时 windowEnd 严格小于 length
      windowEnd = math.min(windowEnd + ReaderPaginator.windowChars, length);
    }

    if (metrics.isEmpty) {
      painter.dispose();
      _windowStart = windowEnd;
      if (_windowStart >= length) {
        _flush();
        _done = true;
        return false;
      }
      return true;
    }

    // 窗口末行（窗口未覆盖到全文时）可能被截断，留给下一个窗口重新排版
    final completeLines = windowEnd >= length
        ? metrics.length
        : metrics.length - 1;
    int nextWindowStart = windowEnd;
    if (completeLines < metrics.length) {
      final last = metrics[completeLines];
      final local = _probeLineStart(painter, last);
      nextWindowStart = _windowStart + local;
    }

    for (var i = 0; i < completeLines; i++) {
      final line = metrics[i];
      if (_pageHasLine && _pageHeight + line.height > size.height + 0.5) {
        final local = _probeLineStart(painter, line);
        final abs = _windowStart + local.clamp(0, windowEnd - _windowStart);
        // 探测没前进时宁可让本页多一行，也不产出 0 字页
        if (abs > _pageStart) {
          pages.add((
            text: text.substring(_pageStart, abs).trimRight(),
            startOffset: _pageStart,
          ));
          _pageStart = abs;
          _pageHeight = 0;
          _pageHasLine = false;
        }
      }
      _pageHeight += line.height;
      _pageHasLine = true;
    }
    painter.dispose();

    if (nextWindowStart <= _windowStart) {
      // 极端排版（整段无断点）探测不前进：退化成整段一页，绝不死循环。
      pages
        ..clear()
        ..add((text: text, startOffset: 0));
      _done = true;
      return false;
    }
    _windowStart = nextWindowStart;
    if (_windowStart >= length) {
      _flush();
      _done = true;
      return false;
    }
    return true;
  }

  int _probeLineStart(TextPainter painter, LineMetrics line) {
    final probeY = line.baseline - line.ascent + line.height * 0.5;
    return painter.getPositionForOffset(Offset(0.5, probeY)).offset;
  }

  void _flush() {
    if (_pageStart < length) {
      pages.add((
        text: text.substring(_pageStart).trimRight(),
        startOffset: _pageStart,
      ));
      _pageStart = length;
    }
    if (pages.isEmpty) {
      pages.add((text: text, startOffset: 0));
    }
  }
}

/// HTML 分页的节点状态机：一次 [step] 处理一批节点，[finish] 产出并校验。
class _HtmlPaginationJob {
  _HtmlPaginationJob({
    required this.html,
    required this.size,
    required this.style,
    required this.scaler,
  }) {
    _nodes = size.width > 0 && size.height > 0
        ? html_parser.parseFragment(html).nodes.toList()
        : const <dom.Node>[];
  }

  static const int _nodesPerSlice = 24;

  final String html;
  final Size size;
  final TextStyle style;
  final TextScaler scaler;

  late final List<dom.Node> _nodes;
  int _index = 0;

  final List<({String text, int startOffset})> pages =
      <({String text, int startOffset})>[];
  final List<dom.Node> _current = <dom.Node>[];
  double _currentHeight = 0;
  int _pageOffset = 0;
  int _visibleOffset = 0;

  bool get _invalid =>
      html.isEmpty || size.width <= 0 || size.height <= 0 || _nodes.isEmpty;

  double get progress =>
      _invalid ? 1.0 : (_index / _nodes.length).clamp(0.0, 1.0);

  bool step() {
    if (_invalid) return false;
    final end = math.min(_index + _nodesPerSlice, _nodes.length);
    for (; _index < end; _index++) {
      final node = _nodes[_index];
      final chunk = ReaderPaginator._serializeNode(node);
      final analyzed = analyzeReaderHtml(chunk);
      final visibleLength = analyzed.map.text.length;
      final height = ReaderPaginator._measureHtmlNode(
        node,
        visibleText: analyzed.visibleText,
        size: size,
        style: style,
        scaler: scaler,
      );
      if (_current.isNotEmpty && _currentHeight + height > size.height + 0.5) {
        pages.add((
          text: _current.map(ReaderPaginator._serializeNode).join(),
          startOffset: _pageOffset,
        ));
        _current.clear();
        _currentHeight = 0;
        _pageOffset = _visibleOffset;
      }
      _current.add(node);
      _currentHeight += height;
      _visibleOffset += visibleLength;
    }
    return _index < _nodes.length;
  }

  List<({String text, int startOffset})> finish() {
    if (_invalid) {
      return <({String text, int startOffset})>[(text: html, startOffset: 0)];
    }
    if (_current.isNotEmpty) {
      pages.add((
        text: _current.map(ReaderPaginator._serializeNode).join(),
        startOffset: _pageOffset,
      ));
    }

    // 页数过多时逐页重解析校验本身就会卡住（几千页 × 整页 HTML）。
    // 页面是按连续节点切出来的，不丢节点；这里只对常规章节做兜底校验，
    // 否则一旦校验失败退化成「整章一页」反而更糟。
    if (pages.length > 200) return pages;

    final expected = ReaderHtmlTextMap.fromHtml(html).text;
    final actual = pages
        .map((page) => ReaderHtmlTextMap.fromHtml(page.text).text)
        .join();
    if (actual != expected) {
      return <({String text, int startOffset})>[(text: html, startOffset: 0)];
    }
    return pages;
  }
}
