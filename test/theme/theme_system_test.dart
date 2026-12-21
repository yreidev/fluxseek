import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/theme/app_colors.dart';
import 'package:fluxseek/theme/app_theme.dart';
import 'package:fluxseek/theme/color_contrast.dart';
import 'package:fluxseek/theme/custom_themes.dart';
import 'package:fluxseek/theme/neutral_ramps.dart';
import 'package:fluxseek/theme/shape_presets.dart';
import 'package:fluxseek/theme/theme_registry.dart';
import 'package:fluxseek/theme/theme_resolver.dart';
import 'package:fluxseek/theme/theme_spec.dart';
import 'package:fluxseek/theme/theme_style.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  tearDown(() {
    ThemeRegistry.resetFixed();
    ThemeRegistry.setCustom(const []);
  });

  group('ColorContrast', () {
    test('ensures WCAG AA text contrast without altering compliant colors', () {
      const black = Color(0xFF000000);
      const white = Color(0xFFFFFFFF);
      expect(ColorContrast.ensure(black, white, ColorContrast.text), black);

      final adjusted = ColorContrast.ensure(
        const Color(0xFFAAAAAA),
        white,
        ColorContrast.text,
      );
      expect(
        ColorContrast.ratio(adjusted, white),
        greaterThanOrEqualTo(ColorContrast.text),
      );
    });

    test('onFilled picks higher contrast background/foreground option', () {
      final onDark = ColorContrast.onFilled(
        const Color(0xFF101018),
        bg: const Color(0xFF181820),
        fg: const Color(0xFFFAFAFA),
      );
      expect(
        ColorContrast.ratio(onDark, const Color(0xFF101018)),
        greaterThanOrEqualTo(ColorContrast.text),
      );
    });
  });

  group('NeutralRamp', () {
    test('derive produces monotonic dark/light/pureBlack surface ladders', () {
      final pureBlackRamp = NeutralRamp.derive(
        brightness: Brightness.dark,
        surface: const Color(0xFF1E1E2E),
        onSurface: const Color(0xFFCDD6F4),
        onSurfaceVariant: const Color(0xFFA6ADC8),
        outlineVariant: const Color(0xFF45475A),
        pureBlack: true,
      );
      expect(pureBlackRamp.surface, const Color(0xFF000000));
      expect(
        pureBlackRamp.surfaceContainerLow.computeLuminance(),
        lessThan(pureBlackRamp.surfaceContainerHigh.computeLuminance()),
      );
    });
  });

  group('ThemeRegistry', () {
    test('loads built-in generated and 13 fixed non-festival themes', () {
      expect(ThemeRegistry.material.id, 'material');
      expect(ThemeRegistry.minimal.id, 'minimal');
      expect(ThemeRegistry.fixed.length, 13);
      for (final spec in ThemeRegistry.all) {
        expect(spec.id.startsWith('festival-'), isFalse);
        expect(ThemeGroup.values.map((e) => e.name), isNot(contains('festival')));
      }
      expect(ThemeRegistry.byId('nonexistent').id, ThemeRegistry.materialId);
    });
  });

  group('ThemeResolver', () {
    test('resolves generated neutral and pure black schemes cleanly', () {
      final resolved = ThemeResolver.resolve(
        spec: ThemeRegistry.minimal,
        mode: ThemeMode.dark,
        black: true,
        seed: Colors.blue,
        variant: DynamicSchemeVariant.tonalSpot,
      );
      expect(resolved.dark.surface, const Color(0xFF000000));
      expect(resolved.light.surface, NeutralRamp.zincLight.surface);
    });

    test('fixed theme pureBlack strips surface role overrides', () {
      final catppuccin = ThemeRegistry.byId('catppuccin-mocha');
      final resolved = ThemeResolver.resolve(
        spec: catppuccin,
        mode: ThemeMode.dark,
        black: true,
        seed: Colors.blue,
        variant: DynamicSchemeVariant.tonalSpot,
      );
      expect(resolved.dark.surface, const Color(0xFF000000));
    });
  });

  group('CustomThemes', () {
    test('draftFrom and export/import round-trip cleanly', () {
      final base = ThemeRegistry.byId('nord');
      final resolved = ThemeResolver.resolve(
        spec: base,
        mode: ThemeMode.system,
        black: false,
        seed: Colors.blue,
        variant: DynamicSchemeVariant.tonalSpot,
      );
      final draft = CustomThemes.draftFrom(
        base,
        name: 'My Nord',
        resolved: resolved,
      );
      final exported = CustomThemes.export(draft);
      final imported = CustomThemes.importFrom(
        exported,
        existingIds: {draft.id},
      );
      expect(imported.group, ThemeGroup.custom);
      expect(imported.id, isNot(draft.id));
      expect(imported.name['zh'], 'My Nord');
    });

    test('importFrom strips legacy festival group and fills omitted fields', () {
      final raw = jsonEncode({
        'name': {'zh': '导入测试'},
        'group': 'festival',
        'light': {'bg': '#FFFFFF', 'fg': '#111111'},
        'dark': {'bg': '#111111', 'fg': '#EEEEEE'},
        'accents': ['#2563EB'],
      });
      final spec = CustomThemes.importFrom(raw, existingIds: const {});
      expect(spec.group, ThemeGroup.custom);
      expect(spec.id.startsWith('custom-'), isTrue);
      expect(spec.light!.hues.length, AppHue.basics.length);
      expect(spec.accents.single.light, const Color(0xFF2563EB));
    });

    test('importFrom rejects invalid JSON and generated kind', () {
      expect(
        () => CustomThemes.importFrom('{invalid', existingIds: const {}),
        throwsFormatException,
      );
      expect(
        () => CustomThemes.importFrom(
          jsonEncode({'id': 'x', 'kind': 'generated', 'surface': 'tinted'}),
          existingIds: const {},
        ),
        throwsFormatException,
      );
    });
  });

  group('buildLightAndDarkThemes', () {
    test('registers M3E, shapes, emphasis, colors, style symmetrically', () {
      final pair = buildLightAndDarkThemes(
        spec: ThemeRegistry.minimal,
        mode: ThemeMode.system,
        pureBlack: true,
        seedColor: Colors.teal,
        schemeVariant: DynamicSchemeVariant.tonalSpot,
        m3eEnabled: true,
        shapeOverride: ShapePreset.sharp,
        fontFamilyFallback: const ['Noto Sans CJK SC'],
      );

      for (final theme in [pair.light, pair.dark]) {
        expect(theme.extension<M3eFlags>()?.enabled, isTrue);
        expect(theme.extension<UiShapes>(), ShapePreset.sharp.shapes);
        expect(theme.extension<UiEmphasis>(), isNotNull);
        expect(theme.extension<AppColors>(), isNotNull);
        expect(theme.extension<ThemeStyle>(), ThemeRegistry.minimal.style);
        expect(theme.extension<SegmentedCardStyle>(), isNotNull);
      }
      expect(pair.dark.colorScheme.surface, const Color(0xFF000000));
    });
  });
}
