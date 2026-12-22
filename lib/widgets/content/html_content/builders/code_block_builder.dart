import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:app_icons/app_icons.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:re_highlight/styles/github.dart';
import 'package:re_highlight/styles/github-dark.dart';
import 'package:visibility_detector/visibility_detector.dart';
import '../../../../pages/image_viewer_page.dart';
import '../../../../services/highlighter_service.dart';
import '../../../../services/app_cache_manager.dart';
import '../../../../services/toast_service.dart';
import '../../../../utils/code_selection_context.dart';
import '../../lazy_load_scope.dart';
import '../../virtualized_code_view.dart';
import '../../../../l10n/s.dart';

/// 切换到 [VirtualizedCodeView] 的行数阈值。
const int kVirtualizedCodeLineThreshold = 40;

/// 切换到 [VirtualizedCodeView] 的字符数阈值。
const int kVirtualizedCodeCharThreshold = 2500;

/// 单次语法高亮的最大字符长度（避免超长文本阻塞 Isolate）。
const int _kMaxHighlightLength = 200000;

bool _shouldVirtualizeCode(int lineCount, int charLength) {
  return lineCount >= kVirtualizedCodeLineThreshold ||
      charLength >= kVirtualizedCodeCharThreshold;
}

/// 构建代码块
Widget buildCodeBlock({
  required BuildContext context,
  required ThemeData theme,
  required dynamic codeElement,
  bool screenshotMode = false,
}) {
  final className = codeElement.className as String;
  // 检测 mermaid 代码块
  if (className.contains('lang-mermaid')) {
    return _MermaidWidget(
      codeElement: codeElement,
      screenshotMode: screenshotMode,
    );
  }
  return _CodeBlockWidget(
    codeElement: codeElement,
    screenshotMode: screenshotMode,
  );
}

bool _isAnsiCodeClass(String className) {
  return RegExp(r'(^|\s)(?:lang|language)-ansi(\s|$)').hasMatch(className);
}

String _displayLanguageFromClass(String className) {
  final match = RegExp(r'(?:lang|language)-([\w-]+)').firstMatch(className);
  return match == null ? 'TEXT' : match.group(1)!.toUpperCase();
}

TextSpan _buildAnsiTextSpan(
  String text,
  TextStyle baseStyle, {
  required Color defaultForeground,
  required Color defaultBackground,
}) {
  final spans = <TextSpan>[];
  final state = _AnsiTextState();
  final pattern = RegExp('\x1B\\[([0-9;]*)m');
  var cursor = 0;

  for (final match in pattern.allMatches(text)) {
    if (match.start > cursor) {
      spans.add(
        TextSpan(
          text: text.substring(cursor, match.start),
          style: state.toTextStyle(
            baseStyle,
            defaultForeground: defaultForeground,
            defaultBackground: defaultBackground,
          ),
        ),
      );
    }

    final rawCodes = match.group(1);
    final codes = (rawCodes == null || rawCodes.isEmpty)
        ? <int>[0]
        : rawCodes.split(';').map((code) => int.tryParse(code) ?? 0).toList();
    _applyAnsiCodes(state, codes);
    cursor = match.end;
  }

  if (cursor < text.length) {
    spans.add(
      TextSpan(
        text: text.substring(cursor),
        style: state.toTextStyle(
          baseStyle,
          defaultForeground: defaultForeground,
          defaultBackground: defaultBackground,
        ),
      ),
    );
  }

  return TextSpan(style: baseStyle, children: spans);
}

void _applyAnsiCodes(_AnsiTextState state, List<int> codes) {
  if (codes.isEmpty) {
    state.reset();
    return;
  }

  for (var i = 0; i < codes.length; i++) {
    final code = codes[i];
    switch (code) {
      case 0:
        state.reset();
      case 1:
        state.bold = true;
      case 2:
        state.dim = true;
      case 3:
        state.italic = true;
      case 4:
        state.underline = true;
      case 7:
        state.inverse = true;
      case 22:
        state
          ..bold = false
          ..dim = false;
      case 23:
        state.italic = false;
      case 24:
        state.underline = false;
      case 27:
        state.inverse = false;
      case 39:
        state.foreground = null;
      case 49:
        state.background = null;
      case >= 30 && <= 37:
        state.foreground = _ansiBasicColor(code - 30, bright: false);
      case >= 40 && <= 47:
        state.background = _ansiBasicColor(code - 40, bright: false);
      case >= 90 && <= 97:
        state.foreground = _ansiBasicColor(code - 90, bright: true);
      case >= 100 && <= 107:
        state.background = _ansiBasicColor(code - 100, bright: true);
      case 38:
        final parsed = _parseExtendedAnsiColor(codes, i);
        if (parsed != null) {
          state.foreground = parsed.color;
          i = parsed.nextIndex;
        }
      case 48:
        final parsed = _parseExtendedAnsiColor(codes, i);
        if (parsed != null) {
          state.background = parsed.color;
          i = parsed.nextIndex;
        }
    }
  }
}

({Color color, int nextIndex})? _parseExtendedAnsiColor(
  List<int> codes,
  int start,
) {
  if (start + 2 >= codes.length) return null;
  final mode = codes[start + 1];
  if (mode == 5) {
    return (color: _ansi256Color(codes[start + 2]), nextIndex: start + 2);
  }
  if (mode == 2 && start + 4 < codes.length) {
    return (
      color: Color.fromARGB(
        255,
        codes[start + 2].clamp(0, 255).toInt(),
        codes[start + 3].clamp(0, 255).toInt(),
        codes[start + 4].clamp(0, 255).toInt(),
      ),
      nextIndex: start + 4,
    );
  }
  return null;
}

Color _ansiBasicColor(int index, {required bool bright}) {
  const normal = <Color>[
    Color(0xff1f2328),
    Color(0xffd1242f),
    Color(0xff1a7f37),
    Color(0xff9a6700),
    Color(0xff0969da),
    Color(0xff8250df),
    Color(0xff1b7c83),
    Color(0xffe6edf3),
  ];
  const vivid = <Color>[
    Color(0xff57606a),
    Color(0xffff7b72),
    Color(0xff7ee787),
    Color(0xffffd33d),
    Color(0xff79c0ff),
    Color(0xffd2a8ff),
    Color(0xff56d4dd),
    Color(0xffffffff),
  ];
  return (bright ? vivid : normal)[index.clamp(0, 7).toInt()];
}

Color _ansi256Color(int code) {
  final value = code.clamp(0, 255).toInt();
  if (value < 16) {
    return _ansiBasicColor(value % 8, bright: value >= 8);
  }
  if (value >= 232) {
    final level = 8 + (value - 232) * 10;
    return Color.fromARGB(255, level, level, level);
  }

  final cube = value - 16;
  int channel(int n) {
    final level = (cube ~/ n) % 6;
    return level == 0 ? 0 : 55 + level * 40;
  }

  return Color.fromARGB(255, channel(36), channel(6), channel(1));
}

class _AnsiTextState {
  Color? foreground;
  Color? background;
  bool bold = false;
  bool dim = false;
  bool italic = false;
  bool underline = false;
  bool inverse = false;

  void reset() {
    foreground = null;
    background = null;
    bold = false;
    dim = false;
    italic = false;
    underline = false;
    inverse = false;
  }

  TextStyle toTextStyle(
    TextStyle baseStyle, {
    required Color defaultForeground,
    required Color defaultBackground,
  }) {
    var fg = foreground ?? defaultForeground;
    var bg = background;
    if (dim) fg = fg.withValues(alpha: 0.65);
    if (inverse) {
      final originalFg = fg;
      fg = bg ?? defaultBackground;
      bg = originalFg;
    }

    return baseStyle.copyWith(
      color: fg,
      backgroundColor: bg,
      fontWeight: bold ? FontWeight.w700 : FontWeight.normal,
      fontStyle: italic ? FontStyle.italic : FontStyle.normal,
      decoration: underline ? TextDecoration.underline : TextDecoration.none,
    );
  }
}

class _CodeBlockWidget extends StatefulWidget {
  final dynamic codeElement;
  final bool screenshotMode;
  const _CodeBlockWidget({
    required this.codeElement,
    this.screenshotMode = false,
  });

  @override
  State<_CodeBlockWidget> createState() => _CodeBlockWidgetState();
}

class _PackedCodeSpans {
  const _PackedCodeSpans({
    required this.plainText,
    required this.spans,
    required this.styleTable,
  });

  final String plainText;
  final Uint32List? spans;
  final List<TextStyle?> styleTable;
}

_PackedCodeSpans _buildAnsiPackedSpans(
  String text, {
  required Color defaultForeground,
  required Color defaultBackground,
}) {
  final buffer = StringBuffer();
  final rawSpans = <int>[];
  final styleTable = <TextStyle>[];
  final styleIndex = <TextStyle, int>{};
  final state = _AnsiTextState();
  final pattern = RegExp('\x1B\\[([0-9;]*)m');
  var cursor = 0;
  var outOffset = 0;

  void appendSegment(String segment) {
    if (segment.isEmpty) return;
    final len = segment.length;
    final style = state.toTextStyle(
      const TextStyle(),
      defaultForeground: defaultForeground,
      defaultBackground: defaultBackground,
    );
    final slot = styleIndex.putIfAbsent(style, () {
      styleTable.add(style);
      return styleTable.length - 1;
    });
    if (rawSpans.length >= 3 &&
        rawSpans[rawSpans.length - 1] == slot &&
        rawSpans[rawSpans.length - 3] + rawSpans[rawSpans.length - 2] ==
            outOffset) {
      rawSpans[rawSpans.length - 2] += len;
    } else {
      rawSpans
        ..add(outOffset)
        ..add(len)
        ..add(slot);
    }
    buffer.write(segment);
    outOffset += len;
  }

  for (final match in pattern.allMatches(text)) {
    if (match.start > cursor) {
      appendSegment(text.substring(cursor, match.start));
    }

    final rawCodes = match.group(1);
    final codes = (rawCodes == null || rawCodes.isEmpty)
        ? <int>[0]
        : rawCodes.split(';').map((code) => int.tryParse(code) ?? 0).toList();
    _applyAnsiCodes(state, codes);
    cursor = match.end;
  }

  if (cursor < text.length) {
    appendSegment(text.substring(cursor));
  }

  return _PackedCodeSpans(
    plainText: buffer.toString(),
    spans: rawSpans.isEmpty ? null : Uint32List.fromList(rawSpans),
    styleTable: styleTable,
  );
}

_PackedCodeSpans? _tokensToPackedSpans(
  String code,
  List<HighlightToken> tokens, {
  required bool isDark,
}) {
  final theme = isDark ? githubDarkTheme : githubTheme;
  final rawSpans = <int>[];
  final styleTable = <TextStyle>[];
  final styleIndex = <TextStyle, int>{};
  final styleStack = <TextStyle?>[];
  final codeLen = code.length;
  var cursor = 0;

  for (final token in tokens) {
    switch (token.type) {
      case 'text':
        final content = token.content;
        if (content == null || content.isEmpty) break;
        final len = content.length;
        if (cursor + len > codeLen) return null;
        final activeStyle = styleStack.isEmpty ? null : styleStack.last;
        if (activeStyle != null) {
          final slot = styleIndex.putIfAbsent(activeStyle, () {
            styleTable.add(activeStyle);
            return styleTable.length - 1;
          });
          if (rawSpans.length >= 3 &&
              rawSpans[rawSpans.length - 1] == slot &&
              rawSpans[rawSpans.length - 3] + rawSpans[rawSpans.length - 2] ==
                  cursor) {
            rawSpans[rawSpans.length - 2] += len;
          } else {
            rawSpans
              ..add(cursor)
              ..add(len)
              ..add(slot);
          }
        }
        cursor += len;
        break;
      case 'open':
        final scopeStyle = theme[token.scope];
        final parentStyle = styleStack.isEmpty ? null : styleStack.last;
        styleStack.add(
          scopeStyle == null
              ? parentStyle
              : (parentStyle == null
                    ? scopeStyle
                    : parentStyle.merge(scopeStyle)),
        );
        break;
      case 'close':
        if (styleStack.isNotEmpty) {
          styleStack.removeLast();
        }
        break;
    }
  }

  if (cursor != codeLen) return null;
  return _PackedCodeSpans(
    plainText: code,
    spans: rawSpans.isEmpty ? null : Uint32List.fromList(rawSpans),
    styleTable: styleTable,
  );
}

class _CodeBlockWidgetState extends State<_CodeBlockWidget> {
  static const double _kCollapsedMaxHeight = 400.0;
  static const double _kCodePadding = 12.0;
  static const double _kVerticalPadding = _kCodePadding * 2;
  static const Color _kAnsiDefaultForeground = Color(0xffe6edf3);
  static const Color _kAnsiDefaultBackground = Color(0xff282c34);

  final _vController = ScrollController();
  final _hController = ScrollController();
  final _lineNumberVController = ScrollController();
  List<HighlightToken>? _tokens;

  String? _cachedSourceText;
  String? _cachedSourceClassName;
  String? _cachedDisplayText;
  CodeLineIndex? _cachedLineIndex;
  _PackedCodeSpans? _cachedAnsiPacked;
  _PackedCodeSpans? _cachedHighlightPacked;
  List<HighlightToken>? _cachedHighlightTokens;
  bool? _cachedHighlightIsDark;

  @override
  void initState() {
    super.initState();
    _loadHighlight();
    // 同步行号和代码的垂直滚动（短代码块路径使用）
    _vController.addListener(_syncLineNumberScroll);
  }

  @override
  void didUpdateWidget(_CodeBlockWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldText = oldWidget.codeElement.text as String;
    final newText = widget.codeElement.text as String;
    final oldClass = oldWidget.codeElement.className as String;
    final newClass = widget.codeElement.className as String;
    if (oldText != newText || oldClass != newClass) {
      _tokens = null;
      _cachedSourceText = null;
      _cachedSourceClassName = null;
      _cachedDisplayText = null;
      _cachedLineIndex = null;
      _cachedAnsiPacked = null;
      _cachedHighlightPacked = null;
      _cachedHighlightTokens = null;
      _cachedHighlightIsDark = null;
      _loadHighlight();
    }
  }

  @override
  void dispose() {
    _vController.removeListener(_syncLineNumberScroll);
    _vController.dispose();
    _hController.dispose();
    _lineNumberVController.dispose();
    super.dispose();
  }

  void _syncLineNumberScroll() {
    if (_lineNumberVController.hasClients) {
      _lineNumberVController.jumpTo(_vController.offset);
    }
  }

  String get _code {
    var text = widget.codeElement.text as String;
    // 当 .text 为空时（如未转义的 SVG/HTML 标签被解析为实际元素，文本内容丢失），
    // 回退到 innerHtml 并解码 HTML 实体
    if (text.trim().isEmpty) {
      text = _decodeHtmlEntities(widget.codeElement.innerHtml as String);
    }
    // 去掉末尾换行符，避免多出空行
    return text.endsWith('\n') ? text.substring(0, text.length - 1) : text;
  }

  /// 解码常见 HTML 实体
  static String _decodeHtmlEntities(String html) {
    return html
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&apos;', "'")
        .replaceAll('&amp;', '&'); // &amp; 必须最后解码
  }

  void _ensureVirtualCache(String text, String className, bool isAnsi) {
    if (_cachedSourceText == text &&
        _cachedSourceClassName == className &&
        _cachedLineIndex != null) {
      return;
    }
    _cachedSourceText = text;
    _cachedSourceClassName = className;
    if (isAnsi) {
      _cachedAnsiPacked = _buildAnsiPackedSpans(
        text,
        defaultForeground: _kAnsiDefaultForeground,
        defaultBackground: _kAnsiDefaultBackground,
      );
      _cachedDisplayText = _cachedAnsiPacked!.plainText;
    } else {
      _cachedAnsiPacked = null;
      _cachedDisplayText = text;
    }
    _cachedLineIndex = CodeLineIndex.build(_cachedDisplayText!);
    _cachedHighlightPacked = null;
    _cachedHighlightTokens = null;
    _cachedHighlightIsDark = null;
  }

  _PackedCodeSpans? _obtainHighlightPacked(String text, bool isDark) {
    final tokens = _tokens;
    if (tokens == null) return null;
    if (identical(_cachedHighlightTokens, tokens) &&
        _cachedHighlightIsDark == isDark) {
      return _cachedHighlightPacked;
    }
    _cachedHighlightTokens = tokens;
    _cachedHighlightIsDark = isDark;
    _cachedHighlightPacked = _tokensToPackedSpans(text, tokens, isDark: isDark);
    return _cachedHighlightPacked;
  }

  Future<void> _loadHighlight() async {
    final text = _code;
    final className = widget.codeElement.className as String;
    if (text.isEmpty ||
        text.length > _kMaxHighlightLength ||
        _isAnsiCodeClass(className)) {
      return;
    }
    String? language;
    if (className.isNotEmpty) {
      final match = RegExp(r'(?:lang|language)-([\w-]+)').firstMatch(className);
      if (match != null) {
        language = match.group(1);
      }
    }
    try {
      final tokens = await HighlighterService.instance.highlightAsync(
        text,
        language: language,
      );
      if (mounted && _code == text) {
        setState(() => _tokens = tokens);
      }
    } catch (e) {
      // 高亮失败
    }
  }

  @override
  Widget build(BuildContext context) {
    try {
      final text = _code;
      final className = widget.codeElement.className as String;
      final theme = Theme.of(context);
      final isDark = theme.brightness == Brightness.dark;
      final isAnsi = _isAnsiCodeClass(className);

      final displayLanguage = _displayLanguageFromClass(className);

      final bgColor = isDark
          ? const Color(0xff282a36)
          : isAnsi
          ? _kAnsiDefaultBackground
          : const Color(0xfff6f8fa);
      final borderColor = theme.colorScheme.outlineVariant.withValues(
        alpha: 0.3,
      );
      final thumbColor = (isDark ? Colors.white : Colors.black).withValues(
        alpha: 0.15,
      );
      final lineNumberColor = isDark
          ? Colors.white.withValues(alpha: 0.35)
          : Colors.black.withValues(alpha: 0.35);

      // 使用预加载的字体样式，避免字体加载导致高度跳动
      final baseStyle = HighlighterService.instance.firaCodeStyle;
      final lines = _shouldVirtualizeCode(
        1,
        text.length,
      )
          ? null
          : text.split('\n');
      final int lineCount;
      if (lines == null) {
        _ensureVirtualCache(text, className, isAnsi);
        lineCount = _cachedLineIndex!.lineCount;
      } else {
        lineCount = lines.length;
      }
      final useVirtualization =
          !widget.screenshotMode && _shouldVirtualizeCode(lineCount, text.length);

      final padWidth = lineCount.toString().length;
      final lineNumberWidth = padWidth * 9.0 + 24;

      // 预估代码区域高度：行高(13*1.5=19.5) * 行数 + padding(24)
      const lineHeight = 13.0 * 1.5;
      final contentHeight = lineCount * lineHeight + _kVerticalPadding;
      // 短代码不需要垂直滚动
      final needsVerticalScroll = contentHeight > _kCollapsedMaxHeight;
      final estimatedHeight = widget.screenshotMode
          ? contentHeight
          : contentHeight.clamp(0.0, _kCollapsedMaxHeight);

      void recordCodeSelectionContext() {
        scheduleMicrotask(() {
          CodeSelectionContextTracker.instance.set(
            CodeSelectionContext(language: displayLanguage.toLowerCase()),
          );
        });
      }

      // 构建代码区域（长代码走 VirtualizedCodeView，短代码及截图模式保留 Text.rich）
      Widget buildCodeArea() {
        // 截图模式：隐藏行号（自动换行后行号对不上），代码自动换行，不限制高度
        if (widget.screenshotMode) {
          final codeSpan = isAnsi
              ? _buildAnsiTextSpan(
                  text,
                  baseStyle,
                  defaultForeground: _kAnsiDefaultForeground,
                  defaultBackground: _kAnsiDefaultBackground,
                )
              : _tokens != null
              ? HighlighterService.instance.tokensToSpan(
                  _tokens!,
                  isDark: isDark,
                  baseStyle: baseStyle,
                )
              : TextSpan(text: text, style: baseStyle);

          return Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (_) => recordCodeSelectionContext(),
            child: Padding(
              padding: const EdgeInsets.all(_kCodePadding),
              child: Text.rich(codeSpan, softWrap: true),
            ),
          );
        }

        if (useVirtualization) {
          _ensureVirtualCache(text, className, isAnsi);
          final lineIndex = _cachedLineIndex!;
          final displayText = _cachedDisplayText!;
          final textScaler = MediaQuery.textScalerOf(context);
          final effectiveBaseStyle = isAnsi
              ? baseStyle.copyWith(color: _kAnsiDefaultForeground)
              : baseStyle;
          final measuredLineHeight = VirtualizedCodeMetrics.measureLineHeight(
            effectiveBaseStyle,
            textScaler,
          );
          final virtualContentHeight =
              lineIndex.lineCount * measuredLineHeight + _kVerticalPadding;
          final virtualNeedsVerticalScroll =
              virtualContentHeight > _kCollapsedMaxHeight;
          final virtualHeight = virtualContentHeight.clamp(
            0.0,
            _kCollapsedMaxHeight,
          );
          final packed = isAnsi
              ? _cachedAnsiPacked
              : _obtainHighlightPacked(text, isDark);

          return LayoutBuilder(
            builder: (context, constraints) {
              final availableCodeWidth = constraints.maxWidth.isFinite
                  ? math.max(
                      1.0,
                      constraints.maxWidth -
                          lineNumberWidth -
                          _kCodePadding * 2 -
                          2.0,
                    )
                  : 320.0;

              final codeContent = RawScrollbar(
                controller: _hController,
                thumbVisibility: false,
                thickness: 4,
                padding: const EdgeInsets.only(left: 2, right: 2, bottom: 4),
                radius: const Radius.circular(2),
                thumbColor: thumbColor,
                child: SingleChildScrollView(
                  controller: _hController,
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.all(_kCodePadding),
                  child: VirtualizedCodeView(
                    code: displayText,
                    lineIndex: lineIndex,
                    spans: packed?.spans,
                    styleTable: packed?.styleTable ?? const [],
                    baseStyle: effectiveBaseStyle,
                    lineHeight: measuredLineHeight,
                    minWidth: availableCodeWidth,
                  ),
                ),
              );

              final scrollableCode = virtualNeedsVerticalScroll
                  ? RawScrollbar(
                      controller: _vController,
                      thumbVisibility: false,
                      thickness: 4,
                      radius: const Radius.circular(2),
                      padding: const EdgeInsets.only(
                        right: 2,
                        top: 2,
                        bottom: 2,
                      ),
                      thumbColor: thumbColor,
                      child: SingleChildScrollView(
                        controller: _vController,
                        scrollDirection: Axis.vertical,
                        child: codeContent,
                      ),
                    )
                  : codeContent;

              return SizedBox(
                height: virtualHeight,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // 虚拟化行号列（仅绘制可视行号，避免构建超长行号 TextSpan）
                    Container(
                      width: lineNumberWidth,
                      decoration: BoxDecoration(
                        border: Border(right: BorderSide(color: borderColor)),
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.02)
                            : Colors.black.withValues(alpha: 0.02),
                      ),
                      child: SelectionContainer.disabled(
                        child: RepaintBoundary(
                          child: VirtualizedLineNumberGutter(
                            lineCount: lineIndex.lineCount,
                            lineHeight: measuredLineHeight,
                            width: lineNumberWidth,
                            textStyle: effectiveBaseStyle.copyWith(
                              color: lineNumberColor,
                            ),
                            verticalPadding: _kCodePadding,
                            collapsedViewportHeight: virtualNeedsVerticalScroll
                                ? _kCollapsedMaxHeight
                                : null,
                            collapsedScrollController:
                                virtualNeedsVerticalScroll
                                ? _vController
                                : null,
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: Listener(
                        behavior: HitTestBehavior.translucent,
                        onPointerDown: (_) => recordCodeSelectionContext(),
                        child: scrollableCode,
                      ),
                    ),
                  ],
                ),
              );
            },
          );
        }

        final codeSpan = isAnsi
            ? _buildAnsiTextSpan(
                text,
                baseStyle,
                defaultForeground: _kAnsiDefaultForeground,
                defaultBackground: _kAnsiDefaultBackground,
              )
            : _tokens != null
            ? HighlighterService.instance.tokensToSpan(
                _tokens!,
                isDark: isDark,
                baseStyle: baseStyle,
              )
            : TextSpan(text: text, style: baseStyle);

        return SizedBox(
          height: estimatedHeight,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 固定的行号列
              Container(
                width: lineNumberWidth,
                decoration: BoxDecoration(
                  border: Border(right: BorderSide(color: borderColor)),
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.02)
                      : Colors.black.withValues(alpha: 0.02),
                ),
                child: SelectionContainer.disabled(
                  child: ScrollConfiguration(
                    behavior: ScrollConfiguration.of(
                      context,
                    ).copyWith(scrollbars: false),
                    child: SingleChildScrollView(
                      controller: _lineNumberVController,
                      physics: const NeverScrollableScrollPhysics(),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: _kCodePadding,
                          horizontal: 8,
                        ),
                        child: Text(
                          List.generate(
                            lineCount,
                            (i) => (i + 1).toString().padLeft(padWidth),
                          ).join('\n'),
                          style: baseStyle.copyWith(color: lineNumberColor),
                          textAlign: TextAlign.right,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              // 可滚动的代码内容
              Expanded(
                child: Listener(
                  behavior: HitTestBehavior.translucent,
                  onPointerDown: (_) => recordCodeSelectionContext(),
                  child: RawScrollbar(
                    controller: _vController,
                    thumbVisibility: false,
                    thickness: 4,
                    radius: const Radius.circular(2),
                    padding: const EdgeInsets.only(right: 2, top: 2, bottom: 2),
                    thumbColor: thumbColor,
                    child: SingleChildScrollView(
                      controller: _vController,
                      scrollDirection: Axis.vertical,
                      // 短代码禁止垂直滚动，避免预估高度与实际高度微小误差导致的滑动
                      physics: needsVerticalScroll
                          ? null
                          : const NeverScrollableScrollPhysics(),
                      child: RawScrollbar(
                        controller: _hController,
                        thumbVisibility: false,
                        thickness: 4,
                        padding: const EdgeInsets.only(
                          left: 2,
                          right: 2,
                          bottom: 4,
                        ),
                        radius: const Radius.circular(2),
                        thumbColor: thumbColor,
                        child: SingleChildScrollView(
                          controller: _hController,
                          scrollDirection: Axis.horizontal,
                          child: Padding(
                            padding: const EdgeInsets.all(_kCodePadding),
                            child: Text.rich(codeSpan, softWrap: false),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      }

      return Container(
        margin: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8),
          color: bgColor,
          border: Border.all(color: borderColor),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 头部工具栏
              Container(
                height: 32,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.05)
                      : Colors.black.withValues(alpha: 0.03),
                  border: Border(bottom: BorderSide(color: borderColor)),
                ),
                child: SelectionContainer.disabled(
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        displayLanguage,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: theme.colorScheme.onSurface.withValues(
                            alpha: 0.6,
                          ),
                        ),
                      ),
                      InkWell(
                        onTap: () {
                          Clipboard.setData(ClipboardData(text: text));
                          ToastService.showSuccess(S.current.common_codeCopied);
                        },
                        borderRadius: BorderRadius.circular(4),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 2,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Symbols.content_copy_rounded,
                                size: 14,
                                color: theme.colorScheme.onSurface.withValues(
                                  alpha: 0.6,
                                ),
                              ),
                              const SizedBox(width: 4),
                              Text(
                                S.current.common_copy,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: theme.colorScheme.onSurface.withValues(
                                    alpha: 0.6,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              // 代码区域
              buildCodeArea(),
            ],
          ),
        ),
      );
    } catch (e, stackTrace) {
      debugPrint(
        '=== Code Block Error ===\nError: $e\nStackTrace: $stackTrace',
      );
      final theme = Theme.of(context);
      return Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: theme.colorScheme.errorContainer,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          S.current.codeBlock_renderFailed(e.toString()),
          style: TextStyle(color: theme.colorScheme.onErrorContainer),
        ),
      );
    }
  }
}

/// Mermaid 图表组件 - 使用 mermaid.ink 服务端渲染
class _MermaidWidget extends StatefulWidget {
  final dynamic codeElement;
  final bool screenshotMode;
  const _MermaidWidget({
    required this.codeElement,
    this.screenshotMode = false,
  });

  @override
  State<_MermaidWidget> createState() => _MermaidWidgetState();
}

class _MermaidWidgetState extends State<_MermaidWidget>
    with SingleTickerProviderStateMixin {
  bool _showCode = false;
  bool _shouldLoad = false;
  bool _initialized = false;
  int _retryCount = 0;
  final _vController = ScrollController();
  final _hController = ScrollController();
  AnimationController? _shimmerController;

  String get _cacheKey {
    final text = widget.codeElement.text as String;
    return 'mermaid-${text.hashCode}';
  }

  @override
  void initState() {
    super.initState();
    _shimmerController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1500),
    )..repeat();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_initialized) {
      _initialized = true;
      // 截图模式下直接加载，跳过懒加载
      if (widget.screenshotMode || LazyLoadScope.isLoaded(context, _cacheKey)) {
        _shouldLoad = true;
        _shimmerController?.stop();
      }
    }
  }

  @override
  void dispose() {
    _vController.dispose();
    _hController.dispose();
    _shimmerController?.dispose();
    super.dispose();
  }

  void _triggerLoad() {
    if (!_shouldLoad) {
      LazyLoadScope.markLoaded(context, _cacheKey);
      setState(() => _shouldLoad = true);
    }
  }

  String _buildMermaidInkUrl(String code, bool isDark, {int? width}) {
    final encoded = base64Url.encode(utf8.encode(code));
    final theme = isDark ? 'dark' : 'default';
    final bgColor = isDark ? '282a36' : 'f6f8fa';
    var url = 'https://mermaid.ink/img/$encoded?theme=$theme&bgColor=$bgColor';
    if (width != null) url += '&width=$width';
    return url;
  }

  void _retry() {
    setState(() => _retryCount++);
  }

  Widget _buildShimmerPlaceholder(ThemeData theme, {bool withMargin = true}) {
    final controller = _shimmerController;
    if (controller == null) return const SizedBox(height: 100);

    return AnimatedBuilder(
      animation: controller,
      builder: (context, child) {
        return Container(
          height: 100,
          margin: withMargin ? const EdgeInsets.all(12) : null,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            gradient: LinearGradient(
              begin: Alignment(-1.0 + 2.0 * controller.value, 0),
              end: Alignment(-0.5 + 2.0 * controller.value, 0),
              colors: [
                theme.colorScheme.surfaceContainerHighest.withValues(
                  alpha: 0.3,
                ),
                theme.colorScheme.surfaceContainerHighest.withValues(
                  alpha: 0.6,
                ),
                theme.colorScheme.surfaceContainerHighest.withValues(
                  alpha: 0.3,
                ),
              ],
              stops: const [0.0, 0.5, 1.0],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = widget.codeElement.text as String;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final bgColor = isDark ? const Color(0xff282a36) : const Color(0xfff6f8fa);
    final borderColor = theme.colorScheme.outlineVariant.withValues(alpha: 0.3);
    final thumbColor = (isDark ? Colors.white : Colors.black).withValues(
      alpha: 0.15,
    );
    final imageUrl = _buildMermaidInkUrl(text, isDark);

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        color: bgColor,
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 工具栏
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: borderColor)),
            ),
            child: Row(
              children: [
                InkWell(
                  onTap: () => setState(() => _showCode = !_showCode),
                  borderRadius: BorderRadius.circular(4),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _showCode ? Symbols.auto_graph_rounded : Symbols.code_rounded,
                          size: 16,
                          color: theme.colorScheme.onSurface.withValues(
                            alpha: 0.7,
                          ),
                        ),
                        const SizedBox(width: 4),
                        Text(
                          _showCode
                              ? S.current.codeBlock_chart
                              : S.current.codeBlock_code,
                          style: TextStyle(
                            fontSize: 12,
                            color: theme.colorScheme.onSurface.withValues(
                              alpha: 0.7,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const Spacer(),
                InkWell(
                  onTap: () {
                    Clipboard.setData(ClipboardData(text: text));
                    ToastService.showSuccess(S.current.common_codeCopied);
                  },
                  borderRadius: BorderRadius.circular(4),
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: Icon(
                      Symbols.content_copy_rounded,
                      size: 16,
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
                    ),
                  ),
                ),
              ],
            ),
          ),
          // 内容区域
          ClipRRect(
            borderRadius: const BorderRadius.only(
              bottomLeft: Radius.circular(8),
              bottomRight: Radius.circular(8),
            ),
            child: _showCode
                ? widget.screenshotMode
                      // 截图模式：不限制高度，不用 ScrollView，代码自动换行
                      ? Padding(
                          padding: const EdgeInsets.all(12),
                          child: HighlighterService.instance.buildHighlightView(
                            text,
                            language: 'mermaid',
                            isDark: isDark,
                            backgroundColor: Colors.transparent,
                            padding: EdgeInsets.zero,
                          ),
                        )
                      : ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: 400),
                          child: RawScrollbar(
                            controller: _vController,
                            thumbVisibility: false,
                            thickness: 4,
                            radius: const Radius.circular(2),
                            thumbColor: thumbColor,
                            child: SingleChildScrollView(
                              controller: _vController,
                              child: RawScrollbar(
                                controller: _hController,
                                thumbVisibility: false,
                                thickness: 4,
                                thumbColor: thumbColor,
                                child: SingleChildScrollView(
                                  controller: _hController,
                                  scrollDirection: Axis.horizontal,
                                  child: HighlighterService.instance
                                      .buildHighlightView(
                                        text,
                                        language: 'mermaid',
                                        isDark: isDark,
                                        backgroundColor: Colors.transparent,
                                        padding: const EdgeInsets.all(12),
                                      ),
                                ),
                              ),
                            ),
                          ),
                        )
                : _shouldLoad
                ? GestureDetector(
                    onTap: () {
                      final hdUrl = _buildMermaidInkUrl(
                        text,
                        isDark,
                        width: 2000,
                      );
                      ImageViewerPage.open(context, hdUrl, enableShare: true);
                    },
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: CachedNetworkImage(
                        key: ValueKey('$imageUrl-$_retryCount'),
                        imageUrl: imageUrl,
                        cacheManager: ExternalImageCacheManager(),
                        fit: BoxFit.contain,
                        placeholder: (context, url) =>
                            _buildShimmerPlaceholder(theme, withMargin: false),
                        errorWidget: (context, url, error) => Container(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Symbols.error_rounded,
                                color: theme.colorScheme.error,
                              ),
                              const SizedBox(height: 8),
                              Text(
                                S.current.codeBlock_chartLoadFailed,
                                style: TextStyle(
                                  color: theme.colorScheme.error,
                                  fontSize: 12,
                                ),
                              ),
                              const SizedBox(height: 8),
                              TextButton.icon(
                                onPressed: _retry,
                                icon: const Icon(Symbols.refresh_rounded, size: 16),
                                label: Text(S.current.common_retry),
                                style: TextButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 4,
                                  ),
                                  minimumSize: Size.zero,
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  )
                : VisibilityDetector(
                    key: Key('mermaid-$_cacheKey'),
                    onVisibilityChanged: (info) {
                      if (!_shouldLoad && info.visibleFraction > 0.01) {
                        _triggerLoad();
                      }
                    },
                    child: _buildShimmerPlaceholder(theme),
                  ),
          ),
        ],
      ),
    );
  }
}
