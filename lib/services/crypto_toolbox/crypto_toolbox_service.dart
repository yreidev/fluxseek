import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// 嗅探到的编码/加密格式
enum CryptoFormat {
  enc1('ENC1'),
  opensslSalted('OpenSSL Salted (U2FsdGVkX1)'),
  base64('Base64'),
  urlEncoded('URL Encoded'),
  hex('Hex'),
  htmlEntity('HTML Entity');

  const CryptoFormat(this.label);
  final String label;

  bool get requiresKey => this == enc1 || this == opensslSalted;
}

/// 候选识别结果
class CryptoDetectionCandidate {
  final CryptoFormat format;
  final double confidence;
  final String? previewOutput;

  const CryptoDetectionCandidate({
    required this.format,
    required this.confidence,
    this.previewOutput,
  });
}

/// 解密/解码执行结果
class CryptoDecryptResult {
  final bool ok;
  final String? output;
  final CryptoFormat? format;
  final String? method;
  final String? error;

  const CryptoDecryptResult._({
    required this.ok,
    this.output,
    this.format,
    this.method,
    this.error,
  });

  factory CryptoDecryptResult.success({
    required String output,
    required CryptoFormat format,
    String? method,
  }) => CryptoDecryptResult._(
    ok: true,
    output: output,
    format: format,
    method: method,
  );

  factory CryptoDecryptResult.failure(
    String error, {
    CryptoFormat? format,
  }) => CryptoDecryptResult._(ok: false, error: error, format: format);
}

/// 纯 Dart 加解密工具箱（零额外 pubspec 依赖，仅依赖 `package:crypto`）。
///
/// 支持：
/// - 编码/解码：Base64（含 URL-safe 及缺省 padding）、URL、Hex、HTML 实体、ROT13
/// - 摘要：MD5、SHA-1、SHA-256、SHA-512
/// - 对称解密/加密：FIPS-197 AES-128/192/256-CBC + PKCS#7
/// - OpenSSL `Salted__` (`U2FsdGVkX1...`)：自动尝试 PBKDF2-HMAC-SHA256 与 legacy EVP_BytesToKey(MD5)
/// - `ENC1`：`ENC1:<salt_b64>:<iv_b64>:<cipher_b64>` 或 `ENC1:<b64(salt16+iv16+cipher)>`
class CryptoToolboxService {
  const CryptoToolboxService._();

  static final RegExp _urlEncodedPattern = RegExp(r'%[0-9a-fA-F]{2}');
  static final RegExp _hexPattern = RegExp(r'^[0-9a-fA-F\s:_-]+$');
  static final RegExp _base64Pattern = RegExp(r'^[A-Za-z0-9+/_-]+=*$');
  static final RegExp _htmlEntityPattern = RegExp(
    r'&(?:#\d+|#x[0-9a-fA-F]+|amp|lt|gt|quot|apos|nbsp);',
  );

  // ==================== 编码 / 解码 / 哈希 ====================

  static String encodeBase64(String input) =>
      base64Encode(utf8.encode(input));

  static String? tryDecodeBase64(String input) {
    final normalized = _normalizeBase64(input);
    if (normalized == null) return null;
    try {
      final bytes = base64Decode(normalized);
      if (bytes.isEmpty) return null;
      final decoded = utf8.decode(bytes, allowMalformed: false);
      if (!_isMostlyPrintable(decoded)) return null;
      return decoded;
    } catch (_) {
      return null;
    }
  }

  static Uint8List? tryDecodeBase64Bytes(String input) {
    final normalized = _normalizeBase64(input);
    if (normalized == null) return null;
    try {
      return Uint8List.fromList(base64Decode(normalized));
    } catch (_) {
      return null;
    }
  }

  static String? _normalizeBase64(String raw) {
    final compact = raw.trim().replaceAll(RegExp(r'\s+'), '');
    if (compact.length < 4) return null;
    if (!_base64Pattern.hasMatch(compact)) return null;
    var converted = compact.replaceAll('-', '+').replaceAll('_', '/');
    final rem = converted.length % 4;
    if (rem == 1) return null;
    if (rem > 0) {
      converted = converted.padRight(converted.length + (4 - rem), '=');
    }
    return converted;
  }

  static String encodeUrl(String input) => Uri.encodeComponent(input);

  static String? tryDecodeUrl(String input) {
    if (!_urlEncodedPattern.hasMatch(input)) return null;
    try {
      final decoded = Uri.decodeComponent(input);
      return decoded == input ? null : decoded;
    } catch (_) {
      return null;
    }
  }

  static String encodeHex(String input) {
    final bytes = utf8.encode(input);
    final buf = StringBuffer();
    for (final b in bytes) {
      buf.write(b.toRadixString(16).padLeft(2, '0'));
    }
    return buf.toString();
  }

  static String? tryDecodeHex(String input) {
    final trimmed = input.trim();
    if (!_hexPattern.hasMatch(trimmed)) return null;
    final clean = trimmed.replaceAll(RegExp(r'[\s:_-]+'), '');
    if (clean.length < 4 || clean.length.isOdd) return null;
    try {
      final bytes = Uint8List(clean.length ~/ 2);
      for (int i = 0; i < bytes.length; i++) {
        bytes[i] = int.parse(clean.substring(i * 2, i * 2 + 2), radix: 16);
      }
      final decoded = utf8.decode(bytes, allowMalformed: false);
      if (!_isMostlyPrintable(decoded)) return null;
      return decoded;
    } catch (_) {
      return null;
    }
  }

  static String encodeHtmlEntities(String input) => input
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&#39;');

  static String? tryDecodeHtmlEntities(String input) {
    if (!_htmlEntityPattern.hasMatch(input)) return null;
    final decoded = decodeHtmlEntities(input);
    return decoded == input ? null : decoded;
  }

  static String decodeHtmlEntities(String input) {
    return input.replaceAllMapped(_htmlEntityPattern, (m) {
      final token = m.group(0)!;
      switch (token) {
        case '&amp;':
          return '&';
        case '&lt;':
          return '<';
        case '&gt;':
          return '>';
        case '&quot;':
          return '"';
        case '&apos;':
          return "'";
        case '&nbsp;':
          return ' ';
      }
      if (token.startsWith('&#x') || token.startsWith('&#X')) {
        final code = int.tryParse(token.substring(3, token.length - 1), radix: 16);
        if (code != null && code >= 0 && code <= 0x10FFFF) {
          return String.fromCharCode(code);
        }
      } else if (token.startsWith('&#')) {
        final code = int.tryParse(token.substring(2, token.length - 1));
        if (code != null && code >= 0 && code <= 0x10FFFF) {
          return String.fromCharCode(code);
        }
      }
      return token;
    });
  }

  static String rot13(String input) {
    final codes = input.codeUnits.map((c) {
      if (c >= 65 && c <= 90) return ((c - 65 + 13) % 26) + 65;
      if (c >= 97 && c <= 122) return ((c - 97 + 13) % 26) + 97;
      return c;
    });
    return String.fromCharCodes(codes);
  }

  static String md5Hex(String input) =>
      md5.convert(utf8.encode(input)).toString();

  static String sha1Hex(String input) =>
      sha1.convert(utf8.encode(input)).toString();

  static String sha256Hex(String input) =>
      sha256.convert(utf8.encode(input)).toString();

  static String sha512Hex(String input) =>
      sha512.convert(utf8.encode(input)).toString();

  // ==================== 格式嗅探 ====================

  static bool isOpenSslSalted(String input) {
    final compact = input.trim().replaceAll(RegExp(r'\s+'), '');
    if (!compact.startsWith('U2FsdGVkX1')) return false;
    final raw = tryDecodeBase64Bytes(compact);
    if (raw == null || raw.length < 32) return false;
    final magic = ascii.decode(raw.sublist(0, 8), allowInvalid: true);
    return magic == 'Salted__' && (raw.length - 16) % 16 == 0;
  }

  static bool isEnc1(String input) {
    final trimmed = input.trim();
    return trimmed.startsWith('ENC1:') && trimmed.length > 10;
  }

  /// 嗅探文本中可能的编码/加密格式（按置信度降序返回）
  static List<CryptoDetectionCandidate> detectCandidates(String input) {
    final trimmed = input.trim();
    if (trimmed.isEmpty) return const [];

    final results = <CryptoDetectionCandidate>[];

    if (isEnc1(trimmed)) {
      results.add(
        const CryptoDetectionCandidate(
          format: CryptoFormat.enc1,
          confidence: 0.99,
        ),
      );
    }

    if (isOpenSslSalted(trimmed)) {
      results.add(
        const CryptoDetectionCandidate(
          format: CryptoFormat.opensslSalted,
          confidence: 0.98,
        ),
      );
    }

    final urlDecoded = tryDecodeUrl(trimmed);
    if (urlDecoded != null) {
      results.add(
        CryptoDetectionCandidate(
          format: CryptoFormat.urlEncoded,
          confidence: 0.85,
          previewOutput: urlDecoded,
        ),
      );
    }

    final htmlDecoded = tryDecodeHtmlEntities(trimmed);
    if (htmlDecoded != null) {
      results.add(
        CryptoDetectionCandidate(
          format: CryptoFormat.htmlEntity,
          confidence: 0.82,
          previewOutput: htmlDecoded,
        ),
      );
    }

    final hexDecoded = tryDecodeHex(trimmed);
    if (hexDecoded != null) {
      results.add(
        CryptoDetectionCandidate(
          format: CryptoFormat.hex,
          confidence: 0.78,
          previewOutput: hexDecoded,
        ),
      );
    }

    // 避免把纯英文短词误判为 Base64
    final compact = trimmed.replaceAll(RegExp(r'\s+'), '');
    if (!isOpenSslSalted(trimmed) &&
        (compact.contains('=') ||
            compact.contains('+') ||
            compact.contains('/') ||
            compact.length >= 8)) {
      final b64Decoded = tryDecodeBase64(trimmed);
      if (b64Decoded != null && b64Decoded != trimmed) {
        final hasPaddingOrSymbol =
            compact.contains('=') ||
            compact.contains('+') ||
            compact.contains('/');
        results.add(
          CryptoDetectionCandidate(
            format: CryptoFormat.base64,
            confidence: hasPaddingOrSymbol ? 0.9 : 0.65,
            previewOutput: b64Decoded,
          ),
        );
      }
    }

    results.sort((a, b) => b.confidence.compareTo(a.confidence));
    return results;
  }

  /// 一键智能解密/解码（无需密钥的格式可不传 [passphrase]）
  static CryptoDecryptResult decryptAuto(
    String input, {
    String passphrase = '',
    CryptoFormat? preferredFormat,
  }) {
    final trimmed = input.trim();
    if (trimmed.isEmpty) {
      return CryptoDecryptResult.failure('输入为空');
    }

    final format =
        preferredFormat ?? detectCandidates(trimmed).firstOrNull?.format;
    if (format == null) {
      return CryptoDecryptResult.failure('未识别出支持的编码或加密格式');
    }

    switch (format) {
      case CryptoFormat.enc1:
        if (passphrase.isEmpty) {
          return CryptoDecryptResult.failure('需要输入口令', format: format);
        }
        return decryptEnc1(trimmed, passphrase);
      case CryptoFormat.opensslSalted:
        if (passphrase.isEmpty) {
          return CryptoDecryptResult.failure('需要输入口令', format: format);
        }
        return decryptOpenSslSalted(trimmed, passphrase);
      case CryptoFormat.base64:
        final out = tryDecodeBase64(trimmed);
        return out != null
            ? CryptoDecryptResult.success(
                output: out,
                format: format,
                method: 'Base64 UTF-8',
              )
            : CryptoDecryptResult.failure('Base64 解码失败', format: format);
      case CryptoFormat.urlEncoded:
        final out = tryDecodeUrl(trimmed);
        return out != null
            ? CryptoDecryptResult.success(
                output: out,
                format: format,
                method: 'URL Decode',
              )
            : CryptoDecryptResult.failure('URL 解码失败', format: format);
      case CryptoFormat.hex:
        final out = tryDecodeHex(trimmed);
        return out != null
            ? CryptoDecryptResult.success(
                output: out,
                format: format,
                method: 'Hex UTF-8',
              )
            : CryptoDecryptResult.failure('Hex 解码失败', format: format);
      case CryptoFormat.htmlEntity:
        final out = tryDecodeHtmlEntities(trimmed);
        return out != null
            ? CryptoDecryptResult.success(
                output: out,
                format: format,
                method: 'HTML Entity Decode',
              )
            : CryptoDecryptResult.failure('HTML 实体解码失败', format: format);
    }
  }

  // ==================== OpenSSL / ENC1 AES-CBC ====================

  /// 解密 OpenSSL `Salted__` (`U2FsdGVkX1...`) Base64 密文。
  ///
  /// 自动依次尝试：
  /// 1. PBKDF2-HMAC-SHA256（OpenSSL 1.1+ `-pbkdf2`，默认 10000 轮）
  /// 2. Legacy `EVP_BytesToKey`（MD5，OpenSSL 默认兼容模式）
  static CryptoDecryptResult decryptOpenSslSalted(
    String base64Cipher,
    String passphrase, {
    int pbkdf2Iterations = 10000,
  }) {
    final raw = tryDecodeBase64Bytes(base64Cipher);
    if (raw == null || raw.length < 32) {
      return CryptoDecryptResult.failure(
        '无效的 OpenSSL Base64 密文',
        format: CryptoFormat.opensslSalted,
      );
    }
    final magic = ascii.decode(raw.sublist(0, 8), allowInvalid: true);
    if (magic != 'Salted__') {
      return CryptoDecryptResult.failure(
        '缺少 Salted__ 文件头',
        format: CryptoFormat.opensslSalted,
      );
    }
    final salt = Uint8List.sublistView(raw, 8, 16);
    final cipher = Uint8List.sublistView(raw, 16);
    if (cipher.isEmpty || cipher.length % 16 != 0) {
      return CryptoDecryptResult.failure(
        '密文长度不是 16 字节整数倍',
        format: CryptoFormat.opensslSalted,
      );
    }
    final passwordBytes = Uint8List.fromList(utf8.encode(passphrase));

    // 1) PBKDF2-HMAC-SHA256 (AES-256-CBC)
    final pbkdf2Material = pbkdf2HmacSha256(
      password: passwordBytes,
      salt: salt,
      iterations: pbkdf2Iterations,
      length: 48,
    );
    final pbkdf2Plain = _tryDecryptUtf8(
      cipher,
      Uint8List.sublistView(pbkdf2Material, 0, 32),
      Uint8List.sublistView(pbkdf2Material, 32, 48),
    );
    if (pbkdf2Plain != null) {
      return CryptoDecryptResult.success(
        output: pbkdf2Plain,
        format: CryptoFormat.opensslSalted,
        method: 'AES-256-CBC (PBKDF2-SHA256)',
      );
    }

    // 2) Legacy EVP_BytesToKey (MD5, AES-256-CBC)
    final evpMaterial = evpBytesToKeyMd5(
      password: passwordBytes,
      salt: salt,
      keyLen: 32,
      ivLen: 16,
    );
    final evpPlain = _tryDecryptUtf8(
      cipher,
      Uint8List.sublistView(evpMaterial, 0, 32),
      Uint8List.sublistView(evpMaterial, 32, 48),
    );
    if (evpPlain != null) {
      return CryptoDecryptResult.success(
        output: evpPlain,
        format: CryptoFormat.opensslSalted,
        method: 'AES-256-CBC (EVP_BytesToKey MD5)',
      );
    }

    return CryptoDecryptResult.failure(
      '口令错误或不支持的加密参数',
      format: CryptoFormat.opensslSalted,
    );
  }

  /// 生成 `ENC1:<salt_b64>:<iv_b64>:<cipher_b64>` 密文（PBKDF2-HMAC-SHA256 + AES-256-CBC）
  static String encryptEnc1({
    required String plaintext,
    required String passphrase,
    required Uint8List salt,
    required Uint8List iv,
    int iterations = 10000,
  }) {
    if (salt.length != 16) {
      throw ArgumentError.value(salt.length, 'salt', 'ENC1 salt 必须为 16 字节');
    }
    if (iv.length != 16) {
      throw ArgumentError.value(iv.length, 'iv', 'ENC1 iv 必须为 16 字节');
    }
    final key = pbkdf2HmacSha256(
      password: Uint8List.fromList(utf8.encode(passphrase)),
      salt: salt,
      iterations: iterations,
      length: 32,
    );
    final cipher = aesCbcEncrypt(
      Uint8List.fromList(utf8.encode(plaintext)),
      key: key,
      iv: iv,
    );
    return 'ENC1:${base64Encode(salt)}:${base64Encode(iv)}:${base64Encode(cipher)}';
  }

  /// 解密 `ENC1:<salt_b64>:<iv_b64>:<cipher_b64>` 或 `ENC1:<b64(salt16+iv16+cipher)>`
  static CryptoDecryptResult decryptEnc1(
    String encoded,
    String passphrase, {
    int iterations = 10000,
  }) {
    final trimmed = encoded.trim();
    if (!trimmed.startsWith('ENC1:')) {
      return CryptoDecryptResult.failure(
        '不是合法的 ENC1 格式',
        format: CryptoFormat.enc1,
      );
    }
    final rest = trimmed.substring(5);
    final parts = rest.split(':');
    Uint8List? salt;
    Uint8List? iv;
    Uint8List? cipher;

    if (parts.length == 3) {
      salt = tryDecodeBase64Bytes(parts[0]);
      iv = tryDecodeBase64Bytes(parts[1]);
      cipher = tryDecodeBase64Bytes(parts[2]);
    } else if (parts.length == 1) {
      final combined = tryDecodeBase64Bytes(parts[0]);
      if (combined != null && combined.length >= 48) {
        salt = Uint8List.sublistView(combined, 0, 16);
        iv = Uint8List.sublistView(combined, 16, 32);
        cipher = Uint8List.sublistView(combined, 32);
      }
    }

    if (salt == null ||
        iv == null ||
        cipher == null ||
        iv.length != 16 ||
        cipher.isEmpty ||
        cipher.length % 16 != 0) {
      return CryptoDecryptResult.failure(
        'ENC1 密文结构损坏',
        format: CryptoFormat.enc1,
      );
    }

    final key = pbkdf2HmacSha256(
      password: Uint8List.fromList(utf8.encode(passphrase)),
      salt: salt,
      iterations: iterations,
      length: 32,
    );
    final plain = _tryDecryptUtf8(cipher, key, iv);
    if (plain == null) {
      return CryptoDecryptResult.failure(
        '口令错误或密文已损坏',
        format: CryptoFormat.enc1,
      );
    }
    return CryptoDecryptResult.success(
      output: plain,
      format: CryptoFormat.enc1,
      method: 'ENC1 (AES-256-CBC / PBKDF2-SHA256)',
    );
  }

  /// OpenSSL `EVP_BytesToKey`（MD5，迭代 1 次）
  static Uint8List evpBytesToKeyMd5({
    required Uint8List password,
    required Uint8List salt,
    required int keyLen,
    required int ivLen,
  }) {
    final total = keyLen + ivLen;
    final out = BytesBuilder(copy: false);
    Uint8List prev = Uint8List(0);
    while (out.length < total) {
      final buf = BytesBuilder(copy: false)
        ..add(prev)
        ..add(password)
        ..add(salt);
      prev = Uint8List.fromList(md5.convert(buf.toBytes()).bytes);
      out.add(prev);
    }
    final bytes = out.toBytes();
    return Uint8List.fromList(bytes.sublist(0, total));
  }

  /// RFC 2898 PBKDF2-HMAC-SHA256
  static Uint8List pbkdf2HmacSha256({
    required Uint8List password,
    required Uint8List salt,
    required int iterations,
    required int length,
  }) {
    final hmac = Hmac(sha256, password);
    final blocks = (length + 31) ~/ 32;
    final out = BytesBuilder(copy: false);

    for (int blockIndex = 1; blockIndex <= blocks; blockIndex++) {
      final saltWithIndex = Uint8List(salt.length + 4);
      saltWithIndex.setRange(0, salt.length, salt);
      saltWithIndex[salt.length] = (blockIndex >> 24) & 0xff;
      saltWithIndex[salt.length + 1] = (blockIndex >> 16) & 0xff;
      saltWithIndex[salt.length + 2] = (blockIndex >> 8) & 0xff;
      saltWithIndex[salt.length + 3] = blockIndex & 0xff;

      var u = Uint8List.fromList(hmac.convert(saltWithIndex).bytes);
      final t = Uint8List.fromList(u);
      for (int iter = 1; iter < iterations; iter++) {
        u = Uint8List.fromList(hmac.convert(u).bytes);
        for (int j = 0; j < t.length; j++) {
          t[j] ^= u[j];
        }
      }
      out.add(t);
    }
    return Uint8List.fromList(out.toBytes().sublist(0, length));
  }

  static String? _tryDecryptUtf8(
    Uint8List cipher,
    Uint8List key,
    Uint8List iv,
  ) {
    try {
      final plainBytes = aesCbcDecrypt(cipher, key: key, iv: iv);
      if (plainBytes == null) return null;
      return utf8.decode(plainBytes, allowMalformed: false);
    } catch (_) {
      return null;
    }
  }

  static bool _isMostlyPrintable(String value) {
    if (value.isEmpty) return false;
    int controlCount = 0;
    for (final rune in value.runes) {
      final isAllowedControl = rune == 9 || rune == 10 || rune == 13;
      if (!isAllowedControl && (rune < 32 || rune == 127)) {
        controlCount++;
      }
    }
    return controlCount == 0 || (controlCount / value.runes.length) < 0.05;
  }

  // ==================== 纯 Dart FIPS-197 AES-CBC ====================

  /// AES-128/192/256-CBC 加密（PKCS#7 填充）
  static Uint8List aesCbcEncrypt(
    Uint8List plaintext, {
    required Uint8List key,
    required Uint8List iv,
  }) {
    if (iv.length != 16) {
      throw ArgumentError.value(iv.length, 'iv', 'IV 必须为 16 字节');
    }
    final aes = _AesCipher(key);
    final padLen = 16 - (plaintext.length % 16);
    final padded = Uint8List(plaintext.length + padLen);
    padded.setRange(0, plaintext.length, plaintext);
    padded.fillRange(plaintext.length, padded.length, padLen);

    final out = Uint8List(padded.length);
    final prev = Uint8List.fromList(iv);
    final block = Uint8List(16);

    for (int offset = 0; offset < padded.length; offset += 16) {
      for (int i = 0; i < 16; i++) {
        block[i] = padded[offset + i] ^ prev[i];
      }
      final encrypted = aes.encryptBlock(block);
      out.setRange(offset, offset + 16, encrypted);
      prev.setRange(0, 16, encrypted);
    }
    return out;
  }

  /// AES-128/192/256-CBC 解密并校验/去除 PKCS#7 填充；填充非法返回 null。
  static Uint8List? aesCbcDecrypt(
    Uint8List ciphertext, {
    required Uint8List key,
    required Uint8List iv,
  }) {
    if (iv.length != 16 ||
        ciphertext.isEmpty ||
        ciphertext.length % 16 != 0) {
      return null;
    }
    final aes = _AesCipher(key);
    final out = Uint8List(ciphertext.length);
    final prev = Uint8List.fromList(iv);
    final block = Uint8List(16);

    for (int offset = 0; offset < ciphertext.length; offset += 16) {
      block.setRange(0, 16, ciphertext, offset);
      final decrypted = aes.decryptBlock(block);
      for (int i = 0; i < 16; i++) {
        out[offset + i] = decrypted[i] ^ prev[i];
      }
      prev.setRange(0, 16, block);
    }

    // 校验 PKCS#7 填充
    final padLen = out.last;
    if (padLen < 1 || padLen > 16 || padLen > out.length) return null;
    for (int i = out.length - padLen; i < out.length; i++) {
      if (out[i] != padLen) return null;
    }
    return Uint8List.sublistView(out, 0, out.length - padLen);
  }
}

/// FIPS-197 AES 单块实现（支持 128/192/256 位密钥）
class _AesCipher {
  final int _rounds;
  final Uint8List _roundKeys;

  _AesCipher(Uint8List key)
    : _rounds = _roundsForKeyLength(key.length),
      _roundKeys = _expandKey(key);

  static int _roundsForKeyLength(int len) => switch (len) {
    16 => 10,
    24 => 12,
    32 => 14,
    _ => throw ArgumentError.value(len, 'key', 'AES 密钥长度仅支持 16/24/32 字节'),
  };

  static const List<int> _sBox = <int>[
    0x63, 0x7c, 0x77, 0x7b, 0xf2, 0x6b, 0x6f, 0xc5, 0x30, 0x01, 0x67, 0x2b, 0xfe, 0xd7, 0xab, 0x76,
    0xca, 0x82, 0xc9, 0x7d, 0xfa, 0x59, 0x47, 0xf0, 0xad, 0xd4, 0xa2, 0xaf, 0x9c, 0xa4, 0x72, 0xc0,
    0xb7, 0xfd, 0x93, 0x26, 0x36, 0x3f, 0xf7, 0xcc, 0x34, 0xa5, 0xe5, 0xf1, 0x71, 0xd8, 0x31, 0x15,
    0x04, 0xc7, 0x23, 0xc3, 0x18, 0x96, 0x05, 0x9a, 0x07, 0x12, 0x80, 0xe2, 0xeb, 0x27, 0xb2, 0x75,
    0x09, 0x83, 0x2c, 0x1a, 0x1b, 0x6e, 0x5a, 0xa0, 0x52, 0x3b, 0xd6, 0xb3, 0x29, 0xe3, 0x2f, 0x84,
    0x53, 0xd1, 0x00, 0xed, 0x20, 0xfc, 0xb1, 0x5b, 0x6a, 0xcb, 0xbe, 0x39, 0x4a, 0x4c, 0x58, 0xcf,
    0xd0, 0xef, 0xaa, 0xfb, 0x43, 0x4d, 0x33, 0x85, 0x45, 0xf9, 0x02, 0x7f, 0x50, 0x3c, 0x9f, 0xa8,
    0x51, 0xa3, 0x40, 0x8f, 0x92, 0x9d, 0x38, 0xf5, 0xbc, 0xb6, 0xda, 0x21, 0x10, 0xff, 0xf3, 0xd2,
    0xcd, 0x0c, 0x13, 0xec, 0x5f, 0x97, 0x44, 0x17, 0xc4, 0xa7, 0x7e, 0x3d, 0x64, 0x5d, 0x19, 0x73,
    0x60, 0x81, 0x4f, 0xdc, 0x22, 0x2a, 0x90, 0x88, 0x46, 0xee, 0xb8, 0x14, 0xde, 0x5e, 0x0b, 0xdb,
    0xe0, 0x32, 0x3a, 0x0a, 0x49, 0x06, 0x24, 0x5c, 0xc2, 0xd3, 0xac, 0x62, 0x91, 0x95, 0xe4, 0x79,
    0xe7, 0xc8, 0x37, 0x6d, 0x8d, 0xd5, 0x4e, 0xa9, 0x6c, 0x56, 0xf4, 0xea, 0x65, 0x7a, 0xae, 0x08,
    0xba, 0x78, 0x25, 0x2e, 0x1c, 0xa6, 0xb4, 0xc6, 0xe8, 0xdd, 0x74, 0x1f, 0x4b, 0xbd, 0x8b, 0x8a,
    0x70, 0x3e, 0xb5, 0x66, 0x48, 0x03, 0xf6, 0x0e, 0x61, 0x35, 0x57, 0xb9, 0x86, 0xc1, 0x1d, 0x9e,
    0xe1, 0xf8, 0x98, 0x11, 0x69, 0xd9, 0x8e, 0x94, 0x9b, 0x1e, 0x87, 0xe9, 0xce, 0x55, 0x28, 0xdf,
    0x8c, 0xa1, 0x89, 0x0d, 0xbf, 0xe6, 0x42, 0x68, 0x41, 0x99, 0x2d, 0x0f, 0xb0, 0x54, 0xbb, 0x16,
  ];

  static const List<int> _invSBox = <int>[
    0x52, 0x09, 0x6a, 0xd5, 0x30, 0x36, 0xa5, 0x38, 0xbf, 0x40, 0xa3, 0x9e, 0x81, 0xf3, 0xd7, 0xfb,
    0x7c, 0xe3, 0x39, 0x82, 0x9b, 0x2f, 0xff, 0x87, 0x34, 0x8e, 0x43, 0x44, 0xc4, 0xde, 0xe9, 0xcb,
    0x54, 0x7b, 0x94, 0x32, 0xa6, 0xc2, 0x23, 0x3d, 0xee, 0x4c, 0x95, 0x0b, 0x42, 0xfa, 0xc3, 0x4e,
    0x08, 0x2e, 0xa1, 0x66, 0x28, 0xd9, 0x24, 0xb2, 0x76, 0x5b, 0xa2, 0x49, 0x6d, 0x8b, 0xd1, 0x25,
    0x72, 0xf8, 0xf6, 0x64, 0x86, 0x68, 0x98, 0x16, 0xd4, 0xa4, 0x5c, 0xcc, 0x5d, 0x65, 0xb6, 0x92,
    0x6c, 0x70, 0x48, 0x50, 0xfd, 0xed, 0xb9, 0xda, 0x5e, 0x15, 0x46, 0x57, 0xa7, 0x8d, 0x9d, 0x84,
    0x90, 0xd8, 0xab, 0x00, 0x8c, 0xbc, 0xd3, 0x0a, 0xf7, 0xe4, 0x58, 0x05, 0xb8, 0xb3, 0x45, 0x06,
    0xd0, 0x2c, 0x1e, 0x8f, 0xca, 0x3f, 0x0f, 0x02, 0xc1, 0xaf, 0xbd, 0x03, 0x01, 0x13, 0x8a, 0x6b,
    0x3a, 0x91, 0x11, 0x41, 0x4f, 0x67, 0xdc, 0xea, 0x97, 0xf2, 0xcf, 0xce, 0xf0, 0xb4, 0xe6, 0x73,
    0x96, 0xac, 0x74, 0x22, 0xe7, 0xad, 0x35, 0x85, 0xe2, 0xf9, 0x37, 0xe8, 0x1c, 0x75, 0xdf, 0x6e,
    0x47, 0xf1, 0x1a, 0x71, 0x1d, 0x29, 0xc5, 0x89, 0x6f, 0xb7, 0x62, 0x0e, 0xaa, 0x18, 0xbe, 0x1b,
    0xfc, 0x56, 0x3e, 0x4b, 0xc6, 0xd2, 0x79, 0x20, 0x9a, 0xdb, 0xc0, 0xfe, 0x78, 0xcd, 0x5a, 0xf4,
    0x1f, 0xdd, 0xa8, 0x33, 0x88, 0x07, 0xc7, 0x31, 0xb1, 0x12, 0x10, 0x59, 0x27, 0x80, 0xec, 0x5f,
    0x60, 0x51, 0x7f, 0xa9, 0x19, 0xb5, 0x4a, 0x0d, 0x2d, 0xe5, 0x7a, 0x9f, 0x93, 0xc9, 0x9c, 0xef,
    0xa0, 0xe0, 0x3b, 0x4d, 0xae, 0x2a, 0xf5, 0xb0, 0xc8, 0xeb, 0xbb, 0x3c, 0x83, 0x53, 0x99, 0x61,
    0x17, 0x2b, 0x04, 0x7e, 0xba, 0x77, 0xd6, 0x26, 0xe1, 0x69, 0x14, 0x63, 0x55, 0x21, 0x0c, 0x7d,
  ];

  static const List<int> _rCon = <int>[
    0x00, 0x01, 0x02, 0x04, 0x08, 0x10, 0x20, 0x40, 0x80, 0x1b, 0x36,
  ];

  static Uint8List _expandKey(Uint8List key) {
    final nk = key.length ~/ 4;
    final nr = _roundsForKeyLength(key.length);
    final expanded = Uint8List((nr + 1) * 16);
    expanded.setRange(0, key.length, key);

    final temp = Uint8List(4);
    int bytesGenerated = key.length;
    int rConIter = 1;
    while (bytesGenerated < expanded.length) {
      temp.setRange(0, 4, expanded, bytesGenerated - 4);
      if (bytesGenerated % key.length == 0) {
        final t0 = temp[0];
        temp[0] = _sBox[temp[1]] ^ _rCon[rConIter++];
        temp[1] = _sBox[temp[2]];
        temp[2] = _sBox[temp[3]];
        temp[3] = _sBox[t0];
      } else if (nk > 6 && bytesGenerated % key.length == 16) {
        temp[0] = _sBox[temp[0]];
        temp[1] = _sBox[temp[1]];
        temp[2] = _sBox[temp[2]];
        temp[3] = _sBox[temp[3]];
      }
      for (int i = 0; i < 4; i++) {
        expanded[bytesGenerated] = expanded[bytesGenerated - key.length] ^ temp[i];
        bytesGenerated++;
      }
    }
    return expanded;
  }

  static int _xtime(int a) => ((a << 1) ^ (((a >> 7) & 1) * 0x1b)) & 0xff;

  static int _mul(int a, int b) {
    int res = 0;
    int x = a;
    int y = b;
    while (y != 0) {
      if ((y & 1) != 0) res ^= x;
      x = _xtime(x);
      y >>= 1;
    }
    return res & 0xff;
  }

  Uint8List encryptBlock(Uint8List input) {
    final s = Uint8List.fromList(input);
    _addRoundKey(s, 0);
    for (int round = 1; round < _rounds; round++) {
      _subBytes(s);
      _shiftRows(s);
      _mixColumns(s);
      _addRoundKey(s, round);
    }
    _subBytes(s);
    _shiftRows(s);
    _addRoundKey(s, _rounds);
    return s;
  }

  Uint8List decryptBlock(Uint8List input) {
    final s = Uint8List.fromList(input);
    _addRoundKey(s, _rounds);
    for (int round = _rounds - 1; round >= 1; round--) {
      _invShiftRows(s);
      _invSubBytes(s);
      _addRoundKey(s, round);
      _invMixColumns(s);
    }
    _invShiftRows(s);
    _invSubBytes(s);
    _addRoundKey(s, 0);
    return s;
  }

  void _addRoundKey(Uint8List s, int round) {
    final offset = round * 16;
    for (int i = 0; i < 16; i++) {
      s[i] ^= _roundKeys[offset + i];
    }
  }

  static void _subBytes(Uint8List s) {
    for (int i = 0; i < 16; i++) {
      s[i] = _sBox[s[i]];
    }
  }

  static void _invSubBytes(Uint8List s) {
    for (int i = 0; i < 16; i++) {
      s[i] = _invSBox[s[i]];
    }
  }

  static void _shiftRows(Uint8List s) {
    int t = s[1];
    s[1] = s[5];
    s[5] = s[9];
    s[9] = s[13];
    s[13] = t;

    t = s[2];
    s[2] = s[10];
    s[10] = t;
    t = s[6];
    s[6] = s[14];
    s[14] = t;

    t = s[15];
    s[15] = s[11];
    s[11] = s[7];
    s[7] = s[3];
    s[3] = t;
  }

  static void _invShiftRows(Uint8List s) {
    int t = s[13];
    s[13] = s[9];
    s[9] = s[5];
    s[5] = s[1];
    s[1] = t;

    t = s[2];
    s[2] = s[10];
    s[10] = t;
    t = s[6];
    s[6] = s[14];
    s[14] = t;

    t = s[3];
    s[3] = s[7];
    s[7] = s[11];
    s[11] = s[15];
    s[15] = t;
  }

  static void _mixColumns(Uint8List s) {
    for (int c = 0; c < 4; c++) {
      final i = c * 4;
      final a0 = s[i];
      final a1 = s[i + 1];
      final a2 = s[i + 2];
      final a3 = s[i + 3];
      s[i] = _mul(a0, 2) ^ _mul(a1, 3) ^ a2 ^ a3;
      s[i + 1] = a0 ^ _mul(a1, 2) ^ _mul(a2, 3) ^ a3;
      s[i + 2] = a0 ^ a1 ^ _mul(a2, 2) ^ _mul(a3, 3);
      s[i + 3] = _mul(a0, 3) ^ a1 ^ a2 ^ _mul(a3, 2);
    }
  }

  static void _invMixColumns(Uint8List s) {
    for (int c = 0; c < 4; c++) {
      final i = c * 4;
      final a0 = s[i];
      final a1 = s[i + 1];
      final a2 = s[i + 2];
      final a3 = s[i + 3];
      s[i] = _mul(a0, 0x0e) ^ _mul(a1, 0x0b) ^ _mul(a2, 0x0d) ^ _mul(a3, 0x09);
      s[i + 1] =
          _mul(a0, 0x09) ^ _mul(a1, 0x0e) ^ _mul(a2, 0x0b) ^ _mul(a3, 0x0d);
      s[i + 2] =
          _mul(a0, 0x0d) ^ _mul(a1, 0x09) ^ _mul(a2, 0x0e) ^ _mul(a3, 0x0b);
      s[i + 3] =
          _mul(a0, 0x0b) ^ _mul(a1, 0x0d) ^ _mul(a2, 0x09) ^ _mul(a3, 0x0e);
    }
  }
}
