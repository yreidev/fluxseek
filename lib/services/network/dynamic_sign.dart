import 'dart:convert';
import 'dart:typed_data';

/// NodeSeek `x-dynamic-sign` 异常兜底值（对齐网页端 JS 行为）。
const String kDynamicSignFallback =
    'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

/// 判断请求是否需要注入 NodeSeek `x-dynamic-sign` 签名头。
///
/// 根据实测与网页端 JS：`GET /api/stardust/list` 无需签名；
/// `/api/vote/*`、`/api/stardust/payment-prepare`、`/api/stardust/send`、
/// `/api/promotion/list` 均走带签名的 API 客户端，服务端强制校验。
bool requiresDynamicSign(Uri uri) {
  final path = uri.path;
  return path == '/api/vote' ||
      path.startsWith('/api/vote/') ||
      path == '/api/stardust/payment-prepare' ||
      path == '/api/stardust/send' ||
      path == '/api/promotion/list';
}

/// 将 Dio 的 `RequestOptions.data` 规范化为待签名的请求体字符串。
String encodeRequestBodyForDynamicSign(Object? data) {
  if (data == null) return '';
  if (data is String) return data;
  if (data is List<int>) {
    return utf8.decode(data, allowMalformed: true);
  }
  if (data is Map || data is List) {
    return jsonEncode(data);
  }
  return data.toString();
}

/// 计算 NodeSeek `x-dynamic-sign`（40 位小写 SHA-1 hex）。
///
/// 算法对齐网页端：
/// `SHA-1([method, url, userAgent, body].join("\n\n"))`
String computeDynamicSign({
  required String method,
  required String url,
  required String userAgent,
  String body = '',
}) {
  try {
    final payload = '${method.toUpperCase()}\n\n$url\n\n$userAgent\n\n$body';
    return sha1Hex(payload);
  } catch (_) {
    return kDynamicSignFallback;
  }
}

/// 计算 UTF-8 字符串的 SHA-1 摘要（40 位小写十六进制，FIPS 180-4）。
String sha1Hex(String input) {
  final bytes = utf8.encode(input);
  final msgLen = bytes.length;
  final bitLen = msgLen * 8;

  // 追加 0x80，填充 0x00 至长度 ≡ 56 (mod 64)，再追加 8 字节大端 bit 长度
  final paddedLen = ((msgLen + 9 + 63) ~/ 64) * 64;
  final padded = Uint8List(paddedLen);
  padded.setRange(0, msgLen, bytes);
  padded[msgLen] = 0x80;

  final view = ByteData.sublistView(padded);
  final highBits = (bitLen ~/ 0x100000000) & 0xFFFFFFFF;
  final lowBits = bitLen & 0xFFFFFFFF;
  view.setUint32(paddedLen - 8, highBits, Endian.big);
  view.setUint32(paddedLen - 4, lowBits, Endian.big);

  var h0 = 0x67452301;
  var h1 = 0xEFCDAB89;
  var h2 = 0x98BADCFE;
  var h3 = 0x10325476;
  var h4 = 0xC3D2E1F0;

  final w = Uint32List(80);

  for (var offset = 0; offset < paddedLen; offset += 64) {
    for (var i = 0; i < 16; i++) {
      w[i] = view.getUint32(offset + i * 4, Endian.big);
    }
    for (var i = 16; i < 80; i++) {
      final x = w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16];
      w[i] = _rotl32(x, 1);
    }

    var a = h0;
    var b = h1;
    var c = h2;
    var d = h3;
    var e = h4;

    for (var i = 0; i < 80; i++) {
      final int f;
      final int k;
      if (i < 20) {
        f = (b & c) | ((~b & 0xFFFFFFFF) & d);
        k = 0x5A827999;
      } else if (i < 40) {
        f = b ^ c ^ d;
        k = 0x6ED9EBA1;
      } else if (i < 60) {
        f = (b & c) | (b & d) | (c & d);
        k = 0x8F1BBCDC;
      } else {
        f = b ^ c ^ d;
        k = 0xCA62C1D6;
      }

      final temp = (_rotl32(a, 5) + f + e + k + w[i]) & 0xFFFFFFFF;
      e = d;
      d = c;
      c = _rotl32(b, 30);
      b = a;
      a = temp;
    }

    h0 = (h0 + a) & 0xFFFFFFFF;
    h1 = (h1 + b) & 0xFFFFFFFF;
    h2 = (h2 + c) & 0xFFFFFFFF;
    h3 = (h3 + d) & 0xFFFFFFFF;
    h4 = (h4 + e) & 0xFFFFFFFF;
  }

  return '${_hex32(h0)}${_hex32(h1)}${_hex32(h2)}${_hex32(h3)}${_hex32(h4)}';
}

int _rotl32(int value, int bits) =>
    ((value << bits) | (value >>> (32 - bits))) & 0xFFFFFFFF;

String _hex32(int value) => value.toRadixString(16).padLeft(8, '0');
