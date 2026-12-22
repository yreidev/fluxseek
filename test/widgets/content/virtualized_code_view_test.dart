import 'dart:typed_data';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/l10n/s.dart';
import 'package:fluxseek/services/local_notification_service.dart';
import 'package:fluxseek/widgets/content/html_content/builders/code_block_builder.dart';
import 'package:fluxseek/widgets/content/virtualized_code_view.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:material_ui/material_ui.dart';

Widget _wrapApp(
  Widget child, {
  ScrollController? outerController,
  bool withSelectionArea = false,
  Brightness brightness = Brightness.light,
}) {
  final bodyChild = withSelectionArea ? SelectionArea(child: child) : child;
  return TranslationProvider(
    child: MaterialApp(
      navigatorKey: navigatorKey,
      theme: ThemeData(brightness: brightness),
      home: Scaffold(
        body: SingleChildScrollView(
          controller: outerController,
          child: Padding(padding: const EdgeInsets.all(16), child: bodyChild),
        ),
      ),
    ),
  );
}

void main() {
  setUpAll(() async {
    await LocaleSettings.setLocaleRaw('zh');
  });

  group('CodeLineIndex', () {
    test('处理空文本、末尾换行与 CRLF 并精确映射偏移到行号', () {
      final empty = CodeLineIndex.build('');
      expect(empty.lineCount, 1);
      expect(empty.lineStarts, [0]);
      expect(empty.lineEnds, [0]);
      expect(empty.lineCols, [0]);
      expect(empty.lineForOffset(0), 0);

      final trailing = CodeLineIndex.build('a\nb\n');
      expect(trailing.lineCount, 3);
      expect(trailing.lineStarts, [0, 2, 4]);
      expect(trailing.lineEnds, [1, 3, 4]);
      expect(trailing.lineCols, [1, 1, 0]);
      expect(trailing.lineForOffset(0), 0);
      expect(trailing.lineForOffset(1), 0);
      expect(trailing.lineForOffset(2), 1);
      expect(trailing.lineForOffset(4), 2);

      final crlf = CodeLineIndex.build('hello\r\nworld\r\n');
      expect(crlf.lineCount, 3);
      expect(crlf.lineStarts, [0, 7, 14]);
      expect(crlf.lineEnds, [5, 12, 14]);
      expect(crlf.lineCols, [5, 5, 0]);
      expect(crlf.lineForOffset(5), 0);
      expect(crlf.lineForOffset(6), 0);
      expect(crlf.lineForOffset(7), 1);
      expect(crlf.lineForOffset(14), 2);
    });

    test('正确估算 ASCII、Tab 与宽字符列宽并挑选最宽候选行', () {
      const code = 'abc\n\t中\n中文测试';
      final index = CodeLineIndex.build(code);
      expect(index.lineCount, 3);
      // abc=3, \t中=4+2=6, 中文测试=8
      expect(index.lineCols, [3, 6, 8]);
      expect(index.widestLineCandidates, [2, 1, 0]);

      final lines = List.generate(
        500,
        (i) => i == 321
            ? 'const veryLongLine = "${'x' * 180}";'
            : 'final v$i = $i;',
      );
      final longIndex = CodeLineIndex.build(lines.join('\n'));
      expect(longIndex.lineCount, 500);
      expect(longIndex.widestLineCandidates.first, 321);
    });

    test('跨多行高亮区间索引在每一行都能命中首交 span', () {
      const code = '/* line0\nline1\nline2 */\nint x = 1;';
      final index = CodeLineIndex.build(code);
      final spans = Uint32List.fromList([0, 23, 0, 24, 3, 1]);
      final spanIndex = index.buildLineSpanIndex(spans);
      expect(spanIndex, [0, 0, 0, 3]);
    });

    test('lineForY 在前缀和表中二分定位逻辑行号', () {
      final tops = Float64List.fromList([0, 20, 60, 80, 100]);
      expect(CodeLineIndex.lineForY(tops, -10), 0);
      expect(CodeLineIndex.lineForY(tops, 0), 0);
      expect(CodeLineIndex.lineForY(tops, 19.9), 0);
      expect(CodeLineIndex.lineForY(tops, 20), 1);
      expect(CodeLineIndex.lineForY(tops, 59.9), 1);
      expect(CodeLineIndex.lineForY(tops, 60), 2);
      expect(CodeLineIndex.lineForY(tops, 100), 3);
      expect(CodeLineIndex.lineForY(tops, 999), 3);
    });
  });

  group('VirtualizedCodeView 按需虚拟化与选区几何', () {
    testWidgets('500 行代码仅按视口按需排版，无溢出且缓存受上限约束', (tester) async {
      final outerController = ScrollController();
      addTearDown(outerController.dispose);

      final code = List.generate(
        500,
        (i) => 'final item$i = computeValue($i, "row_$i");',
      ).join('\n');
      final lineIndex = CodeLineIndex.build(code);
      const baseStyle = TextStyle(fontSize: 13, height: 1.5);
      final lineHeight = VirtualizedCodeMetrics.measureLineHeight(
        baseStyle,
        TextScaler.noScaling,
      );

      await tester.pumpWidget(
        _wrapApp(
          SizedBox(
            height: 400,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                VirtualizedLineNumberGutter(
                  lineCount: lineIndex.lineCount,
                  lineHeight: lineHeight,
                  width: 51,
                  textStyle: baseStyle,
                  verticalPadding: 12,
                  collapsedViewportHeight: 400,
                  collapsedScrollController: outerController,
                ),
                Expanded(
                  child: SingleChildScrollView(
                    controller: outerController,
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: VirtualizedCodeView(
                        code: code,
                        lineIndex: lineIndex,
                        spans: null,
                        baseStyle: baseStyle,
                        lineHeight: lineHeight,
                        minWidth: 300,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      final codeFinder = find.byWidgetPredicate(
        (w) => w.runtimeType.toString() == '_VirtualizedCodeLeaf',
      );
      final gutterFinder = find.byWidgetPredicate(
        (w) => w.runtimeType.toString() == '_VirtualizedLineNumberLeaf',
      );
      final renderCode = tester.renderObject<RenderVirtualizedCode>(codeFinder);
      final renderGutter = tester
          .renderObject<RenderVirtualizedLineNumberGutter>(gutterFinder);

      expect(renderCode.plainText, code);
      final initialLayouts = renderCode.totalLineLayoutsForTesting;
      expect(initialLayouts, greaterThan(0));
      expect(initialLayouts, lessThan(80));
      expect(renderCode.cachedLineCountForTesting, lessThanOrEqualTo(160));
      expect(renderGutter.lastPaintedLineCountForTesting, greaterThan(0));
      expect(renderGutter.lastPaintedLineCountForTesting, lessThan(40));

      // 向下滚动后仅按需排版新进入视口的行
      outerController.jumpTo(4000);
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(renderCode.totalLineLayoutsForTesting, greaterThan(initialLayouts));
      expect(renderCode.totalLineLayoutsForTesting, lessThan(180));
      expect(renderCode.cachedLineCountForTesting, lessThanOrEqualTo(160));

      // 500 行全选盒计算保持 O(可见行)
      final beforeSelLayouts = renderCode.totalLineLayoutsForTesting;
      final boxes = renderCode.getBoxesForSelection(
        TextSelection(baseOffset: 0, extentOffset: code.length),
      );
      expect(boxes, isNotEmpty);
      expect(boxes.first.top, closeTo(0, 0.1));
      expect(boxes.last.bottom, closeTo(renderCode.size.height, 1.0));
      expect(boxes.length, lessThan(120));
      expect(
        renderCode.totalLineLayoutsForTesting - beforeSelLayouts,
        lessThan(80),
      );
    });

    testWidgets('自动换行模式扩高且第一行选区返回多视觉行矩形', (tester) async {
      final code = List.generate(
        60,
        (i) => i == 0
            ? 'const veryLongLine = "${'abcdef0123456789' * 14}";'
            : 'final item$i = $i;',
      ).join('\n');
      final lineIndex = CodeLineIndex.build(code);
      const baseStyle = TextStyle(fontSize: 13, height: 1.5);
      final lineHeight = VirtualizedCodeMetrics.measureLineHeight(
        baseStyle,
        TextScaler.noScaling,
      );
      final charWidth = VirtualizedCodeMetrics.measureCharWidth(
        baseStyle,
        TextScaler.noScaling,
      );
      const wrapWidth = 220.0;
      final wrapLineTops = lineIndex.computeWrapLineTops(
        code,
        wrapWidth: wrapWidth,
        lineHeight: lineHeight,
        charWidth: charWidth,
        baseStyle: baseStyle,
        textScaler: TextScaler.noScaling,
      );

      await tester.pumpWidget(
        _wrapApp(
          VirtualizedCodeView(
            code: code,
            lineIndex: lineIndex,
            spans: null,
            baseStyle: baseStyle,
            lineHeight: lineHeight,
            minWidth: wrapWidth,
            wrapWidth: wrapWidth,
            wrapLineTops: wrapLineTops,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      final codeFinder = find.byWidgetPredicate(
        (w) => w.runtimeType.toString() == '_VirtualizedCodeLeaf',
      );
      final renderCode = tester.renderObject<RenderVirtualizedCode>(codeFinder);
      expect(
        renderCode.size.height,
        greaterThan(lineIndex.lineCount * lineHeight),
      );

      final firstLineEnd = code.indexOf('\n');
      final wrapBoxes = renderCode.getBoxesForSelection(
        TextSelection(baseOffset: 0, extentOffset: firstLineEnd),
      );
      expect(wrapBoxes.length, greaterThan(1));
    });

    testWidgets('Selectable 事件支持选词、全选与清空并输出精确文本', (tester) async {
      const code = 'const alpha = 1;\nfinal beta = 2;';
      final lineIndex = CodeLineIndex.build(code);
      const baseStyle = TextStyle(fontSize: 13, height: 1.5);
      final lineHeight = VirtualizedCodeMetrics.measureLineHeight(
        baseStyle,
        TextScaler.noScaling,
      );

      await tester.pumpWidget(
        _wrapApp(
          VirtualizedCodeView(
            code: code,
            lineIndex: lineIndex,
            spans: null,
            baseStyle: baseStyle,
            lineHeight: lineHeight,
            minWidth: 300,
          ),
          withSelectionArea: true,
        ),
      );
      await tester.pumpAndSettle();

      final codeFinder = find.byWidgetPredicate(
        (w) => w.runtimeType.toString() == '_VirtualizedCodeLeaf',
      );
      final renderCode = tester.renderObject<RenderVirtualizedCode>(codeFinder);

      final word = renderCode.getWordBoundary(const TextPosition(offset: 2));
      expect(code.substring(word.start, word.end), 'const');

      final caret = renderCode.caretRectAt(6);
      expect(caret.height, greaterThan(0));
      expect(caret.top, 0);

      renderCode.dispatchSelectionEvent(const SelectAllSelectionEvent());
      expect(renderCode.getSelectedContent()?.plainText, code);
      expect(
        renderCode.getSelection(),
        const SelectedContentRange(startOffset: 0, endOffset: code.length),
      );

      renderCode.dispatchSelectionEvent(const ClearSelectionEvent());
      expect(renderCode.getSelectedContent(), isNull);
      expect(renderCode.value.status, SelectionStatus.none);
    });
  });

  group('buildCodeBlock 短代码/长代码切换与复制保留', () {
    String? copiedText;

    setUp(() {
      copiedText = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              final args = call.arguments as Map<Object?, Object?>?;
              copiedText = args?['text'] as String?;
            }
            return null;
          });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    Widget buildFromHtml(String html, {bool screenshotMode = false}) {
      final doc = html_parser.parse(html);
      final codeElement = doc.querySelector('code')!;
      return _wrapApp(
        Builder(
          builder: (context) => buildCodeBlock(
            context: context,
            theme: Theme.of(context),
            codeElement: codeElement,
            screenshotMode: screenshotMode,
          ),
        ),
        withSelectionArea: true,
      );
    }

    Future<void> tapCopyAndDrainToast(
      WidgetTester tester,
      String expected,
    ) async {
      await tester.tap(find.text(S.current.common_copy));
      await tester.pump();
      expect(copiedText, expected);
      // 等待 Toast 自动关闭并释放动画 Ticker，避免污染后续用例
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
    }

    testWidgets('短代码块保持 Text.rich 且复制内容完整', (tester) async {
      const sample = 'print("hello")\nprint("world")';
      await tester.pumpWidget(
        buildFromHtml('<pre><code class="lang-python">$sample</code></pre>'),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byType(VirtualizedCodeView), findsNothing);
      expect(find.text('PYTHON'), findsOneWidget);

      await tapCopyAndDrainToast(tester, sample);
    });

    testWidgets('500 行长代码块切换到 VirtualizedCodeView 并保留复制内容', (tester) async {
      final sample = List.generate(
        500,
        (i) => 'echo "line $i"',
      ).join('\n');
      await tester.pumpWidget(
        buildFromHtml('<pre><code class="lang-bash">$sample</code></pre>'),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byType(VirtualizedCodeView), findsOneWidget);
      expect(find.byType(VirtualizedLineNumberGutter), findsOneWidget);
      expect(find.text('BASH'), findsOneWidget);

      final codeFinder = find.byWidgetPredicate(
        (w) => w.runtimeType.toString() == '_VirtualizedCodeLeaf',
      );
      final renderCode = tester.renderObject<RenderVirtualizedCode>(codeFinder);
      expect(renderCode.plainText, sample);
      expect(renderCode.totalLineLayoutsForTesting, lessThan(100));

      await tapCopyAndDrainToast(tester, sample);
    });

    testWidgets('单行超长（>= 2500 字符）代码块也切换到 VirtualizedCodeView', (tester) async {
      final sample = 'x' * 3000;
      await tester.pumpWidget(
        buildFromHtml('<pre><code class="lang-text">$sample</code></pre>'),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byType(VirtualizedCodeView), findsOneWidget);

      await tapCopyAndDrainToast(tester, sample);
    });

    testWidgets('长 ANSI 代码块剥离转义符渲染并保留原始 ANSI 复制内容', (tester) async {
      final sample = List.generate(
        kVirtualizedCodeLineThreshold + 10,
        (i) => '\x1B[32mOK\x1B[0m line $i',
      ).join('\n');
      final expectedPlain = List.generate(
        kVirtualizedCodeLineThreshold + 10,
        (i) => 'OK line $i',
      ).join('\n');
      await tester.pumpWidget(
        buildFromHtml('<pre><code class="lang-ansi">$sample</code></pre>'),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byType(VirtualizedCodeView), findsOneWidget);
      expect(find.text('ANSI'), findsOneWidget);

      final codeFinder = find.byWidgetPredicate(
        (w) => w.runtimeType.toString() == '_VirtualizedCodeLeaf',
      );
      final renderCode = tester.renderObject<RenderVirtualizedCode>(codeFinder);
      expect(renderCode.plainText, expectedPlain);

      await tapCopyAndDrainToast(tester, sample);
    });

    testWidgets('截图模式下长代码块不启用虚拟化并正常渲染', (tester) async {
      final sample = List.generate(
        kVirtualizedCodeLineThreshold + 5,
        (i) => 'row $i',
      ).join('\n');
      await tester.pumpWidget(
        buildFromHtml(
          '<pre><code class="lang-text">$sample</code></pre>',
          screenshotMode: true,
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byType(VirtualizedCodeView), findsNothing);
    });
  });
}
