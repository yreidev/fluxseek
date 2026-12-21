import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/pages/topic_detail_page/widgets/pure_reading_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('PureReadingUtils', () {
    test('strips HTML tags, scripts, styles, and collapses whitespace', () {
      const html = '''
        <style>.x { color: red; }</style>
        <div>Hello   <b>World</b>!</div>
        <script>alert("x")</script>
        <p>第二行\n内容</p>
      ''';
      expect(PureReadingUtils.stripHtmlToText(html), 'Hello World! 第二行 内容');
    });

    test('estimates reading minutes for empty, CJK, Latin, and mixed content', () {
      expect(PureReadingUtils.estimateReadingMinutes(''), 0);
      expect(PureReadingUtils.estimateReadingMinutes('<p>   </p>'), 0);
      expect(PureReadingUtils.estimateReadingMinutes('<p>短内容</p>'), 1);

      final cjk600 = '<p>${'测' * 600}</p>';
      expect(PureReadingUtils.estimateReadingMinutes(cjk600), 2);

      final latin400 = '<p>${List.filled(400, 'flutter').join(' ')}</p>';
      expect(PureReadingUtils.estimateReadingMinutes(latin400), 2);

      final mixed =
          '<p>${'字' * 300} ${List.filled(200, 'word').join(' ')}</p>';
      expect(PureReadingUtils.estimateReadingMinutes(mixed), 2);
    });

    test('extracts h1-h5 headings, ignores h6, and deduplicates IDs', () {
      const html = '''
        <h1 id="intro">简介</h1>
        <p>intro body</p>
        <h2>安装步骤</h2>
        <h2 id="intro">重复 ID</h2>
        <h3>细节</h3>
        <h4>更深</h4>
        <h5>最深</h5>
        <h6>忽略标题</h6>
      ''';

      final headings = PureReadingUtils.extractHeadings(html);
      expect(headings.length, 6);
      expect(headings.map((h) => h.level).toList(), [1, 2, 2, 3, 4, 5]);
      expect(headings.map((h) => h.text).toList(), [
        '简介',
        '安装步骤',
        '重复 ID',
        '细节',
        '更深',
        '最深',
      ]);
      expect(headings[0].id, 'intro');
      expect(headings[2].id, 'intro-2');
      expect(headings.map((h) => h.id).toSet().length, 6);
    });

    test('splits HTML by top-level headings for TOC anchoring', () {
      const html = '<p>前言</p><h2>一</h2><p>正文1</p><h3>二</h3><p>正文2</p>';
      final headings = PureReadingUtils.extractHeadings(html);
      final sections = PureReadingUtils.splitHtmlByHeadings(html, headings);

      expect(sections.length, 3);
      expect(sections[0].heading, isNull);
      expect(sections[0].html, contains('前言'));
      expect(sections[1].heading?.text, '一');
      expect(sections[1].html, contains('正文1'));
      expect(sections[2].heading?.text, '二');
      expect(sections[2].html, contains('正文2'));

      final noHeading = PureReadingUtils.splitHtmlByHeadings(
        '<p>plain</p>',
        const [],
      );
      expect(noHeading.length, 1);
      expect(noHeading.first.heading, isNull);
    });
  });

  group('ReaderPreferences', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('snaps font size and weight to discrete steps', () {
      expect(ReaderPreferences.snapFontSize(12), 15.0);
      expect(ReaderPreferences.snapFontSize(16.1), 17.0);
      expect(ReaderPreferences.snapFontSize(18.5), 19.0);
      expect(ReaderPreferences.snapFontSize(26), 21.0);

      expect(ReaderPreferences.snapFontWeight(300), 400);
      expect(ReaderPreferences.snapFontWeight(480), 500);
      expect(ReaderPreferences.snapFontWeight(700), 600);
    });

    test('persists preferences and scroll position in SharedPreferences', () async {
      const prefs = ReaderPreferences(
        fontSize: 19.0,
        lineSpacing: ReadingLineSpacing.relaxed,
        fontWeightValue: 500,
        paperTheme: ReadingPaperTheme.warmPaper,
      );
      await prefs.save();

      final loaded = await ReaderPreferences.load();
      expect(loaded.fontSize, 19.0);
      expect(loaded.lineSpacing, ReadingLineSpacing.relaxed);
      expect(loaded.fontWeightValue, 500);
      expect(loaded.paperTheme, ReadingPaperTheme.warmPaper);

      expect(await ReaderPreferences.loadScrollPosition(777), 0.0);
      await ReaderPreferences.saveScrollPosition(777, 420.5);
      expect(await ReaderPreferences.loadScrollPosition(777), 420.5);
      await ReaderPreferences.saveScrollPosition(777, 0.0);
      expect(await ReaderPreferences.loadScrollPosition(777), 0.0);
    });
  });
}
