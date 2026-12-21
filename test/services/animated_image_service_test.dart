import 'dart:convert';
import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/services/animated_image_service.dart';
import 'package:fluxseek/services/avif_image_provider.dart';
import 'package:native_animated_image/native_animated_image.dart';

void main() {
  group('AnimatedImageService.detectFromBytes', () {
    test('detects GIF87a and GIF89a', () {
      expect(
        AnimatedImageService.detectFromBytes(
          Uint8List.fromList(ascii.encode('GIF87a\x01\x00')),
        ),
        AnimatedImageFormat.gif,
      );
      expect(
        AnimatedImageService.detectFromBytes(
          Uint8List.fromList(ascii.encode('GIF89a\x01\x00')),
        ),
        AnimatedImageFormat.gif,
      );
    });

    test('distinguishes static PNG and APNG', () {
      final staticPng = _buildPng([
        ('IHDR', Uint8List(13)),
        ('IDAT', Uint8List.fromList([1, 2, 3])),
        ('IEND', Uint8List(0)),
      ]);
      expect(
        AnimatedImageService.detectFromBytes(staticPng),
        AnimatedImageFormat.staticImage,
      );

      final apng = _buildPng([
        ('IHDR', Uint8List(13)),
        ('acTL', Uint8List(8)),
        ('IDAT', Uint8List.fromList([1, 2, 3])),
        ('IEND', Uint8List(0)),
      ]);
      expect(
        AnimatedImageService.detectFromBytes(apng),
        AnimatedImageFormat.apng,
      );

      final lateActlPng = _buildPng([
        ('IHDR', Uint8List(13)),
        ('IDAT', Uint8List.fromList([1, 2, 3])),
        ('acTL', Uint8List(8)),
        ('IEND', Uint8List(0)),
      ]);
      expect(
        AnimatedImageService.detectFromBytes(lateActlPng),
        AnimatedImageFormat.staticImage,
      );
    });

    test('distinguishes static WebP and animated WebP', () {
      final staticVp8x = Uint8List(10)..[0] = 0x10;
      expect(
        AnimatedImageService.detectFromBytes(
          _buildWebp([('VP8X', staticVp8x)]),
        ),
        AnimatedImageFormat.staticImage,
      );

      final animatedVp8x = Uint8List(10)..[0] = 0x02;
      expect(
        AnimatedImageService.detectFromBytes(
          _buildWebp([('VP8X', animatedVp8x)]),
        ),
        AnimatedImageFormat.animatedWebp,
      );

      expect(
        AnimatedImageService.detectFromBytes(
          _buildWebp([('ANIM', Uint8List(6))]),
        ),
        AnimatedImageFormat.animatedWebp,
      );
    });

    test('detects AVIF major and compatible brands', () {
      expect(
        AnimatedImageService.detectFromBytes(_buildFtyp('avif', const [])),
        AnimatedImageFormat.avif,
      );
      expect(
        AnimatedImageService.detectFromBytes(_buildFtyp('mif1', const ['avis'])),
        AnimatedImageFormat.avif,
      );
      expect(
        AnimatedImageService.detectFromBytes(_buildFtyp('heic', const ['heix'])),
        AnimatedImageFormat.staticImage,
      );
    });

    test('returns staticImage for empty, truncated, or JPEG bytes', () {
      expect(
        AnimatedImageService.detectFromBytes(Uint8List(0)),
        AnimatedImageFormat.staticImage,
      );
      expect(
        AnimatedImageService.detectFromBytes(Uint8List.fromList([0xFF, 0xD8])),
        AnimatedImageFormat.staticImage,
      );
      expect(
        AnimatedImageService.detectFromBytes(
          Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46]),
        ),
        AnimatedImageFormat.staticImage,
      );
    });
  });

  group('AnimatedImageService.detect priority', () {
    test('prefers magic bytes over content-type and URL', () {
      final staticPng = _buildPng([
        ('IHDR', Uint8List(13)),
        ('IDAT', Uint8List(2)),
        ('IEND', Uint8List(0)),
      ]);
      expect(
        AnimatedImageService.detect(
          bytes: staticPng,
          contentType: 'image/gif',
          url: 'https://example.com/fake.gif',
        ),
        AnimatedImageFormat.staticImage,
      );
    });

    test('uses content-type before URL when bytes are absent', () {
      expect(
        AnimatedImageService.detect(
          contentType: 'image/avif; charset=utf-8',
          url: 'https://example.com/image.png',
        ),
        AnimatedImageFormat.avif,
      );
      expect(
        AnimatedImageService.detect(url: 'https://example.com/anim.gif?w=200'),
        AnimatedImageFormat.gif,
      );
    });
  });

  group('AnimatedImageService.createProvider', () {
    final cacheManager = _FakeCacheManager();

    test('routes GIF/APNG/animated WebP to NativeAnimatedImageProvider', () {
      final gifProvider = AnimatedImageService.createProvider(
        url: 'https://example.com/a.gif',
        cacheManager: cacheManager,
      );
      expect(gifProvider, isA<NativeAnimatedImageProvider>());

      final apngProvider = AnimatedImageService.createProvider(
        url: 'https://example.com/a.png',
        contentType: 'image/apng',
        cacheManager: cacheManager,
      );
      expect(apngProvider, isA<NativeAnimatedImageProvider>());

      final webpBytes = _buildWebp([('VP8X', Uint8List(10)..[0] = 0x02)]);
      final webpProvider = AnimatedImageService.createProvider(
        url: 'https://example.com/a.webp',
        bytes: webpBytes,
        cacheManager: cacheManager,
      );
      expect(webpProvider, isA<NativeAnimatedImageProvider>());
    });

    test('routes AVIF to AvifImageProvider', () {
      final provider = AnimatedImageService.createProvider(
        url: 'https://example.com/a.avif',
        cacheManager: cacheManager,
        memCacheWidth: 256,
      );
      expect(provider, isA<AvifImageProvider>());
      final avif = provider as AvifImageProvider;
      expect(avif.singleFrame, isTrue);
      expect(avif.targetSize, 256);
    });

    test('routes static images to CachedNetworkImageProvider or MemoryImage', () {
      final netProvider = AnimatedImageService.createProvider(
        url: 'https://example.com/a.jpg',
        cacheManager: cacheManager,
      );
      expect(netProvider, isA<CachedNetworkImageProvider>());

      final staticBytes = _buildPng([
        ('IHDR', Uint8List(13)),
        ('IDAT', Uint8List(2)),
        ('IEND', Uint8List(0)),
      ]);
      final memProvider = AnimatedImageService.createProvider(
        url: 'https://example.com/a.png',
        bytes: staticBytes,
        cacheManager: cacheManager,
      );
      expect(memProvider, isA<MemoryImage>());

      final resizedMem = AnimatedImageService.createProvider(
        url: 'https://example.com/a.png',
        bytes: staticBytes,
        cacheManager: cacheManager,
        memCacheWidth: 128,
      );
      expect(resizedMem, isA<ResizeImage>());
    });

    test('forceStandardFallback bypasses NativeAnimatedImageProvider', () {
      final fallback = AnimatedImageService.createProvider(
        url: 'https://example.com/a.gif',
        cacheManager: cacheManager,
        forceStandardFallback: true,
      );
      expect(fallback, isA<CachedNetworkImageProvider>());
    });
  });
}

Uint8List _buildPng(List<(String, Uint8List)> chunks) {
  final builder = BytesBuilder()
    ..add(const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
  for (final (type, data) in chunks) {
    final len = ByteData(4)..setUint32(0, data.length, Endian.big);
    builder
      ..add(len.buffer.asUint8List())
      ..add(ascii.encode(type))
      ..add(data)
      ..add(const [0, 0, 0, 0]);
  }
  return builder.toBytes();
}

Uint8List _buildWebp(List<(String, Uint8List)> chunks) {
  final body = BytesBuilder()..add(ascii.encode('WEBP'));
  for (final (fourCc, data) in chunks) {
    final len = ByteData(4)..setUint32(0, data.length, Endian.little);
    body
      ..add(ascii.encode(fourCc))
      ..add(len.buffer.asUint8List())
      ..add(data);
    if (data.length.isOdd) {
      body.addByte(0);
    }
  }
  final bodyBytes = body.toBytes();
  final totalLen = ByteData(4)..setUint32(0, bodyBytes.length, Endian.little);
  return (BytesBuilder()
        ..add(ascii.encode('RIFF'))
        ..add(totalLen.buffer.asUint8List())
        ..add(bodyBytes))
      .toBytes();
}

Uint8List _buildFtyp(String major, List<String> compatible) {
  final size = 16 + compatible.length * 4;
  final header = ByteData(4)..setUint32(0, size, Endian.big);
  final builder = BytesBuilder()
    ..add(header.buffer.asUint8List())
    ..add(ascii.encode('ftyp'))
    ..add(ascii.encode(major))
    ..add(const [0, 0, 0, 0]);
  for (final brand in compatible) {
    builder.add(ascii.encode(brand));
  }
  return builder.toBytes();
}

class _FakeCacheManager implements BaseCacheManager {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
