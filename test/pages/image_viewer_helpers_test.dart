import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/pages/image_viewer_page.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('ImageViewerHelpers.computeDecodeCap', () {
    test('clamps between 2048 and 8192 using longestSide * 3', () {
      expect(ImageViewerHelpers.computeDecodeCap(0), 2048);
      expect(ImageViewerHelpers.computeDecodeCap(double.nan), 2048);
      expect(ImageViewerHelpers.computeDecodeCap(500), 2048);
      expect(ImageViewerHelpers.computeDecodeCap(1200), 3600);
      expect(ImageViewerHelpers.computeDecodeCap(4000), 8192);
    });
  });

  group('ImageViewerHelpers.isLongImage', () {
    test('identifies tall screenshots and rejects regular photos', () {
      const viewport = Size(400, 800);
      expect(
        ImageViewerHelpers.isLongImage(const Size(1080, 4000), viewport),
        isTrue,
      );
      expect(
        ImageViewerHelpers.isLongImage(const Size(1200, 900), viewport),
        isFalse,
      );
      expect(
        ImageViewerHelpers.isLongImage(const Size(1080, 1080), viewport),
        isFalse,
      );
    });
  });

  group('ImageViewerHelpers.computeDoubleTapTarget', () {
    const viewport = Size(400, 800);

    test('resets to 1.0 when already zoomed in', () {
      final result = ImageViewerHelpers.computeDoubleTapTarget(
        currentScale: 2.3,
        tapPosition: const Offset(100, 100),
        viewportSize: viewport,
        imageSize: const Size(1080, 4000),
      );
      expect(result.targetScale, 1.0);
      expect(result.anchor, const Offset(200, 400));
      expect(result.isFitWidth, isFalse);
    });

    test('fits width anchored at top for long images', () {
      const imgSize = Size(1080, 4320); // 1:4 竖长图
      final result = ImageViewerHelpers.computeDoubleTapTarget(
        currentScale: 1.0,
        tapPosition: const Offset(120, 500),
        viewportSize: viewport,
        imageSize: imgSize,
        maxScale: 4.0,
      );
      expect(result.isFitWidth, isTrue);
      // containedWidth = 800 * (1080 / 4320) = 200 -> fitWidth = 400 / 200 = 2.0
      expect(result.targetScale, closeTo(2.0, 0.01));
      expect(result.anchor, const Offset(200, 0));
    });

    test('keeps tap anchor for standard images', () {
      final result = ImageViewerHelpers.computeDoubleTapTarget(
        currentScale: 1.0,
        tapPosition: const Offset(123, 456),
        viewportSize: viewport,
        imageSize: const Size(1600, 900),
        maxScale: 4.0,
      );
      expect(result.isFitWidth, isFalse);
      expect(result.targetScale, greaterThan(1.4));
      expect(result.anchor, const Offset(123, 456));
    });
  });

  group('ImageViewerHelpers.computeActualSizeScale', () {
    test('computes 1:1 physical scale properly', () {
      final scale = ImageViewerHelpers.computeActualSizeScale(
        imageSize: const Size(1600, 800),
        viewportSize: const Size(400, 800),
        devicePixelRatio: 2.0,
      );
      // containedWidth = 400 -> renderedPhysicalWidth = 800 -> scale = 2.0
      expect(scale, closeTo(2.0, 0.01));
    });
  });

  group('ImageViewerHelpers.computePreloadIndices', () {
    test('prioritizes forward indices when swiping forward', () {
      expect(
        ImageViewerHelpers.computePreloadIndices(
          currentIndex: 2,
          totalCount: 6,
          lastDirection: 1,
        ),
        [3, 4, 1],
      );
    });

    test('prioritizes backward indices when swiping backward', () {
      expect(
        ImageViewerHelpers.computePreloadIndices(
          currentIndex: 3,
          totalCount: 6,
          lastDirection: -1,
        ),
        [2, 1, 4],
      );
    });

    test('handles boundaries and single image', () {
      expect(
        ImageViewerHelpers.computePreloadIndices(
          currentIndex: 0,
          totalCount: 1,
          lastDirection: 1,
        ),
        isEmpty,
      );
      expect(
        ImageViewerHelpers.computePreloadIndices(
          currentIndex: 0,
          totalCount: 3,
          lastDirection: 0,
        ),
        [1],
      );
      expect(
        ImageViewerHelpers.computePreloadIndices(
          currentIndex: 2,
          totalCount: 3,
          lastDirection: 1,
        ),
        [1],
      );
    });
  });

  group('ImageViewerHelpers misc utilities', () {
    test('rotates quarter turns cleanly with wraparound', () {
      expect(ImageViewerHelpers.nextQuarterTurn(0, 1), 1);
      expect(ImageViewerHelpers.nextQuarterTurn(3, 1), 0);
      expect(ImageViewerHelpers.nextQuarterTurn(0, -1), 3);
    });

    test('detects backdrop taps outside image rect', () {
      const rect = Rect.fromLTWH(100, 100, 200, 300);
      expect(
        ImageViewerHelpers.isBackdropTap(
          tapPosition: const Offset(50, 200),
          imageRect: rect,
        ),
        isTrue,
      );
      expect(
        ImageViewerHelpers.isBackdropTap(
          tapPosition: const Offset(150, 200),
          imageRect: rect,
        ),
        isFalse,
      );
      expect(
        ImageViewerHelpers.isBackdropTap(
          tapPosition: const Offset(10, 10),
          imageRect: null,
        ),
        isFalse,
      );
    });

    test('detects SVG/AVIF URLs and wraps ResizeImage when enabled', () {
      expect(
        ImageViewerHelpers.isLikelySvgUrl('https://example.com/a.SVG?v=1'),
        isTrue,
      );
      expect(
        ImageViewerHelpers.isLikelyAvifUrl('https://example.com/a.avif'),
        isTrue,
      );
      final base = const NetworkImage('https://example.com/a.png');
      expect(
        ImageViewerHelpers.wrapViewerProvider(
          base,
          maxDimension: 2048,
          allowResize: true,
        ),
        isA<ResizeImage>(),
      );
      expect(
        ImageViewerHelpers.wrapViewerProvider(
          base,
          maxDimension: 2048,
          allowResize: false,
        ),
        same(base),
      );
    });
  });
}
