import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_widget_from_html/flutter_widget_from_html.dart';
import 'package:fluxseek/l10n/s.dart';
import 'package:fluxseek/models/topic.dart';
import 'package:fluxseek/pages/topic_detail_page/widgets/inline_quick_reply_sheet.dart';
import 'package:fluxseek/pages/topic_detail_page/widgets/topic_detail_overlay.dart';
import 'package:fluxseek/pages/topic_detail_page/widgets/topic_timeline.dart';
import 'package:fluxseek/providers/theme_provider.dart';
import 'package:fluxseek/utils/blur_config.dart';
import 'package:fluxseek/widgets/content/html_content/builders/combined_decorator_overlay.dart';
import 'package:fluxseek/widgets/content/html_content/builders/iframe_builder.dart';
import 'package:fluxseek/widgets/content/html_content/builders/inline_code_painter.dart';
import 'package:fluxseek/widgets/content/html_content/builders/spoiler_builder.dart';
import 'package:fluxseek/widgets/content/html_content/builders/spoiler_particles.dart';
import 'package:fluxseek/widgets/content/html_content/builders/table_builder.dart';
import 'package:fluxseek/widgets/content/html_content/image_utils.dart';
import 'package:fluxseek/widgets/content/html_content/html_widget_factory.dart';
import 'package:fluxseek/widgets/content/html_content/lazy_image.dart';
import 'package:fluxseek/widgets/content/lazy_load_scope.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:visibility_detector/visibility_detector.dart';

Post _makePost({
  required int id,
  required int postNumber,
  String username = 'alice',
  String cooked = '<p>Hello <b>NodeSeek</b> world</p>',
  DateTime? createdAt,
}) {
  final ts = createdAt ?? DateTime.utc(2026, 12, postNumber.clamp(1, 28));
  return Post(
    id: id,
    username: username,
    avatarTemplate: '',
    cooked: cooked,
    postNumber: postNumber,
    postType: 1,
    updatedAt: ts,
    createdAt: ts,
    likeCount: 0,
    replyCount: 0,
  );
}

TopicDetail _makeTopicDetail(List<Post> posts) {
  return TopicDetail(
    id: 1001,
    title: 'Perf Audit Topic',
    slug: 'perf-audit-topic',
    postsCount: posts.length,
    postStream: PostStream(
      posts: posts,
      stream: posts.map((p) => p.id).toList(),
    ),
    categoryId: 1,
    closed: false,
    archived: false,
    createdAt: DateTime.utc(2026, 12, 1),
  );
}

class _LifecycleProbe extends StatefulWidget {
  final Widget child;
  final VoidCallback onInit;
  final VoidCallback onDispose;

  const _LifecycleProbe({
    required this.child,
    required this.onInit,
    required this.onDispose,
  });

  @override
  State<_LifecycleProbe> createState() => _LifecycleProbeState();
}

class _LifecycleProbeState extends State<_LifecycleProbe> {
  @override
  void initState() {
    super.initState();
    widget.onInit();
  }

  @override
  void dispose() {
    widget.onDispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

void main() {
  setUpAll(() async {
    await LocaleSettings.setLocaleRaw('zh');
  });

  setUp(() {
    VisibilityDetectorController.instance.updateInterval = Duration.zero;
    SharedPreferences.setMockInitialValues({});
    GalleryInfo.resetDebugState();
    TopicTimelineMath.resetDebugState();
    ModalBlurCoordinator.suspendDynamicContent.value = false;
  });

  group('GalleryInfo fast-path & NodeSeek <img> extraction', () {
    test('skips DOM parsing completely for HTML without <img> or lightbox', () {
      const plainHtml =
          '<p>Just a regular NodeSeek reply with <code>inline code</code> and <a href="https://example.com">a link</a>.</p>';
      final info = GalleryInfo.fromHtml(plainHtml);

      expect(info.images, isEmpty);
      expect(GalleryInfo.debugDomParseCount, 0);
    });

    test('extracts NodeSeek content <img> while excluding emoji/sticker/onebox/web-linked badges', () {
      const html = '''
        <p>
          <img src="https://cdn.example.com/first.png" alt="First Photo">
          <img src="https://www.nodeseek.com/images/emoji/twitter/smile.png" class="emoji">
          <img src="https://www.nodeseek.com/static/image/sticker/ac01.png" class="sticker">
          <img src="https://cdn.example.com/avatar.jpg" class="avatar">
          <a href="https://github.com/org/repo"><img src="https://img.shields.io/badge/build-passing-green.svg"></a>
          <a href="https://cdn.example.com/linked-full.jpg"><img src="https://cdn.example.com/linked-thumb.jpg"></a>
        </p>
        <aside class="onebox"><img src="https://cdn.example.com/onebox-thumb.jpg"></aside>
        <div class="spoiler"><img src="https://cdn.example.com/secret.webp" title="Hidden"></div>
      ''';

      final info = GalleryInfo.fromHtml(html);

      expect(GalleryInfo.debugDomParseCount, 1);
      expect(info.images, [
        'https://cdn.example.com/first.png',
        'https://cdn.example.com/linked-full.jpg',
        'https://cdn.example.com/secret.webp',
      ]);
      expect(info.getFilename(0), 'First Photo');
      expect(info.getFilename(2), 'Hidden');
      expect(info.findIndex('https://cdn.example.com/first.png'), 0);
      expect(info.findIndex('https://cdn.example.com/linked-thumb.jpg'), 1);
      expect(info.findIndex('https://cdn.example.com/linked-full.jpg'), 1);
      expect(info.spoilerImageUrls, {'https://cdn.example.com/secret.webp'});
      expect(info.getVisibleIndices(const {}), [0, 1]);
      expect(
        info.getVisibleIndices({'https://cdn.example.com/secret.webp'}),
        [0, 1, 2],
      );

      // Second call hits LRU cache without another DOM parse
      final cached = GalleryInfo.fromHtml(html);
      expect(identical(cached, info), isTrue);
      expect(GalleryInfo.debugDomParseCount, 1);
    });
  });

  group('HtmlWidgetFactory NodeSeek image routing', () {
    testWidgets(
      'routes regular NodeSeek <img> through LazyImage with bounded ResizeImage',
      (tester) async {
        const html =
            '<p><img src="https://cdn.example.com/photo.jpg" alt="pic"></p>';
        final galleryInfo = GalleryInfo.fromHtml(html);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: LazyLoadScope(
                child: Builder(
                  builder: (context) => HtmlWidget(
                    html,
                    factoryBuilder: () => HtmlWidgetFactory(
                      context: context,
                      galleryInfo: galleryInfo,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        final lazyFinder = find.byType(LazyImage);
        expect(lazyFinder, findsOneWidget);

        final lazy = tester.widget<LazyImage>(lazyFinder);
        expect(lazy.imageProvider, isA<ResizeImage>());
        final resized = lazy.imageProvider as ResizeImage;
        expect(resized.width, isNotNull);
        expect(resized.width!, greaterThanOrEqualTo(128));
        expect(resized.width!, lessThanOrEqualTo(1600));
        expect(lazy.onTap, isNotNull);
      },
    );
  });

  group('CombinedDecoratorOverlay stable tree', () {
    testWidgets(
      'preserves child State across Frame 0 -> Frame 2+ when code & spoiler markers are detected',
      (tester) async {
        var initCount = 0;
        var disposeCount = 0;

        Widget buildTree(Object signature) {
          return MaterialApp(
            home: Scaffold(
              body: CombinedDecoratorOverlay(
                revealedSpoilers: const {},
                contentSignature: signature,
                child: _LifecycleProbe(
                  onInit: () => initCount++,
                  onDispose: () => disposeCount++,
                  child: const Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(text: 'Normal '),
                        TextSpan(
                          text: 'inlineCode()',
                          style: TextStyle(fontFamily: codeMarkerFont),
                        ),
                        TextSpan(text: ' and '),
                        TextSpan(
                          text: 'hidden text',
                          style: TextStyle(fontFamily: spoilerMarkerFont),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        }

        await tester.pumpWidget(buildTree('sig-1'));
        expect(initCount, 1);
        expect(disposeCount, 0);

        // Advance past Frame 2 scan + several inline spoiler animation ticks
        for (int i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }

        // State must NEVER have been unmounted/remounted when code + spoiler overlays appeared
        expect(initCount, 1);
        expect(disposeCount, 0);

        // Verify InlineCodePainter became active after Frame 2 scan
        final codePainters = tester
            .widgetList<CustomPaint>(find.byType(CustomPaint))
            .where((cp) => cp.painter is InlineCodePainter)
            .toList();
        expect(codePainters, isNotEmpty);

        // Identical rebuild with same signature also keeps exact same State
        await tester.pumpWidget(buildTree('sig-1'));
        await tester.pump(const Duration(milliseconds: 16));
        expect(initCount, 1);
        expect(disposeCount, 0);
      },
    );
  });

  group('Spoiler particles budget & zero child rebuild per tick', () {
    test('caps particle count well below 2000 for large spoilers', () {
      final system = SpoilerParticleSystem();
      system.initForSize(const Size(800, 600));
      expect(system.particles.length, SpoilerParticleSystem.maxParticles);
      expect(system.particles.length, lessThanOrEqualTo(360));
      expect(system.particles.length, greaterThanOrEqualTo(200));

      // Small spoiler scales down cleanly
      system.initForSize(const Size(60, 20));
      expect(system.particles.length, SpoilerParticleSystem.minParticles);
    });

    testWidgets(
      'SpoilerContent drives CustomPaint via repaint listenable with zero child rebuilds per tick and pauses on blur/TickerMode',
      (tester) async {
        var htmlBuilderCalls = 0;
        var revealed = false;
        final tickerEnabled = ValueNotifier<bool>(true);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ValueListenableBuilder<bool>(
                valueListenable: tickerEnabled,
                builder: (context, enabled, _) => TickerMode(
                  enabled: enabled,
                  child: SizedBox(
                    width: 300,
                    height: 120,
                    child: SpoilerContent(
                      innerHtml: '<p>Secret content</p>',
                      onReveal: () => revealed = true,
                      htmlBuilder: (html, style) {
                        htmlBuilderCalls++;
                        return const SizedBox(
                          width: 280,
                          height: 80,
                          child: Text('Secret content'),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

        expect(htmlBuilderCalls, 1);

        // Pump 15 frames at 60Hz: SpoilerContent must NOT call setState or rebuild htmlBuilder
        for (int i = 0; i < 15; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(htmlBuilderCalls, 1);

        // Suspend dynamic content (simulating modal BackdropFilter open)
        final release = ModalBlurCoordinator.acquire();
        await tester.pump(const Duration(milliseconds: 16));
        expect(tester.binding.hasScheduledFrame, isFalse);
        expect(htmlBuilderCalls, 1);

        // Release blur modal -> animation resumes cleanly without rebuilding child
        release();
        await tester.pump(const Duration(milliseconds: 16));
        expect(htmlBuilderCalls, 1);

        // Disable TickerMode -> pauses animation cleanly
        tickerEnabled.value = false;
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 16));
        expect(tester.binding.hasScheduledFrame, isFalse);

        // Re-enable & tap to reveal
        tickerEnabled.value = true;
        await tester.pump();
        await tester.tap(find.byType(SpoilerContent));
        await tester.pump();
        expect(revealed, isTrue);

        tickerEnabled.dispose();
      },
    );
  });

  group('Iframe deferral & Table SelectionArea trimming', () {
    testWidgets(
      'IframeWidget honors loading="lazy" and defers InAppWebView mounting',
      (tester) async {
        final lazyAttrs = IframeAttributes(
          src: 'https://example.com/embed/video',
          lazyLoad: true,
          title: 'Lazy Embed Demo',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 360,
                child: IframeWidget(attributes: lazyAttrs),
              ),
            ),
          ),
        );

        // Even after waiting 500ms in viewport, loading="lazy" must NOT mount InAppWebView
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.byType(InAppWebView), findsNothing);
        expect(find.text('Lazy Embed Demo'), findsOneWidget);
        expect(find.text('example.com'), findsOneWidget);
      },
    );

    testWidgets(
      'buildTable creates zero per-cell nested SelectionArea subtrees',
      (tester) async {
        final prefs = await SharedPreferences.getInstance();
        final tableHtml = '''
          <table>
            <thead><tr><th>Name</th><th>Link</th></tr></thead>
            <tbody>
              <tr><td><b>Alpha</b></td><td><a href="https://example.com">Docs</a></td></tr>
              <tr><td><i>Beta</i></td><td><span>Plain</span></td></tr>
            </tbody>
          </table>
        ''';
        final tableElement = html_parser
            .parseFragment(tableHtml)
            .querySelector('table')!;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
            child: TranslationProvider(
              child: MaterialApp(
                locale: const Locale('zh'),
                home: Scaffold(
                  body: Builder(
                    builder: (context) =>
                        buildTable(
                          context: context,
                          theme: Theme.of(context),
                          element: tableElement,
                        ) ??
                        const SizedBox.shrink(),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        expect(find.byType(SelectionArea), findsNothing);
        expect(find.text('Name'), findsOneWidget);
        expect(find.text('Alpha'), findsOneWidget);
      },
    );
  });

  group('TopicTimeline lazy cached snippet & cached date markers', () {
    testWidgets(
      'does NOT parse snippets or recompute date markers while scrolling when not dragging',
      (tester) async {
        final posts = List.generate(
          15,
          (i) => _makePost(
            id: 200 + i,
            postNumber: i + 1,
            cooked: '<p>Floor ${i + 1} content with <b>HTML</b></p>',
          ),
        );

        final currentFloor = ValueNotifier<int>(1);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 120,
                height: 260,
                child: ValueListenableBuilder<int>(
                  valueListenable: currentFloor,
                  builder: (context, floor, _) => TopicTimelineTrack(
                    currentFloor: floor,
                    totalFloors: 15,
                    startDate: DateTime.utc(2026, 12, 1),
                    endDate: DateTime.utc(2026, 12, 15),
                    loadedPosts: posts,
                    dragPreviewBuilder: (ctx, preview) =>
                        Text(preview.snippet ?? ''),
                  ),
                ),
              ),
            ),
          ),
        );

        expect(TopicTimelineMath.debugSnippetParseCount, 0);
        expect(TopicTimelineMath.debugDateMarkerComputeCount, 1);

        // Simulate scrolling across 10 floors while NOT dragging
        for (int f = 2; f <= 11; f++) {
          currentFloor.value = f;
          await tester.pump();
        }

        // Zero DOM snippet parses & zero redundant date marker recomputations
        expect(TopicTimelineMath.debugSnippetParseCount, 0);
        expect(TopicTimelineMath.debugDateMarkerComputeCount, 1);

        // Explicit preview lookup parses once and caches per post ID
        final p1 = TopicTimelineMath.previewForFloor(3, posts);
        expect(p1.snippet, 'Floor 3 content with HTML');
        expect(TopicTimelineMath.debugSnippetParseCount, 1);

        final p2 = TopicTimelineMath.previewForFloor(3, posts);
        expect(p2.snippet, 'Floor 3 content with HTML');
        expect(TopicTimelineMath.debugSnippetParseCount, 1);

        currentFloor.dispose();
      },
    );
  });

  group('InlineQuickReplySheet & TopicDetailOverlay rebuild/layout fixes', () {
    testWidgets(
      'InlineQuickReplySheet returns SizedBox.shrink when closed without building panel subtree',
      (tester) async {
        final session = QuickReplySessionController(topicId: 99);
        addTearDown(session.dispose);

        await tester.pumpWidget(
          TranslationProvider(
            child: MaterialApp(
              locale: const Locale('zh'),
              home: Scaffold(
                body: InlineQuickReplySheet(
                  session: session,
                  onSubmit: (_, _) async => null,
                  onExpandToFullEditor: (_) {},
                ),
              ),
            ),
          ),
        );

        // Closed state must not mount TextField or FilledButton
        expect(find.byType(TextField), findsNothing);
        expect(find.byType(CallbackShortcuts), findsNothing);

        // Opening mounts the quick reply panel
        session.open();
        await tester.pumpAndSettle();
        expect(find.byType(TextField), findsOneWidget);

        // Closing tears down the panel subtree once dismissed
        session.close(persist: false);
        await tester.pumpAndSettle();
        expect(find.byType(TextField), findsNothing);
      },
    );

    testWidgets(
      'TopicDetailOverlay uses paint-only AnimatedSlide instead of AnimatedPositioned for bar auto-hide',
      (tester) async {
        final posts = [_makePost(id: 1, postNumber: 1)];
        final detail = _makeTopicDetail(posts);

        await tester.pumpWidget(
          TranslationProvider(
            child: MaterialApp(
              locale: const Locale('zh'),
              home: MediaQuery(
                data: const MediaQueryData(size: Size(400, 800)),
                child: Scaffold(
                  body: TopicDetailOverlay(
                    showBottomBar: true,
                    autoHideEnabled: true,
                    isLoggedIn: false,
                    currentStreamIndex: 1,
                    totalCount: 1,
                    detail: detail,
                    onScrollToTop: () {},
                    onShare: () {},
                    onOpenInBrowser: () {},
                    onReply: () {},
                    onProgressTap: () {},
                  ),
                ),
              ),
            ),
          ),
        );

        expect(find.byType(AnimatedPositioned), findsNothing);
        expect(find.byType(AnimatedSlide), findsWidgets);
      },
    );
  });
}
