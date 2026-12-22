import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/services/migration_service.dart';
import 'package:fluxseek/theme/app_background.dart';
import 'package:fluxseek/theme/neutral_ramps.dart';
import 'package:fluxseek/theme/theme_registry.dart';
import 'package:fluxseek/theme/theme_style.dart';
import 'package:fluxseek/widgets/common/app_background_layer.dart';
import 'package:fluxseek/widgets/common/paper_texture.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    AppBackgroundLayer.debugResetCache();
  });

  group('PaperBackground & PaperTexture (FluxDO 1:1)', () {
    testWidgets('renders CustomPaint with opaque paper color', (tester) async {
      const paperColor = Color(0xFFF4EEDF);
      await tester.pumpWidget(
        const MaterialApp(home: PaperBackground(color: paperColor)),
      );

      final customPaint = tester.widget<CustomPaint>(
        find.descendant(
          of: find.byType(PaperBackground),
          matching: find.byType(CustomPaint),
        ),
      );
      expect(customPaint.painter, isNotNull);
    });

    test('only paper reading theme enables TextureStyle.paper by default', () {
      expect(ThemeRegistry.material.style.texture, TextureStyle.none);
      expect(ThemeRegistry.minimal.style.texture, TextureStyle.none);
      expect(ThemeRegistry.byId('paper').style.texture, TextureStyle.paper);
    });
  });

  group('AppBackgroundLayer (FluxDO 1:1)', () {
    testWidgets('paints opaque neutral surface base and scrim', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: AppBackgroundLayer(
            background: AppBackground(scrimLight: 0.45),
          ),
        ),
      );

      final coloredBoxes = tester
          .widgetList<ColoredBox>(
            find.descendant(
              of: find.byType(AppBackgroundLayer),
              matching: find.byType(ColoredBox),
            ),
          )
          .toList();

      expect(coloredBoxes.length, greaterThanOrEqualTo(2));
      expect(coloredBoxes.first.color, NeutralRamp.light.surface);
      expect(
        coloredBoxes.last.color,
        const Color(0xFFFFFFFF).withValues(alpha: 0.45),
      );
    });
  });

  group('Legacy paper texture preference cleanup', () {
    test(
      'MigrationService removes app_paper_texture_enabled without relogin',
      () async {
        SharedPreferences.setMockInitialValues({
          'cookie_clean_slate_v2': true,
          'cookie_clean_slate_v3': true,
          'android_native_cdp_default_off_v1': true,
          'cookie_relaxed_key_v4': true,
          MigrationService.secureKeyMigrationMarker: true,
          MigrationService.deadPrefsCleanupMarker: true,
          MigrationService.legacyPaperTexturePrefKey: true,
        });
        final prefs = await SharedPreferences.getInstance();

        await MigrationService.runAll(prefs);

        expect(
          prefs.containsKey(MigrationService.legacyPaperTexturePrefKey),
          isFalse,
        );
        expect(
          prefs.getBool(MigrationService.legacyPaperTextureCleanupMarker),
          isTrue,
        );
        expect(MigrationService.requiresRelogin, isFalse);
      },
    );
  });
}
