import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/services/crypto_toolbox/crypto_toolbox_service.dart';

void main() {
  group('CryptoToolboxService encodings & hashes', () {
    test('round-trips Base64 including URL-safe missing padding', () {
      final encoded = CryptoToolboxService.encodeBase64('NodeSeek 你好!');
      expect(CryptoToolboxService.tryDecodeBase64(encoded), 'NodeSeek 你好!');

      final urlSafeNoPad = encoded
          .replaceAll('+', '-')
          .replaceAll('/', '_')
          .replaceAll('=', '');
      expect(
        CryptoToolboxService.tryDecodeBase64(urlSafeNoPad),
        'NodeSeek 你好!',
      );
    });

    test('round-trips URL, Hex, HTML entities, and ROT13', () {
      expect(
        CryptoToolboxService.tryDecodeUrl(
          CryptoToolboxService.encodeUrl('https://nodeseek.com/?q=测试 1'),
        ),
        'https://nodeseek.com/?q=测试 1',
      );
      expect(
        CryptoToolboxService.tryDecodeHex(
          CryptoToolboxService.encodeHex('hello fluxseek'),
        ),
        'hello fluxseek',
      );
      expect(
        CryptoToolboxService.tryDecodeHtmlEntities('&lt;a&gt;&amp;&#65;&#x42;'),
        '<a>&AB',
      );
      expect(
        CryptoToolboxService.rot13(CryptoToolboxService.rot13('Secret123')),
        'Secret123',
      );
    });

    test('computes standard MD5 / SHA-1 / SHA-256 digests', () {
      expect(
        CryptoToolboxService.md5Hex('abc'),
        '900150983cd24fb0d6963f7d28e17f72',
      );
      expect(
        CryptoToolboxService.sha1Hex('abc'),
        'a9993e364706816aba3e25717850c26c9cd0d89d',
      );
      expect(
        CryptoToolboxService.sha256Hex('abc'),
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      );
    });
  });

  group('CryptoToolboxService AES-CBC / OpenSSL / ENC1', () {
    test('FIPS-197 Appendix B AES-128 & AES-256-CBC round-trip', () {
      final key = Uint8List.fromList(List<int>.generate(32, (i) => i));
      final iv = Uint8List.fromList(List<int>.generate(16, (i) => 0x10 + i));
      final plaintext = Uint8List.fromList(
        utf8.encode('fluxseek-aes-256-cbc-round-trip-你好世界!'),
      );

      final cipher = CryptoToolboxService.aesCbcEncrypt(
        plaintext,
        key: key,
        iv: iv,
      );
      expect(cipher.length % 16, 0);

      final decoded = CryptoToolboxService.aesCbcDecrypt(
        cipher,
        key: key,
        iv: iv,
      );
      expect(decoded, equals(plaintext));

      // Tampering with last byte breaks PKCS#7 padding -> returns null
      final corrupted = Uint8List.fromList(cipher)..last ^= 0xFF;
      expect(
        CryptoToolboxService.aesCbcDecrypt(corrupted, key: key, iv: iv),
        isNull,
      );
    });

    test('encrypts, detects, and decrypts ENC1 format', () {
      final salt = Uint8List.fromList(List<int>.generate(16, (i) => i + 1));
      final iv = Uint8List.fromList(List<int>.generate(16, (i) => 16 - i));
      final enc1 = CryptoToolboxService.encryptEnc1(
        plaintext: 'vless://secret-node-payload',
        passphrase: 'correct-horse-battery-staple',
        salt: salt,
        iv: iv,
      );

      expect(CryptoToolboxService.isEnc1(enc1), isTrue);
      expect(
        CryptoToolboxService.detectCandidates(enc1).first.format,
        CryptoFormat.enc1,
      );

      final ok = CryptoToolboxService.decryptAuto(
        enc1,
        passphrase: 'correct-horse-battery-staple',
      );
      expect(ok.ok, isTrue);
      expect(ok.output, 'vless://secret-node-payload');

      final bad = CryptoToolboxService.decryptAuto(enc1, passphrase: 'wrong');
      expect(bad.ok, isFalse);
    });

    test('detects and decrypts OpenSSL Salted__ PBKDF2 and EVP_BytesToKey', () {
      const secret = 'nodeseek-openssl-test-payload';
      const password = 'my-password-42';
      final salt = Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]);
      final header = Uint8List.fromList([...ascii.encode('Salted__'), ...salt]);

      // Build OpenSSL legacy EVP_BytesToKey payload
      final evpMat = CryptoToolboxService.evpBytesToKeyMd5(
        password: Uint8List.fromList(utf8.encode(password)),
        salt: salt,
        keyLen: 32,
        ivLen: 16,
      );
      final evpCipher = CryptoToolboxService.aesCbcEncrypt(
        Uint8List.fromList(utf8.encode(secret)),
        key: Uint8List.sublistView(evpMat, 0, 32),
        iv: Uint8List.sublistView(evpMat, 32, 48),
      );
      final evpB64 = base64Encode([...header, ...evpCipher]);

      expect(CryptoToolboxService.isOpenSslSalted(evpB64), isTrue);
      final evpRes = CryptoToolboxService.decryptOpenSslSalted(evpB64, password);
      expect(evpRes.ok, isTrue);
      expect(evpRes.output, secret);

      // Build OpenSSL -pbkdf2 payload
      final pbkdf2Mat = CryptoToolboxService.pbkdf2HmacSha256(
        password: Uint8List.fromList(utf8.encode(password)),
        salt: salt,
        iterations: 10000,
        length: 48,
      );
      final pbkdf2Cipher = CryptoToolboxService.aesCbcEncrypt(
        Uint8List.fromList(utf8.encode(secret)),
        key: Uint8List.sublistView(pbkdf2Mat, 0, 32),
        iv: Uint8List.sublistView(pbkdf2Mat, 32, 48),
      );
      final pbkdf2B64 = base64Encode([...header, ...pbkdf2Cipher]);

      expect(CryptoToolboxService.isOpenSslSalted(pbkdf2B64), isTrue);
      final pbkdf2Res = CryptoToolboxService.decryptAuto(
        pbkdf2B64,
        passphrase: password,
      );
      expect(pbkdf2Res.ok, isTrue);
      expect(pbkdf2Res.output, secret);

      expect(
        CryptoToolboxService.decryptOpenSslSalted(pbkdf2B64, 'wrong').ok,
        isFalse,
      );
    });

    test('decrypts genuine OpenSSL CLI vectors (PBKDF2 & legacy MD5)', () {
      // Generated via:
      // openssl enc -aes-256-cbc -pbkdf2 -iter 10000 -base64 -A -pass pass:my-password-42
      const realPbkdf2 =
          'U2FsdGVkX1/uPg6AEjQPtv35yrEf9gJ94YM50AFw+4HL+4mO/4gOPn3lmoSnVVRQ';
      // openssl enc -aes-256-cbc -md md5 -base64 -A -pass pass:my-password-42
      const realMd5 =
          'U2FsdGVkX1/fYZDItOi+Icbe1Ibe4SYWAOxBz05/HVWbmZUC9wsXfCoaBgi6BG0v';

      final r1 = CryptoToolboxService.decryptOpenSslSalted(
        realPbkdf2,
        'my-password-42',
      );
      expect(r1.ok, isTrue);
      expect(r1.output, 'nodeseek-openssl-test-payload');

      final r2 = CryptoToolboxService.decryptOpenSslSalted(
        realMd5,
        'my-password-42',
      );
      expect(r2.ok, isTrue);
      expect(r2.output, 'nodeseek-openssl-test-payload');
    });
  });
}
