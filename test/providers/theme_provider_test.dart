import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/providers/theme_provider.dart';
import 'package:fluxseek/theme/custom_themes.dart';
import 'package:fluxseek/theme/shape_presets.dart';
import 'package:fluxseek/theme/theme_registry.dart';
import 'package:fluxseek/theme/theme_spec.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ThemeRegistry.setCustom(const []);
  });

  group('TopicCardDisplayConfig', () {
    test('serializes, deserializes, clamps bounds, and handles missing keys', () {
      final parsed = TopicCardDisplayConfig.fromJson({
        'titleFontSize': 42,
        'maxCollapsedLines': 9,
        'showViews': true,
        'avatarLayout': 'inline',
      });
      expect(parsed.titleFontSize, TopicCardDisplayConfig.maxTitleFontSize);
      expect(parsed.maxCollapsedLines, 3);
      expect(parsed.showViews, isTrue);
      expect(parsed.avatarLayout, TopicCardAvatarLayout.inline);
      expect(parsed.showAuthor, isTrue);

      final roundTrip = TopicCardDisplayConfig.fromJson(parsed.toJson());
      expect(roundTrip, parsed);
    });

    test('discreteKey ignores titleFontSize changes', () {
      const base = TopicCardDisplayConfig();
      final resized = base.copyWith(titleFontSize: 17.5);
      final toggled = base.copyWith(showTags: false);
      expect(resized.discreteKey, base.discreteKey);
      expect(toggled.discreteKey, isNot(base.discreteKey));
    });
  });

  group('ThemeNotifier', () {
    test('loads legacy prefs cleanly with defaults for new fields', () async {
      SharedPreferences.setMockInitialValues({
        'theme_mode': 'dark',
        'seed_color': Colors.purple.toARGB32(),
        'font_family': 'miSans',
      });
      final prefs = await SharedPreferences.getInstance();
      final notifier = ThemeNotifier(prefs);

      expect(notifier.state.mode, ThemeMode.dark);
      expect(notifier.state.seedColor.toARGB32(), Colors.purple.toARGB32());
      expect(notifier.state.fontFamily, AppFontFamily.system);
      expect(notifier.state.fontFamilyName, isNull);
      expect(notifier.state.pureBlack, isFalse);
      expect(notifier.state.neutralSurface, isFalse);
      expect(notifier.state.m3eEnabled, isTrue);
      expect(notifier.state.selectedThemeId, ThemeRegistry.materialId);
    });

    test('persists pureBlack, neutralSurface, m3e, shape, and card config', () async {
      final prefs = await SharedPreferences.getInstance();
      final notifier = ThemeNotifier(prefs);

      await notifier.setPureBlack(true);
      await notifier.setNeutralSurface(true);
      await notifier.setM3eEnabled(false);
      await notifier.setShapeOverride(ShapePreset.sharp);
      final cardCfg = TopicCardDisplayConfig.defaults.copyWith(
        showViews: true,
        showExcerpt: true,
        maxCollapsedLines: 3,
        avatarLayout: TopicCardAvatarLayout.inline,
        titleFontSize: 16.5,
      );
      await notifier.setTopicCardConfig(cardCfg);

      final reloaded = ThemeNotifier(prefs);
      expect(reloaded.state.pureBlack, isTrue);
      expect(reloaded.state.neutralSurface, isTrue);
      expect(reloaded.state.selectedThemeId, ThemeRegistry.minimalId);
      expect(reloaded.state.m3eEnabled, isFalse);
      expect(reloaded.state.shapeOverride, ShapePreset.sharp);
      expect(reloaded.state.topicCardConfig, cardCfg);
    });

    test('imports, exports, selects, and deletes custom themes', () async {
      final prefs = await SharedPreferences.getInstance();
      final notifier = ThemeNotifier(prefs);

      final raw = jsonEncode({
        'name': {'zh': '夜间蓝', 'en': 'Night Blue'},
        'light': {'bg': '#F8FAFC', 'fg': '#0F172A'},
        'dark': {'bg': '#0B1120', 'fg': '#E2E8F0'},
        'accents': ['#38BDF8'],
      });

      final imported = await notifier.importCustomTheme(raw);
      expect(imported.group, ThemeGroup.custom);
      expect(notifier.state.selectedThemeId, imported.id);
      expect(prefs.getString(CustomThemes.prefsKey), isNotNull);

      final exported = notifier.exportCustomTheme(imported);
      expect(exported, contains('Night Blue'));

      await notifier.deleteCustomTheme(imported.id);
      expect(notifier.state.customThemes, isEmpty);
      expect(notifier.state.selectedThemeId, ThemeRegistry.materialId);
    });

    test('resetAppearance restores defaults while preserving custom themes', () async {
      final prefs = await SharedPreferences.getInstance();
      final notifier = ThemeNotifier(prefs);

      final saved = await notifier.importCustomTheme(
        jsonEncode({
          'name': {'zh': '保留主题', 'en': 'Kept Theme'},
          'light': {'bg': '#FFFFFF', 'fg': '#111111'},
          'dark': {'bg': '#111111', 'fg': '#EEEEEE'},
          'accents': ['#10B981'],
        }),
      );
      await notifier.setPureBlack(true);
      await notifier.setM3eEnabled(false);
      await notifier.setShapeOverride(ShapePreset.compact);
      await notifier.setTopicCardConfig(
        TopicCardDisplayConfig.defaults.copyWith(showTags: false),
      );

      await notifier.resetAppearance();
      expect(notifier.state.pureBlack, isFalse);
      expect(notifier.state.m3eEnabled, isTrue);
      expect(notifier.state.shapeOverride, isNull);
      expect(notifier.state.selectedThemeId, ThemeRegistry.materialId);
      expect(notifier.state.topicCardConfig, TopicCardDisplayConfig.defaults);
      expect(notifier.state.customThemes.map((t) => t.id), [saved.id]);
    });
  });
}
