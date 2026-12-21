import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/services/ocr/apple_vision_ocr.dart';
import 'package:fluxseek/services/ocr/local_ocr_service.dart';
import 'package:fluxseek/services/ocr/privacy_detector.dart';
import 'package:image/image.dart' as img;

OcrTextLine _line(String text, {double top = 10, int rowIndex = 0, double left = 10}) {
  final width = text.length * 10.0;
  final charBounds = [
    for (var i = 0; i < text.length; i++)
      Rect.fromLTRB(left + i * 10.0, top, left + (i + 1) * 10.0, top + 20.0),
  ];
  return OcrTextLine(
    text: text,
    bounds: Rect.fromLTRB(left, top, left + width, top + 20.0),
    charBounds: charBounds,
    rowIndex: rowIndex,
  );
}

OcrResult _ocr(List<OcrTextLine> lines) =>
    OcrResult(imageWidth: 1000, imageHeight: 600, lines: lines);

void main() {
  group('PrivacyDetector.detectText', () {
    test('detects IPv4 while skipping loopback, unspecified and version tags', () {
      final regions = PrivacyDetector.detectText(
        _ocr([
          _line('server 192.168.10.25 local 127.0.0.1 any 0.0.0.0 bc 255.255.255.255 ver v1.2.3.4'),
        ]),
      );
      final ips = regions.where((r) => r.category == PrivacyCategory.ipAddress).toList();
      expect(ips.map((e) => e.preview), ['192.168.10.25']);
    });

    test('detects IPv6 (full and compressed) while excluding ::1, :: and timestamps', () {
      final regions = PrivacyDetector.detectText(
        _ocr([
          _line('addr 2001:db8::1 full 2001:0db8:85a3:0000:0000:8a2e:0370:7334', top: 10, rowIndex: 0),
          _line('loop ::1 unspec :: time 12:34:56', top: 40, rowIndex: 1),
        ]),
      );
      final ips = regions.where((r) => r.category == PrivacyCategory.ipAddress).toList();
      expect(ips.map((e) => e.preview), [
        '2001:db8::1',
        '2001:0db8:85a3:0000:0000:8a2e:0370:7334',
      ]);
    });

    test('detects email and phone numbers', () {
      final regions = PrivacyDetector.detectText(
        _ocr([
          _line('contact alice.dev@example.com or +86 138-1234-5678'),
        ]),
      );
      expect(
        regions.map((r) => (r.category, r.preview)),
        containsAll([
          (PrivacyCategory.email, 'alice.dev@example.com'),
          (PrivacyCategory.phone, '+86 138-1234-5678'),
        ]),
      );
    });

    test('validates Chinese 18-digit ID card check digit', () {
      expect(PrivacyDetector.isValidChineseIdCard('11010519491231002X'), isTrue);
      expect(PrivacyDetector.isValidChineseIdCard('110105194912310021'), isFalse);

      final regions = PrivacyDetector.detectText(
        _ocr([_line('ID 11010519491231002X fake 110105194912310021')]),
      );
      final ids = regions.where((r) => r.category == PrivacyCategory.idCard).toList();
      expect(ids.map((e) => e.preview), ['11010519491231002X']);
    });

    test('validates bank card numbers with Luhn', () {
      expect(PrivacyDetector.passesLuhn('6222021234567890'), isFalse);
      expect(PrivacyDetector.passesLuhn('4539148803436467'), isTrue);
      expect(PrivacyDetector.passesLuhn('0000000000000000'), isFalse);

      final regions = PrivacyDetector.detectText(
        _ocr([_line('card 4539 1488 0343 6467')]),
      );
      final cards = regions.where((r) => r.category == PrivacyCategory.bankCard).toList();
      expect(cards.map((e) => e.preview), ['4539 1488 0343 6467']);
    });

    test('detects API keys, tokens, Bearer and key-value secrets with top priority', () {
      final regions = PrivacyDetector.detectText(
        _ocr([
          _line('sk-proj-1234567890abcdefghijklmnop', top: 10, rowIndex: 0),
          _line('Authorization: Bearer super_secret_token_value_12345', top: 40, rowIndex: 1),
          _line('api_key=my_private_key_abcdef123', top: 70, rowIndex: 2),
          _line('ghp_1234567890abcdefghij12345678', top: 100, rowIndex: 3),
        ]),
      );
      final secrets = regions.where((r) => r.category == PrivacyCategory.secret).toList();
      expect(secrets.length, 4);
    });

    test('detects same-line context labels and adjacent row columns', () {
      final regions = PrivacyDetector.detectText(
        _ocr([
          _line('微信号：alice_secret_wx', top: 10, rowIndex: 0),
          _line('收货人', top: 40, rowIndex: 1, left: 10),
          _line('张三丰', top: 40, rowIndex: 1, left: 120),
        ]),
      );
      final accounts = regions.where((r) => r.category == PrivacyCategory.account).toList();
      expect(accounts.map((e) => e.preview), ['alice_secret_wx', '张三丰']);
    });
  });

  group('PrivacyDetector.detectQrCodes', () {
    test('returns empty list on blank image without throwing', () async {
      final blank = img.Image(width: 120, height: 120);
      img.fill(blank, color: img.ColorRgb8(255, 255, 255));
      final png = Uint8List.fromList(img.encodePng(blank));
      expect(await PrivacyDetector.detectQrCodes(png), isEmpty);
    });
  });

  group('OCR helpers', () {
    test('AppleVisionOcr.assignReadingOrderRows groups same row left-to-right', () {
      final ordered = AppleVisionOcr.assignReadingOrderRows([
        (
          text: 'Right',
          bounds: const Rect.fromLTRB(200, 10, 260, 30),
          charBounds: const [],
        ),
        (
          text: 'Left',
          bounds: const Rect.fromLTRB(20, 12, 70, 32),
          charBounds: const [],
        ),
        (
          text: 'NextRow',
          bounds: const Rect.fromLTRB(20, 60, 120, 80),
          charBounds: const [],
        ),
      ]);
      expect(ordered.map((e) => (e.text, e.rowIndex)), [
        ('Left', 0),
        ('Right', 0),
        ('NextRow', 1),
      ]);
    });

    test('shouldUseSystemOcrEngine respects availability check', () async {
      expect(
        await shouldUseSystemOcrEngine(availabilityCheck: () async => true),
        isTrue,
      );
      expect(
        await shouldUseSystemOcrEngine(availabilityCheck: () async => false),
        isFalse,
      );
    });

    test('LocalOcrService.isNativeUnavailableError detects missing symbol errors', () {
      expect(
        LocalOcrService.isNativeUnavailableError(
          const OcrNativeUnavailableException(),
        ),
        isTrue,
      );
      expect(
        LocalOcrService.isNativeUnavailableError(
          ArgumentError("Couldn't resolve native function 'TfLiteModelCreate'"),
        ),
        isTrue,
      );
      expect(
        LocalOcrService.isNativeUnavailableError(const FormatException('bad png')),
        isFalse,
      );
    });
  });
}
