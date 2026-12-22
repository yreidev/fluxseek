import 'package:app_icons/app_icons.dart';
import 'package:fluxseek/l10n/s.dart';
import 'package:fluxseek/services/local_notification_service.dart'
    show navigatorKey;
import 'package:fluxseek/models/category.dart';
import 'package:fluxseek/providers/category_provider.dart';
import 'package:fluxseek/providers/theme_provider.dart';
import 'package:fluxseek/theme/app_theme.dart';
import 'package:fluxseek/theme/theme_registry.dart';
import 'package:fluxseek/widgets/layout/adaptive_navigation.dart';
import 'package:fluxseek/widgets/layout/adaptive_scaffold.dart';
import 'package:fluxseek/widgets/topic/category_drawer.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'CategoryDrawer renders above bottom nav and FAB when open, and does not block taps when closed',
    (tester) async {
      SharedPreferences.setMockInitialValues({'pref_bottom_nav_floating': true});
      final prefs = await SharedPreferences.getInstance();

      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      var selectedTab = 0;
      var fabTaps = 0;
      var bodyTaps = 0;

      final themes = buildLightAndDarkThemes(
        spec: ThemeRegistry.material,
        mode: ThemeMode.light,
        pureBlack: false,
        seedColor: Colors.blue,
        schemeVariant: DynamicSchemeVariant.tonalSpot,
        m3eEnabled: true,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            categoryMapProvider.overrideWithValue(
              AsyncValue.data({
                1: Category(
                  id: 1,
                  name: '日常',
                  slug: 'daily',
                  color: '0088CC',
                  textColor: 'FFFFFF',
                ),
                2: Category(
                  id: 2,
                  name: '技术',
                  slug: 'tech',
                  color: '3AB54A',
                  textColor: 'FFFFFF',
                ),
              }),
            ),
            tagsProvider.overrideWith((ref) async => const ['VPS', 'NodeSeek']),
          ],
          child: TranslationProvider(
            child: MaterialApp(
              navigatorKey: navigatorKey,
              theme: themes.light,
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              supportedLocales: AppLocaleUtils.supportedLocales,
              home: StatefulBuilder(
                builder: (context, setState) {
                  return AdaptiveScaffold(
                    selectedIndex: selectedTab,
                    onDestinationSelected: (idx) =>
                        setState(() => selectedTab = idx),
                    destinations: const [
                      AdaptiveDestination(
                        id: 'home',
                        icon: Icon(Symbols.home_rounded),
                        selectedIcon: Icon(Symbols.home_rounded),
                        label: '首页',
                      ),
                      AdaptiveDestination(
                        id: 'profile',
                        icon: Icon(Symbols.person_rounded),
                        selectedIcon: Icon(Symbols.person_rounded),
                        label: '我的',
                      ),
                    ],
                    body: Scaffold(
                      body: Center(
                        child: FilledButton(
                          key: const ValueKey('body-btn'),
                          onPressed: () => bodyTaps++,
                          child: const Text('Body'),
                        ),
                      ),
                      floatingActionButton: FloatingActionButton(
                        key: const ValueKey('home-fab'),
                        onPressed: () => fabTaps++,
                        child: const Icon(Symbols.add_rounded),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 抽屉关闭时，正文按钮、FAB、底栏均可正常点击
      final navCenter = tester.getCenter(find.byIcon(Symbols.person_rounded));
      await tester.tap(find.byKey(const ValueKey('body-btn')));
      await tester.tap(find.byKey(const ValueKey('home-fab')));
      expect(bodyTaps, 1);
      expect(fabTaps, 1);

      // 打开分类侧栏：抽屉及遮罩位于 AdaptiveScaffold 顶层，完整遮挡底栏和 FAB
      CategoryDrawerHost.open();
      await tester.pumpAndSettle();
      expect(CategoryDrawerHost.isOpen, isTrue);
      expect(find.byType(Drawer), findsOneWidget);

      // 点击 FAB 所在位置应命中抽屉遮罩并关闭抽屉，而不是触发 FAB
      final fabCenter = tester.getCenter(find.byKey(const ValueKey('home-fab')));
      await tester.tapAt(fabCenter);
      await tester.pumpAndSettle();
      expect(fabTaps, 1);
      expect(CategoryDrawerHost.isOpen, isFalse);

      // 再次打开，点击底栏第二个 tab 位置也应被抽屉/遮罩拦截而非切 tab
      CategoryDrawerHost.open();
      await tester.pumpAndSettle();
      await tester.tapAt(navCenter);
      await tester.pumpAndSettle();
      expect(selectedTab, 0);

      // 关闭后再点底栏，正常切到第二个 tab
      CategoryDrawerHost.close();
      await tester.pumpAndSettle();
      await tester.tapAt(navCenter);
      await tester.pumpAndSettle();
      expect(selectedTab, 1);
    },
  );
}
