import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/providers/theme_provider.dart';
import 'package:fluxseek/theme/shape_presets.dart';
import 'package:fluxseek/theme/theme_registry.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ThemeRegistry.setCustom(const []);
    ThemeState.clearThemeCache();
  });

  group('ThemeState.buildThemes memoization & ThemeVisualKey', () {
    test(
      'dragging card font slider or toggling card fields never rebuilds ThemeData',
      () async {
        final prefs = await SharedPreferences.getInstance();
        final container = ProviderContainer(
          overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
        );
        addTearDown(container.dispose);

        final notifier = container.read(themeProvider.notifier);
        final initial = container
            .read(themeProvider)
            .buildThemes(fontFamilyFallback: const ['PingFang SC', 'Roboto']);
        expect(ThemeState.debugThemeBuildCount, 1);

        // 模拟连续拖动卡片标题字号滑块 20 帧 + 切换卡片开关 + 修改自定义调色板
        for (var i = 0; i < 20; i++) {
          final size = 13.0 + (i / 19.0) * 5.0;
          await notifier.setTopicCardConfig(
            container
                .read(themeProvider)
                .topicCardConfig
                .copyWith(
                  titleFontSize: size,
                  showViews: i.isEven,
                  showTags: i.isOdd,
                  showExcerpt: i % 3 == 0,
                  maxCollapsedLines: (i % 3) + 1,
                ),
          );
          final rebuilt = container
              .read(themeProvider)
              .buildThemes(
                // 故意传入全新 List 实例，验证按值对比仍 100% 命中缓存
                fontFamilyFallback: List<String>.of(['PingFang SC', 'Roboto']),
              );
          expect(identical(rebuilt.light, initial.light), isTrue);
          expect(identical(rebuilt.dark, initial.dark), isTrue);
        }

        await notifier.addCustomColor(Colors.deepOrange);
        final afterCustomColor = container
            .read(themeProvider)
            .buildThemes(fontFamilyFallback: const ['PingFang SC', 'Roboto']);
        expect(identical(afterCustomColor.light, initial.light), isTrue);
        expect(identical(afterCustomColor.dark, initial.dark), isTrue);
        expect(ThemeState.debugThemeBuildCount, 1);
      },
    );

    test(
      'themeVisualKeyProvider ignores card config, customColors, and unused dynamicPrimary',
      () async {
        final prefs = await SharedPreferences.getInstance();
        final container = ProviderContainer(
          overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
        );
        addTearDown(container.dispose);

        var visualNotifications = 0;
        container.listen<ThemeVisualKey>(themeVisualKeyProvider, (_, _) {
          visualNotifications++;
        });

        final notifier = container.read(themeProvider.notifier);

        // 非全局视觉主题字段变化不应通知 MainApp
        await notifier.setTopicCardConfig(
          TopicCardDisplayConfig.defaults.copyWith(
            titleFontSize: 17.0,
            showAuthor: false,
            showExcerpt: true,
          ),
        );
        await notifier.addCustomColor(Colors.teal);
        notifier.setDynamicPrimary(Colors.lime); // useDynamicColor == false
        await container.pump();
        expect(visualNotifications, 0);

        // 切换 ThemeMode 应通知 MainApp 更新 themeMode，但复用已缓存 ThemeData
        final cachedBeforeMode = container
            .read(themeVisualKeyProvider)
            .buildThemes();
        expect(ThemeState.debugThemeBuildCount, 1);

        await notifier.setThemeMode(ThemeMode.dark);
        await container.pump();
        expect(visualNotifications, 1);
        final afterMode = container.read(themeVisualKeyProvider).buildThemes();
        expect(identical(afterMode.light, cachedBeforeMode.light), isTrue);
        expect(identical(afterMode.dark, cachedBeforeMode.dark), isTrue);
        expect(ThemeState.debugThemeBuildCount, 1);

        // 实际视觉主题参数变化必须重新构建并同步 UiShapes.current
        await notifier.setShapeOverride(ShapePreset.sharp);
        await container.pump();
        expect(visualNotifications, 2);
        final sharpThemes = container
            .read(themeVisualKeyProvider)
            .buildThemes();
        expect(identical(sharpThemes.light, cachedBeforeMode.light), isFalse);
        expect(UiShapes.current, ShapePreset.sharp.shapes);
        expect(ThemeState.debugThemeBuildCount, 2);

        // 切回默认圆角应命中 LRU 缓存并同步恢复 UiShapes.current
        await notifier.setShapeOverride(null);
        await container.pump();
        expect(visualNotifications, 3);
        final restoredThemes = container
            .read(themeVisualKeyProvider)
            .buildThemes();
        expect(identical(restoredThemes.light, cachedBeforeMode.light), isTrue);
        expect(UiShapes.current, ShapePreset.standard.shapes);
        expect(ThemeState.debugThemeBuildCount, 2);
      },
    );

    test(
      'updating active custom theme with same id invalidates cache',
      () async {
        final prefs = await SharedPreferences.getInstance();
        final container = ProviderContainer(
          overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
        );
        addTearDown(container.dispose);

        final notifier = container.read(themeProvider.notifier);
        final imported = await notifier.importCustomTheme(
          jsonEncode({
            'name': {'zh': '测试主题', 'en': 'Test Theme'},
            'light': {'bg': '#FFFFFF', 'fg': '#111111'},
            'dark': {'bg': '#111111', 'fg': '#EEEEEE'},
            'accents': ['#2563EB'],
          }),
        );

        final key1 = container.read(themeVisualKeyProvider);
        final themes1 = key1.buildThemes();

        final modified = imported.copyWith(
          light: imported.light!.copyWith(bg: const Color(0xFFF5F5DC)),
        );
        await notifier.saveCustomTheme(modified);

        final key2 = container.read(themeVisualKeyProvider);
        final themes2 = key2.buildThemes();

        expect(key2, isNot(key1));
        expect(identical(themes2.light, themes1.light), isFalse);
      },
    );

    testWidgets(
      'simulated MainApp watching themeVisualKeyProvider skips rebuilds on card config updates',
      (tester) async {
        final prefs = await SharedPreferences.getInstance();
        var rootBuildCount = 0;
        var cardBuildCount = 0;

        late WidgetRef capturedRef;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
            child: Consumer(
              builder: (context, ref, _) {
                capturedRef = ref;
                final visualKey = ref.watch(themeVisualKeyProvider);
                final themes = visualKey.buildThemes();
                rootBuildCount++;
                return MaterialApp(
                  themeMode: visualKey.mode,
                  theme: themes.light,
                  darkTheme: themes.dark,
                  home: Consumer(
                    builder: (context, innerRef, _) {
                      final cfg = innerRef.watch(
                        themeProvider.select((s) => s.topicCardConfig),
                      );
                      cardBuildCount++;
                      return Text('size:${cfg.titleFontSize}');
                    },
                  ),
                );
              },
            ),
          ),
        );

        expect(rootBuildCount, 1);
        expect(cardBuildCount, 1);
        expect(ThemeState.debugThemeBuildCount, 1);

        final notifier = capturedRef.read(themeProvider.notifier);
        for (var i = 0; i < 10; i++) {
          await notifier.setTopicCardConfig(
            TopicCardDisplayConfig.defaults.copyWith(
              titleFontSize: 13.0 + i * 0.5,
            ),
          );
          await tester.pump();
        }

        // 根部 MaterialApp 0 次额外重建，仅卡片 Consumer 响应更新
        expect(rootBuildCount, 1);
        expect(cardBuildCount, 11);
        expect(ThemeState.debugThemeBuildCount, 1);

        // 切换真正主题种子色时，根部才重建
        await notifier.setSeedColor(Colors.green);
        await tester.pump();
        expect(rootBuildCount, 2);
        expect(ThemeState.debugThemeBuildCount, 2);
      },
    );
  });
}
