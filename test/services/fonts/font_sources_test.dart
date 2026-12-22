import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/services/fonts/font_archive.dart';
import 'package:fluxseek/services/fonts/font_catalog.dart';
import 'package:fluxseek/services/fonts/font_sources.dart';

void main() {
  const wenKai = FontCatalogEntry(
    id: 'lxgw-wenkai',
    family: 'LXGW WenKai',
    slot: FontSlot.body,
    names: {'zh': '霞鹜文楷', 'en': 'LXGW WenKai'},
    license: 'OFL-1.1',
    packageName: '@fontpkg/lxgw-wen-kai',
    version: '1.520.0',
    file: 'LXGWWenKai-Regular.ttf',
    size: 24744500,
    sha256: '8d6ba638ac9553413354cfaab97637c1cd778444e259441ea1e5f8fb2c697fba',
    tarball: FontTarballInfo(size: 38466627, integrity: 'sha512-dummy'),
  );

  const sourceHanSerif = FontCatalogEntry(
    id: 'source-han-serif',
    family: 'Source Han Serif SC',
    slot: FontSlot.body,
    names: {'zh': '思源宋体', 'en': 'Source Han Serif'},
    license: 'OFL-1.1',
    packageName: '@fontpkg/source-han-serif-sc-vf',
    version: '2.3.3',
    file: 'SourceHanSerifSC-VF.ttf',
    size: 59925144,
    sha256: '78b3620b612554d6811ede71614ea100e5af4cd7a4ca26c570704061f8b176a9',
    tarball: FontTarballInfo(size: 53329814, integrity: 'sha512-dummy'),
  );

  test('exposes 5 built-in mirrors with safe range flags', () {
    expect(FontSources.builtinMirrors.length, 5);
    expect(
      FontSources.builtinMirrors.map((m) => m.id).toSet(),
      {
        FontSourceMode.npmmirror,
        FontSourceMode.fastly,
        FontSourceMode.jsdelivr,
        FontSourceMode.unpkg,
        FontSourceMode.npmjs,
      },
    );
    expect(FontSources.mirrorFor(FontSourceMode.npmmirror)!.rangeSafe, isTrue);
    expect(FontSources.mirrorFor(FontSourceMode.jsdelivr)!.rangeSafe, isFalse);
    expect(FontSources.mirrorFor(FontSourceMode.fastly)!.rangeSafe, isFalse);
  });

  test('skips jsDelivr mirrors for files exceeding 50 MiB', () {
    final candidates = FontSources.buildCandidates(
      entry: sourceHanSerif,
      mode: FontSourceMode.auto,
    );
    final sources = candidates.map((c) => c.source).toSet();
    expect(sources, isNot(contains(FontSourceMode.jsdelivr)));
    expect(sources, isNot(contains(FontSourceMode.fastly)));
    expect(sources, contains(FontSourceMode.npmmirror));
    expect(sources, contains(FontSourceMode.unpkg));
    expect(sources, contains(FontSourceMode.npmjs));
  });

  test('includes jsDelivr mirrors for files under 50 MiB', () {
    final candidates = FontSources.buildCandidates(
      entry: wenKai,
      mode: FontSourceMode.auto,
    );
    final sources = candidates.map((c) => c.source).toSet();
    expect(sources, contains(FontSourceMode.jsdelivr));
    expect(sources, contains(FontSourceMode.fastly));
  });

  test('probeOrder sorts mirrors by ascending latency with failures last', () async {
    final order = await FontSources.probeOrder(
      probeOverride: (mirror) async => switch (mirror.id) {
        FontSourceMode.unpkg => const Duration(milliseconds: 20),
        FontSourceMode.npmmirror => const Duration(milliseconds: 80),
        FontSourceMode.fastly => null,
        FontSourceMode.jsdelivr => const Duration(milliseconds: 50),
        FontSourceMode.npmjs => const Duration(milliseconds: 120),
        _ => null,
      },
    );

    expect(order, [
      FontSourceMode.unpkg,
      FontSourceMode.jsdelivr,
      FontSourceMode.npmmirror,
      FontSourceMode.npmjs,
      FontSourceMode.fastly,
    ]);
  });

  test('custom URL template validation and prioritization', () {
    expect(
      FontSources.isValidCustomTemplate(
        'https://mirror.example.com/{pkg}@{ver}/{file}',
      ),
      isTrue,
    );
    expect(FontSources.isValidCustomTemplate('ftp://bad/{pkg}/{ver}/{file}'), isFalse);
    expect(FontSources.isValidCustomTemplate('https://missing-placeholder.com'), isFalse);

    final candidates = FontSources.buildCandidates(
      entry: wenKai,
      mode: FontSourceMode.custom,
      customTemplate: 'https://mirror.example.com/{pkg}@{ver}/{file}',
    );
    expect(candidates.first.source, FontSourceMode.custom);
    expect(
      candidates.first.url,
      'https://mirror.example.com/@fontpkg/lxgw-wen-kai@1.520.0/LXGWWenKai-Regular.ttf',
    );
  });

  test('FontArchive verifies SHA-256 and SRI SHA-512 integrity', () {
    final bytes = 'fluxseek-font-test'.codeUnits;
    final hex = FontArchive.sha256BytesHex(bytes);
    final sri = FontArchive.sha512Sri(bytes);

    expect(FontArchive.verifySha256(bytes, hex), isTrue);
    expect(FontArchive.verifySha256(bytes, '0000'), isFalse);
    expect(FontArchive.verifySri(bytes, sri), isTrue);
    expect(FontArchive.verifySri(bytes, 'sha512-invalid'), isFalse);
  });
}
