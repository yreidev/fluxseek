import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../l10n/s.dart';
import '../../../models/topic.dart';
import '../../../services/nodeseek/node_seek_client.dart';
import '../../../utils/dialog_utils.dart';
import '../../../utils/time_utils.dart';
import '../../../widgets/content/html_content/html_content_widget.dart';

/// 阅读行距档位
enum ReadingLineSpacing {
  compact(1.55),
  normal(1.76),
  relaxed(2.0);

  const ReadingLineSpacing(this.factor);
  final double factor;
}

/// 阅读纸张背景主题（深色模式下强制跟随应用深色主题以保护视力）
enum ReadingPaperTheme {
  followTheme,
  warmPaper,
  eyeCareGreen;

  ReadingPaperPalette? get lightPalette {
    switch (this) {
      case ReadingPaperTheme.followTheme:
        return null;
      case ReadingPaperTheme.warmPaper:
        return const ReadingPaperPalette(
          background: Color(0xFFF5EFE4),
          surface: Color(0xFFEBE2D2),
          ink: Color(0xFF2E261C),
          muted: Color(0xFF736759),
          outline: Color(0xFFD6CBB8),
        );
      case ReadingPaperTheme.eyeCareGreen:
        return const ReadingPaperPalette(
          background: Color(0xFFEBF3EA),
          surface: Color(0xFFDFEBDE),
          ink: Color(0xFF223024),
          muted: Color(0xFF5F7062),
          outline: Color(0xFFC8DAC6),
        );
    }
  }
}

class ReadingPaperPalette {
  final Color background;
  final Color surface;
  final Color ink;
  final Color muted;
  final Color outline;

  const ReadingPaperPalette({
    required this.background,
    required this.surface,
    required this.ink,
    required this.muted,
    required this.outline,
  });
}

/// 纯净阅读模式独立排版偏好
class ReaderPreferences {
  static const List<double> fontSizeSteps = [15.0, 17.0, 19.0, 21.0];
  static const List<int> fontWeightValues = [400, 500, 600];
  static const String _prefsKey = 'pref_pure_reader_settings';
  static const String _positionPrefix = 'pref_pure_reader_pos_';

  final double fontSize;
  final ReadingLineSpacing lineSpacing;
  final int fontWeightValue;
  final ReadingPaperTheme paperTheme;

  const ReaderPreferences({
    this.fontSize = 17.0,
    this.lineSpacing = ReadingLineSpacing.normal,
    this.fontWeightValue = 400,
    this.paperTheme = ReadingPaperTheme.followTheme,
  });

  FontWeight get fontWeight {
    switch (fontWeightValue) {
      case 600:
        return FontWeight.w600;
      case 500:
        return FontWeight.w500;
      default:
        return FontWeight.w400;
    }
  }

  /// 将任意字号对齐到离散档位 [15, 17, 19, 21]
  static double snapFontSize(double size) {
    double best = fontSizeSteps.first;
    double bestDist = (size - best).abs();
    for (final step in fontSizeSteps.skip(1)) {
      final dist = (size - step).abs();
      if (dist < bestDist) {
        best = step;
        bestDist = dist;
      }
    }
    return best;
  }

  static int snapFontWeight(int weight) {
    if (weight >= 550) return 600;
    if (weight >= 450) return 500;
    return 400;
  }

  ReaderPreferences copyWith({
    double? fontSize,
    ReadingLineSpacing? lineSpacing,
    int? fontWeightValue,
    ReadingPaperTheme? paperTheme,
  }) {
    return ReaderPreferences(
      fontSize: fontSize != null ? snapFontSize(fontSize) : this.fontSize,
      lineSpacing: lineSpacing ?? this.lineSpacing,
      fontWeightValue: fontWeightValue != null
          ? snapFontWeight(fontWeightValue)
          : this.fontWeightValue,
      paperTheme: paperTheme ?? this.paperTheme,
    );
  }

  Map<String, dynamic> toJson() => {
    'fontSize': fontSize,
    'lineSpacing': lineSpacing.name,
    'fontWeight': fontWeightValue,
    'paperTheme': paperTheme.name,
  };

  factory ReaderPreferences.fromJson(Map<String, dynamic> json) {
    final rawSize = (json['fontSize'] as num?)?.toDouble() ?? 17.0;
    final rawWeight = (json['fontWeight'] as num?)?.toInt() ?? 400;
    final spacingName = json['lineSpacing'] as String?;
    final themeName = json['paperTheme'] as String?;
    return ReaderPreferences(
      fontSize: snapFontSize(rawSize),
      lineSpacing: ReadingLineSpacing.values.firstWhere(
        (e) => e.name == spacingName,
        orElse: () => ReadingLineSpacing.normal,
      ),
      fontWeightValue: snapFontWeight(rawWeight),
      paperTheme: ReadingPaperTheme.values.firstWhere(
        (e) => e.name == themeName,
        orElse: () => ReadingPaperTheme.followTheme,
      ),
    );
  }

  static Future<ReaderPreferences> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefsKey);
    if (raw == null || raw.isEmpty) return const ReaderPreferences();
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return ReaderPreferences.fromJson(decoded);
    } catch (_) {
      return const ReaderPreferences();
    }
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey, jsonEncode(toJson()));
  }

  static Future<double> loadScrollPosition(int topicId) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getDouble('$_positionPrefix$topicId') ?? 0.0;
  }

  static Future<void> saveScrollPosition(int topicId, double offset) async {
    final prefs = await SharedPreferences.getInstance();
    if (offset <= 4.0) {
      await prefs.remove('$_positionPrefix$topicId');
    } else {
      await prefs.setDouble('$_positionPrefix$topicId', offset);
    }
  }
}

/// 目录标题条目（仅提取 HTML h1–h5）
class ReaderHeading {
  final String id;
  final int level;
  final String text;
  final int index;

  const ReaderHeading({
    required this.id,
    required this.level,
    required this.text,
    required this.index,
  });
}

/// 按标题切分的 HTML 片段，用于绑定精确的目录跳转锚点
class ReaderHtmlSection {
  final ReaderHeading? heading;
  final String html;

  const ReaderHtmlSection({this.heading, required this.html});
}

/// 纯净阅读文本/目录/时长工具（无 Flutter 依赖，便于单元测试）
class PureReadingUtils {
  PureReadingUtils._();

  static final RegExp _cjkRegex = RegExp(
    r'[\u4E00-\u9FFF\u3400-\u4DBF\u3040-\u30FF\uAC00-\uD7AF]',
  );
  static final RegExp _latinWordRegex = RegExp(r"[A-Za-z0-9]+(?:'[A-Za-z0-9]+)?");
  static final Set<String> _headingTags = {'h1', 'h2', 'h3', 'h4', 'h5'};

  /// 去除 HTML 标签与脚本/样式，返回规范化纯文本
  static String stripHtmlToText(String html) {
    if (html.trim().isEmpty) return '';
    final fragment = html_parser.parseFragment(html);
    for (final node in fragment.querySelectorAll('script, style')) {
      node.remove();
    }
    return (fragment.text ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  /// 估算阅读分钟数（支持中英文混排；空文本返回 0，非空至少 1 分钟）
  static int estimateReadingMinutes(
    String html, {
    int cjkCharsPerMinute = 300,
    int latinWordsPerMinute = 200,
  }) {
    final text = stripHtmlToText(html);
    if (text.isEmpty) return 0;
    final cjkCount = _cjkRegex.allMatches(text).length;
    final withoutCjk = text.replaceAll(_cjkRegex, ' ');
    final latinWords = _latinWordRegex.allMatches(withoutCjk).length;
    final minutes =
        (cjkCount / cjkCharsPerMinute) + (latinWords / latinWordsPerMinute);
    return math.max(1, minutes.ceil());
  }

  /// 从 HTML 提取 h1–h5 目录条目
  static List<ReaderHeading> extractHeadings(String html) {
    if (html.trim().isEmpty) return const [];
    final fragment = html_parser.parseFragment(html);
    final result = <ReaderHeading>[];
    final usedIds = <String>{};

    void walk(dom.Node node) {
      if (node is dom.Element) {
        final tag = node.localName?.toLowerCase();
        if (tag != null && _headingTags.contains(tag)) {
          final text = node.text.replaceAll(RegExp(r'\s+'), ' ').trim();
          if (text.isNotEmpty) {
            final rawId = node.attributes['id']?.trim();
            final baseId = (rawId != null && rawId.isNotEmpty)
                ? rawId
                : 'heading-${result.length + 1}';
            var id = baseId;
            var suffix = 2;
            while (usedIds.contains(id)) {
              id = '$baseId-$suffix';
              suffix++;
            }
            usedIds.add(id);
            result.add(
              ReaderHeading(
                id: id,
                level: int.parse(tag.substring(1)),
                text: text,
                index: result.length,
              ),
            );
          }
          return;
        }
      }
      for (final child in node.nodes) {
        walk(child);
      }
    }

    walk(fragment);
    return result;
  }

  /// 按顶层 h1–h5 节点将 HTML 拆分为可独立锚定的片段；无顶层标题时返回单片段
  static List<ReaderHtmlSection> splitHtmlByHeadings(
    String html,
    List<ReaderHeading> headings,
  ) {
    if (html.trim().isEmpty) return const [];
    if (headings.isEmpty) {
      return [ReaderHtmlSection(html: html)];
    }

    final fragment = html_parser.parseFragment(html);
    final sections = <ReaderHtmlSection>[];
    final buffer = StringBuffer();
    ReaderHeading? currentHeading;
    int headingCursor = 0;

    void flush() {
      final chunk = buffer.toString();
      if (chunk.trim().isNotEmpty) {
        sections.add(ReaderHtmlSection(heading: currentHeading, html: chunk));
      }
      buffer.clear();
    }

    for (final node in fragment.nodes) {
      if (node is dom.Element &&
          _headingTags.contains(node.localName?.toLowerCase())) {
        flush();
        final matched = headingCursor < headings.length
            ? headings[headingCursor]
            : null;
        headingCursor++;
        currentHeading = matched;
        buffer.write(node.outerHtml);
      } else if (node is dom.Element) {
        buffer.write(node.outerHtml);
      } else if (node is dom.Text) {
        buffer.write(node.text);
      }
    }
    flush();

    if (sections.isEmpty) {
      return [ReaderHtmlSection(html: html)];
    }
    return sections;
  }
}

/// 首帖纯净阅读页面（仅显示 OP 正文，隐藏全部回复与干扰元素）
class PureReadingPage extends StatefulWidget {
  final TopicDetail detail;

  /// 可选预传首帖（为空时从 detail 查找，缺失时通过 [firstPostLoader] 拉取）
  final Post? initialFirstPost;

  /// 可注入首帖加载器，方便测试与解耦
  final Future<Post?> Function(TopicDetail detail)? firstPostLoader;

  const PureReadingPage({
    super.key,
    required this.detail,
    this.initialFirstPost,
    this.firstPostLoader,
  });

  @override
  State<PureReadingPage> createState() => _PureReadingPageState();
}

class _PureReadingPageState extends State<PureReadingPage> {
  static const double _wideBreakpoint = 1024.0;
  static const double _maxReadingWidth = 700.0;

  final ScrollController _scrollController = ScrollController();
  final ValueNotifier<({double progress, String? activeHeadingId})>
  _progressNotifier = ValueNotifier((progress: 0.0, activeHeadingId: null));

  ReaderPreferences _prefs = const ReaderPreferences();
  Post? _firstPost;
  bool _isLoading = false;
  String? _error;
  bool _showChrome = true;
  bool _restoredPosition = false;
  Timer? _scrollThrottle;
  Timer? _posSaveDebounce;

  List<ReaderHeading> _headings = const [];
  List<ReaderHtmlSection> _sections = const [];
  final Map<String, GlobalKey> _headingKeys = {};

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _initPreferences();
    _initFirstPost();
  }

  @override
  void dispose() {
    _scrollThrottle?.cancel();
    _posSaveDebounce?.cancel();
    if (_scrollController.hasClients) {
      unawaited(
        ReaderPreferences.saveScrollPosition(
          widget.detail.id,
          _scrollController.offset,
        ),
      );
    }
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _progressNotifier.dispose();
    super.dispose();
  }

  Future<void> _initPreferences() async {
    final loaded = await ReaderPreferences.load();
    if (!mounted) return;
    setState(() => _prefs = loaded);
  }

  void _initFirstPost() {
    final direct =
        widget.initialFirstPost ??
        widget.detail.postStream.posts
            .where((p) => p.postNumber == 1)
            .firstOrNull;
    if (direct != null) {
      _applyFirstPost(direct);
      return;
    }
    unawaited(_fetchFirstPost());
  }

  void _applyFirstPost(Post post) {
    final headings = PureReadingUtils.extractHeadings(post.cooked);
    final sections = PureReadingUtils.splitHtmlByHeadings(
      post.cooked,
      headings,
    );
    _headingKeys
      ..clear()
      ..addEntries(headings.map((h) => MapEntry(h.id, GlobalKey())));
    _firstPost = post;
    _headings = headings;
    _sections = sections;
    _error = null;
    _isLoading = false;

    if (!_restoredPosition) {
      _restoredPosition = true;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted || !_scrollController.hasClients) return;
        final saved = await ReaderPreferences.loadScrollPosition(
          widget.detail.id,
        );
        if (!mounted || !_scrollController.hasClients || saved <= 0) return;
        final maxExtent = _scrollController.position.maxScrollExtent;
        if (maxExtent > 0) {
          _scrollController.jumpTo(saved.clamp(0.0, maxExtent));
        }
      });
    }
  }

  Future<void> _fetchFirstPost() async {
    if (_isLoading) return;
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      Post? loaded;
      if (widget.firstPostLoader != null) {
        loaded = await widget.firstPostLoader!(widget.detail);
      } else {
        final client = NodeSeekClient();
        final stream = await client.getPostsByNumber(
          widget.detail.id,
          postNumber: 1,
          asc: true,
        );
        loaded =
            stream.posts.where((p) => p.postNumber == 1).firstOrNull ??
            stream.posts.firstOrNull;
      }
      if (!mounted) return;
      if (loaded == null) {
        setState(() {
          _isLoading = false;
          _error = S.current.topicReader_firstPostLoadFailed;
        });
        return;
      }
      setState(() => _applyFirstPost(loaded!));
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _error = S.current.topicReader_firstPostLoadFailed;
      });
    }
  }

  void _onScroll() {
    if (_scrollThrottle?.isActive ?? false) return;
    _scrollThrottle = Timer(const Duration(milliseconds: 80), () {
      if (!mounted || !_scrollController.hasClients) return;
      final pos = _scrollController.position;
      final progress = pos.maxScrollExtent > 0
          ? (pos.pixels / pos.maxScrollExtent).clamp(0.0, 1.0)
          : 1.0;

      String? activeId;
      if (_headings.isNotEmpty) {
        final topBoundary = MediaQuery.paddingOf(context).top + 96;
        for (final h in _headings) {
          final ctx = _headingKeys[h.id]?.currentContext;
          if (ctx == null) continue;
          final box = ctx.findRenderObject() as RenderBox?;
          if (box == null || !box.hasSize) continue;
          final dy = box.localToGlobal(Offset.zero).dy;
          if (dy <= topBoundary) {
            activeId = h.id;
          } else {
            break;
          }
        }
        activeId ??= _headings.first.id;
      }

      _progressNotifier.value = (
        progress: progress,
        activeHeadingId: activeId,
      );

      _posSaveDebounce?.cancel();
      _posSaveDebounce = Timer(const Duration(milliseconds: 500), () {
        if (_scrollController.hasClients) {
          unawaited(
            ReaderPreferences.saveScrollPosition(
              widget.detail.id,
              _scrollController.offset,
            ),
          );
        }
      });
    });
  }

  void _jumpToHeading(ReaderHeading heading) {
    final key = _headingKeys[heading.id];
    final ctx = key?.currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
        alignment: 0.08,
      );
    }
  }

  void _updatePrefs(ReaderPreferences next) {
    setState(() => _prefs = next);
    unawaited(next.save());
  }

  void _showTocSheet() {
    showAppBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.55,
        minChildSize: 0.35,
        maxChildSize: 0.85,
        builder: (_, scrollController) => _ReaderTocContent(
          headings: _headings,
          activeHeadingId: _progressNotifier.value.activeHeadingId,
          scrollController: scrollController,
          onSelect: (h) {
            Navigator.pop(ctx);
            _jumpToHeading(h);
          },
        ),
      ),
    );
  }

  void _showTypesettingSheet() {
    // 刻意关闭背景模糊，便于实时观察后方正文排版变化
    showAppBottomSheet(
      context: context,
      blur: false,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (ctx) => StatefulBuilder(
        builder: (sheetCtx, setSheetState) {
          final isDark = Theme.of(sheetCtx).brightness == Brightness.dark;
          void apply(ReaderPreferences next) {
            _updatePrefs(next);
            setSheetState(() {});
          }

          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Theme.of(
                          sheetCtx,
                        ).colorScheme.onSurfaceVariant.withValues(alpha: 0.25),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    sheetCtx.l10n.topicReader_typesetting,
                    style: Theme.of(sheetCtx).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 16),
                  // 字号
                  Text(
                    sheetCtx.l10n.topicReader_fontSize,
                    style: Theme.of(sheetCtx).textTheme.labelLarge,
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: ReaderPreferences.fontSizeSteps.map((size) {
                      final selected = (_prefs.fontSize - size).abs() < 0.01;
                      return ChoiceChip(
                        label: Text('${size.toInt()}'),
                        selected: selected,
                        onSelected: (_) => apply(_prefs.copyWith(fontSize: size)),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 14),
                  // 行距
                  Text(
                    sheetCtx.l10n.topicReader_lineHeight,
                    style: Theme.of(sheetCtx).textTheme.labelLarge,
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: ReadingLineSpacing.values.map((spacing) {
                      final label = switch (spacing) {
                        ReadingLineSpacing.compact =>
                          sheetCtx.l10n.topicReader_lineHeightCompact,
                        ReadingLineSpacing.normal =>
                          sheetCtx.l10n.topicReader_lineHeightNormal,
                        ReadingLineSpacing.relaxed =>
                          sheetCtx.l10n.topicReader_lineHeightRelaxed,
                      };
                      return ChoiceChip(
                        label: Text(label),
                        selected: _prefs.lineSpacing == spacing,
                        onSelected: (_) =>
                            apply(_prefs.copyWith(lineSpacing: spacing)),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 14),
                  // 字重
                  Text(
                    sheetCtx.l10n.topicReader_fontWeight,
                    style: Theme.of(sheetCtx).textTheme.labelLarge,
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: ReaderPreferences.fontWeightValues.map((w) {
                      final label = switch (w) {
                        600 => sheetCtx.l10n.topicReader_fontWeightSemiBold,
                        500 => sheetCtx.l10n.topicReader_fontWeightMedium,
                        _ => sheetCtx.l10n.topicReader_fontWeightRegular,
                      };
                      return ChoiceChip(
                        label: Text(label),
                        selected: _prefs.fontWeightValue == w,
                        onSelected: (_) =>
                            apply(_prefs.copyWith(fontWeightValue: w)),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 14),
                  // 纸张背景
                  Text(
                    sheetCtx.l10n.topicReader_paperTheme,
                    style: Theme.of(sheetCtx).textTheme.labelLarge,
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 10,
                    children: ReadingPaperTheme.values.map((paper) {
                      final selected = _prefs.paperTheme == paper;
                      final palette = paper.lightPalette;
                      final label = switch (paper) {
                        ReadingPaperTheme.followTheme =>
                          sheetCtx.l10n.topicReader_paperFollowTheme,
                        ReadingPaperTheme.warmPaper =>
                          sheetCtx.l10n.topicReader_paperWarm,
                        ReadingPaperTheme.eyeCareGreen =>
                          sheetCtx.l10n.topicReader_paperGreen,
                      };
                      return ChoiceChip(
                        avatar: Container(
                          width: 14,
                          height: 14,
                          decoration: BoxDecoration(
                            color:
                                palette?.background ??
                                Theme.of(sheetCtx).colorScheme.surface,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: Theme.of(sheetCtx).colorScheme.outline,
                            ),
                          ),
                        ),
                        label: Text(label),
                        selected: selected,
                        onSelected: (_) =>
                            apply(_prefs.copyWith(paperTheme: paper)),
                      );
                    }).toList(),
                  ),
                  if (isDark && _prefs.paperTheme != ReadingPaperTheme.followTheme)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Text(
                        sheetCtx.l10n.topicReader_paperDarkHint,
                        style: Theme.of(sheetCtx).textTheme.bodySmall?.copyWith(
                          color: Theme.of(sheetCtx).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final baseTheme = Theme.of(context);
    final isDark = baseTheme.brightness == Brightness.dark;
    final palette = isDark ? null : _prefs.paperTheme.lightPalette;

    final bgColor = palette?.background ?? baseTheme.colorScheme.surface;
    final surfaceColor =
        palette?.surface ?? baseTheme.colorScheme.surfaceContainerLow;
    final inkColor = palette?.ink ?? baseTheme.colorScheme.onSurface;
    final mutedColor =
        palette?.muted ?? baseTheme.colorScheme.onSurfaceVariant;
    final outlineColor =
        palette?.outline ??
        baseTheme.colorScheme.outlineVariant.withValues(alpha: 0.4);

    final isWide = MediaQuery.sizeOf(context).width >= _wideBreakpoint;
    final showSidebar = isWide && _headings.isNotEmpty;

    final bodyStyle = TextStyle(
      fontSize: _prefs.fontSize,
      height: _prefs.lineSpacing.factor,
      fontWeight: _prefs.fontWeight,
      color: inkColor,
    );

    final readerContent = _buildMainContent(
      context,
      baseTheme: baseTheme,
      inkColor: inkColor,
      mutedColor: mutedColor,
      outlineColor: outlineColor,
      bodyStyle: bodyStyle,
    );

    return Scaffold(
      backgroundColor: bgColor,
      body: Stack(
        children: [
          // 轻量程序化纸纹叠加（仅浅色纸张主题）
          if (palette != null)
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(
                  painter: _SubtlePaperGrainPainter(
                    tint: palette.ink.withValues(alpha: 0.028),
                  ),
                ),
              ),
            ),
          // 正文区 + 宽屏目录侧栏
          Row(
            children: [
              if (showSidebar)
                SafeArea(
                  right: false,
                  child: Container(
                    width: 260,
                    decoration: BoxDecoration(
                      color: surfaceColor.withValues(alpha: 0.8),
                      border: Border(
                        right: BorderSide(color: outlineColor, width: 0.7),
                      ),
                    ),
                    child: ValueListenableBuilder(
                      valueListenable: _progressNotifier,
                      builder: (context, value, _) => _ReaderTocContent(
                        headings: _headings,
                        activeHeadingId: value.activeHeadingId,
                        onSelect: _jumpToHeading,
                      ),
                    ),
                  ),
                ),
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: () => setState(() => _showChrome = !_showChrome),
                  child: readerContent,
                ),
              ),
            ],
          ),
          // 顶部阅读进度细线
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              bottom: false,
              child: ValueListenableBuilder(
                valueListenable: _progressNotifier,
                builder: (context, value, _) => LinearProgressIndicator(
                  value: value.progress,
                  minHeight: 2.5,
                  backgroundColor: Colors.transparent,
                  color: baseTheme.colorScheme.primary,
                ),
              ),
            ),
          ),
          // 可显隐的顶部工具栏
          AnimatedPositioned(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            top: _showChrome ? 0 : -(kToolbarHeight + 60),
            left: 0,
            right: 0,
            child: Container(
              decoration: BoxDecoration(
                color: surfaceColor.withValues(alpha: 0.94),
                border: Border(
                  bottom: BorderSide(color: outlineColor, width: 0.5),
                ),
              ),
              child: SafeArea(
                bottom: false,
                child: SizedBox(
                  height: kToolbarHeight,
                  child: Row(
                    children: [
                      IconButton(
                        icon: Icon(Symbols.arrow_back_rounded, color: inkColor),
                        tooltip: context.l10n.common_back,
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                      Expanded(
                        child: Text(
                          context.l10n.topicReader_pureMode,
                          style: baseTheme.textTheme.titleMedium?.copyWith(
                            color: inkColor,
                            fontWeight: FontWeight.w600,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (!showSidebar && _headings.isNotEmpty)
                        IconButton(
                          icon: Icon(Symbols.toc_rounded, color: inkColor),
                          tooltip: context.l10n.topicReader_toc,
                          onPressed: _showTocSheet,
                        ),
                      IconButton(
                        icon: Icon(
                          Symbols.text_fields_rounded,
                          color: inkColor,
                        ),
                        tooltip: context.l10n.topicReader_typesetting,
                        onPressed: _showTypesettingSheet,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMainContent(
    BuildContext context, {
    required ThemeData baseTheme,
    required Color inkColor,
    required Color mutedColor,
    required Color outlineColor,
    required TextStyle bodyStyle,
  }) {
    if (_isLoading) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 12),
            Text(
              context.l10n.topicReader_loadingFirstPost,
              style: TextStyle(color: mutedColor),
            ),
          ],
        ),
      );
    }

    if (_error != null || _firstPost == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Symbols.error_rounded,
              size: 42,
              color: baseTheme.colorScheme.error,
            ),
            const SizedBox(height: 12),
            Text(_error ?? context.l10n.common_noContent, style: TextStyle(color: inkColor)),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _fetchFirstPost,
              icon: const Icon(Symbols.refresh_rounded),
              label: Text(context.l10n.common_retry),
            ),
          ],
        ),
      );
    }

    final post = _firstPost!;
    final readingMinutes = PureReadingUtils.estimateReadingMinutes(post.cooked);

    return SingleChildScrollView(
      controller: _scrollController,
      padding: EdgeInsets.fromLTRB(
        20,
        MediaQuery.paddingOf(context).top + kToolbarHeight + 24,
        20,
        MediaQuery.paddingOf(context).bottom + 64,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: _maxReadingWidth),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 标题
              SelectableText(
                widget.detail.title,
                style: baseTheme.textTheme.headlineSmall?.copyWith(
                  color: inkColor,
                  fontWeight: FontWeight.w700,
                  height: 1.35,
                ),
              ),
              const SizedBox(height: 12),
              // 极简元信息（无头像、无签名、无操作栏）
              Wrap(
                spacing: 10,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                      decoration: ShapeDecoration(
                        color: baseTheme.colorScheme.primaryContainer
                            .withValues(alpha: 0.55),
                        shape: RoundedSuperellipseBorder(
                          borderRadius: context.shapes.borderRadius(6),
                        ),
                      ),
                    child: Text(
                      context.l10n.topicReader_originalPost,
                      style: baseTheme.textTheme.labelSmall?.copyWith(
                        color: baseTheme.colorScheme.onPrimaryContainer,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Text(
                    '@${post.username}',
                    style: baseTheme.textTheme.bodySmall?.copyWith(
                      color: mutedColor,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  Text(
                    TimeUtils.formatRelativeTime(post.createdAt),
                    style: baseTheme.textTheme.bodySmall?.copyWith(
                      color: mutedColor,
                    ),
                  ),
                  if (readingMinutes > 0)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Symbols.schedule_rounded,
                          size: 13,
                          color: mutedColor,
                        ),
                        const SizedBox(width: 3),
                        Text(
                          context.l10n.topicReader_readingTime(readingMinutes),
                          style: baseTheme.textTheme.bodySmall?.copyWith(
                            color: mutedColor,
                          ),
                        ),
                      ],
                    ),
                ],
              ),
              const SizedBox(height: 20),
              Divider(color: outlineColor, height: 1),
              const SizedBox(height: 22),
              // 分段 HTML 正文（支持精确目录锚点跳转与划词选择）
              for (final section in _sections)
                KeyedSubtree(
                  key: section.heading != null
                      ? _headingKeys[section.heading!.id]
                      : null,
                  child: HtmlContent(
                    html: section.html,
                    fullHtml: post.cooked,
                    isChunkChild: _sections.length > 1,
                    textStyle: bodyStyle,
                    enableSelectionArea: true,
                    post: post,
                    topicId: widget.detail.id,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ReaderTocContent extends StatelessWidget {
  final List<ReaderHeading> headings;
  final String? activeHeadingId;
  final ScrollController? scrollController;
  final ValueChanged<ReaderHeading> onSelect;

  const _ReaderTocContent({
    required this.headings,
    required this.activeHeadingId,
    required this.onSelect,
    this.scrollController,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Text(
            context.l10n.topicReader_toc,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: headings.isEmpty
              ? Center(
                  child: Text(
                    context.l10n.topicReader_tocEmpty,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                )
              : ListView.builder(
                  controller: scrollController,
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  itemCount: headings.length,
                  itemBuilder: (context, index) {
                    final heading = headings[index];
                    final isActive = heading.id == activeHeadingId;
                    final indent = (heading.level - 1) * 12.0;
                    return InkWell(
                      onTap: () => onSelect(heading),
                      child: Container(
                        padding: EdgeInsets.fromLTRB(16 + indent, 9, 14, 9),
                        decoration: isActive
                            ? BoxDecoration(
                                color: theme.colorScheme.primaryContainer
                                    .withValues(alpha: 0.35),
                                border: Border(
                                  left: BorderSide(
                                    color: theme.colorScheme.primary,
                                    width: 3,
                                  ),
                                ),
                              )
                            : null,
                        child: Text(
                          heading.text,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: isActive
                                ? theme.colorScheme.primary
                                : theme.colorScheme.onSurface,
                            fontWeight: isActive || heading.level == 1
                                ? FontWeight.w600
                                : FontWeight.w400,
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

/// 轻量程序化纸纹绘制器（无外部 shader 依赖，全平台一致）
class _SubtlePaperGrainPainter extends CustomPainter {
  final Color tint;
  const _SubtlePaperGrainPainter({required this.tint});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = tint;
    final rand = math.Random(42);
    final count = ((size.width * size.height) / 900).clamp(180, 1400).toInt();
    for (int i = 0; i < count; i++) {
      final dx = rand.nextDouble() * size.width;
      final dy = rand.nextDouble() * size.height;
      canvas.drawCircle(Offset(dx, dy), rand.nextDouble() * 0.9 + 0.3, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _SubtlePaperGrainPainter oldDelegate) =>
      oldDelegate.tint != tint;
}
