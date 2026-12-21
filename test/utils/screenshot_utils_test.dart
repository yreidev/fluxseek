import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/utils/screenshot_utils.dart';
import 'package:image/image.dart' as img;

void main() {
  group('ScreenshotUtils.planCaptureChunks', () {
    test('returns empty list for invalid dimensions', () {
      expect(
        ScreenshotUtils.planCaptureChunks(
          widgetWidth: 0,
          widgetHeight: 100,
          pixelRatio: 2,
        ),
        isEmpty,
      );
      expect(
        ScreenshotUtils.planCaptureChunks(
          widgetWidth: 100,
          widgetHeight: -1,
          pixelRatio: 2,
        ),
        isEmpty,
      );
      expect(
        ScreenshotUtils.planCaptureChunks(
          widgetWidth: 100,
          widgetHeight: 100,
          pixelRatio: 0,
        ),
        isEmpty,
      );
    });

    test('produces single chunk within texture limit', () {
      final chunks = ScreenshotUtils.planCaptureChunks(
        widgetWidth: 400,
        widgetHeight: 800,
        pixelRatio: 2.0,
      );
      expect(chunks, hasLength(1));
      expect(chunks.first.logicalBounds.top, 0);
      expect(chunks.first.logicalBounds.height, 800);
      expect(chunks.first.expectedPixelHeight, 1600);
    });

    test('splits tall screenshot into contiguous chunks <= texture limit', () {
      final chunks = ScreenshotUtils.planCaptureChunks(
        widgetWidth: 540,
        widgetHeight: 5000,
        pixelRatio: 2.0,
        textureLimit: 4096,
      );
      expect(chunks.length, 3);
      var coveredHeight = 0.0;
      for (final chunk in chunks) {
        expect(chunk.logicalBounds.top, closeTo(coveredHeight, 1e-6));
        expect(chunk.logicalBounds.height * 2.0, lessThanOrEqualTo(4096));
        coveredHeight += chunk.logicalBounds.height;
      }
      expect(coveredHeight, closeTo(5000, 1e-6));
    });

    test('bounds single chunk height for ultra-wide widgets via pixel budget', () {
      final chunks = ScreenshotUtils.planCaptureChunks(
        widgetWidth: 2048,
        widgetHeight: 2000,
        pixelRatio: 2.0,
        textureLimit: 4096,
        chunkPixelBudget: 4096 * 512,
      );
      expect(chunks.length, greaterThan(1));
      for (final chunk in chunks) {
        final px = chunk.logicalBounds.width * 2 * chunk.expectedPixelHeight;
        expect(px, lessThanOrEqualTo(4096 * 512 + 4096));
      }
    });
  });

  group('ScreenshotUtils.encodeRgbaChunksToPng', () {
    test('crc32 matches standard IEEE vector', () {
      expect(ScreenshotUtils.crc32(ascii.encode('123456789')), 0xCBF43926);
    });

    test('stitches multiple RGBA chunks into valid decodable PNG', () {
      const width = 4;
      const height = 5;
      final topChunk = Uint8List(width * 2 * 4);
      final bottomChunk = Uint8List(width * 3 * 4);

      for (var y = 0; y < 2; y++) {
        for (var x = 0; x < width; x++) {
          final i = (y * width + x) * 4;
          topChunk[i] = 255;
          topChunk[i + 1] = x * 40;
          topChunk[i + 2] = y * 80;
          topChunk[i + 3] = 255;
        }
      }
      for (var y = 0; y < 3; y++) {
        for (var x = 0; x < width; x++) {
          final i = (y * width + x) * 4;
          bottomChunk[i] = 20;
          bottomChunk[i + 1] = 180;
          bottomChunk[i + 2] = (y * 50 + x * 10);
          bottomChunk[i + 3] = 255;
        }
      }

      final png = ScreenshotUtils.encodeRgbaChunksToPng(
        width: width,
        height: height,
        chunks: [
          (rgba: topChunk, chunkWidth: width, chunkHeight: 2),
          (rgba: bottomChunk, chunkWidth: width, chunkHeight: 3),
        ],
      );

      // 验证 PNG 魔数
      expect(png.sublist(0, 8), [137, 80, 78, 71, 13, 10, 26, 10]);

      final decoded = img.decodePng(png);
      expect(decoded, isNotNull);
      expect(decoded!.width, width);
      expect(decoded.height, height);

      final seamTop = decoded.getPixel(2, 1);
      expect([seamTop.r.toInt(), seamTop.g.toInt(), seamTop.b.toInt(), seamTop.a.toInt()], [255, 80, 80, 255]);

      final seamBottom = decoded.getPixel(3, 2);
      expect([seamBottom.r.toInt(), seamBottom.g.toInt(), seamBottom.b.toInt(), seamBottom.a.toInt()], [20, 180, 30, 255]);

      final lastPixel = decoded.getPixel(1, 4);
      expect([lastPixel.r.toInt(), lastPixel.g.toInt(), lastPixel.b.toInt(), lastPixel.a.toInt()], [20, 180, 110, 255]);
    });

    test('pads missing trailing rows so PNG remains valid', () {
      final chunk = Uint8List(2 * 1 * 4)
        ..setAll(0, [10, 20, 30, 255, 40, 50, 60, 255]);
      final png = ScreenshotUtils.encodeRgbaChunksToPng(
        width: 2,
        height: 3,
        chunks: [(rgba: chunk, chunkWidth: 2, chunkHeight: 1)],
      );
      final decoded = img.decodePng(png);
      expect(decoded, isNotNull);
      expect(decoded!.height, 3);
      expect(decoded.getPixel(0, 2).a.toInt(), 0);
    });
  });

  group('ScreenshotUtils.detectImageExtension', () {
    test('detects PNG, JPEG, GIF, AVIF and avis magic bytes', () {
      expect(
        ScreenshotUtils.detectImageExtension(
          Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 0]),
        ),
        'png',
      );
      expect(
        ScreenshotUtils.detectImageExtension(
          Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 0, 0, 0, 0, 0, 0, 0, 0]),
        ),
        'jpg',
      );
      expect(
        ScreenshotUtils.detectImageExtension(
          Uint8List.fromList(ascii.encode('GIF89a......')),
        ),
        'gif',
      );
      expect(
        ScreenshotUtils.detectImageExtension(
          Uint8List.fromList([0, 0, 0, 0, ...ascii.encode('ftypavif')]),
        ),
        'avif',
      );
      expect(
        ScreenshotUtils.detectImageExtension(
          Uint8List.fromList([0, 0, 0, 0, ...ascii.encode('ftypavis')]),
        ),
        'avif',
      );
      expect(
        ScreenshotUtils.detectImageExtension(Uint8List.fromList([1, 2, 3, 4])),
        isNull,
      );
    });
  });
}
