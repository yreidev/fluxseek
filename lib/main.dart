import 'dart:async';
import 'dart:io';

import 'package:catcher_2/catcher_2.dart';
import 'package:chinese_font_library/chinese_font_library.dart';
import 'package:common_ui/common_ui.dart'
    show
        DesktopScrollInteractionBehavior,
        GlassCaptureHost,
        GlassSettingsScope,
        GlassSurface,
        InteractionPageRoute,
        PageBackgroundScope;
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_acrylic/flutter_acrylic.dart' as acrylic;
import 'package:native_animated_image/native_animated_image.dart';
import 'package:video_player_media_kit/video_player_media_kit.dart';
import 'pages/topics_page.dart';
import 'widgets/topic/category_drawer.dart' show CategoryDrawerHost;
import 'pages/data_management_page.dart';
import 'providers/nodeseek_providers.dart';
import 'providers/locale_provider.dart';
import 'widgets/ai/builtin_presets_factory.dart';
import 'services/auth_issue_notice_service.dart';
import 'services/nodeseek/node_seek_client.dart';
import 'providers/app_state_refresher.dart';
import 'services/highlighter_service.dart';
import 'widgets/common/notification_icon_button.dart';
import 'widgets/common/smart_avatar.dart';
import 'widgets/markdown_editor/image_privacy_mask_page.dart';
import 'services/display_mode_service.dart';
import 'services/media_geometry_memo.dart';
import 'utils/idle_task.dart';
import 'utils/image_decode_gate.dart';
import 'utils/scroll_busy_signal.dart';
import 'utils/startup_perf_tracker.dart';
import 'services/network/cookie/android_cdp_feature.dart';
import 'services/network/cookie/csrf_token_service.dart';
import 'services/network/cookie/cookie_jar_service.dart';
import 'services/network/adapters/cronet_fallback_service.dart';
import 'services/local_notification_service.dart';
import 'services/data_management/cache_size_service.dart';
import 'services/app_cache_manager.dart';
import 'services/toast_service.dart';
import 'widgets/common/loading_spinner.dart';
import 'l10n/s.dart';

import 'services/preloaded_data_service.dart';
import 'services/network/doh/network_settings_service.dart';
import 'services/network/proxy/proxy_settings_service.dart';
import 'services/network/webview/webview_adapter_settings_service.dart';
import 'services/cf_challenge_logger.dart';
import 'services/cf_challenge_service.dart';
import 'services/cf_clearance_refresh_service.dart';
import 'services/clipboard_topic_link_service.dart';
import 'services/fonts/font_download_service.dart';
import 'services/browser_tabs.dart';
import 'services/navigation/back_exit_guard.dart';
import 'services/navigation/keyboard_focus_guard.dart';
import 'services/update_service.dart';
import 'services/update_checker_helper.dart';
import 'services/deep_link_service.dart';
import 'services/connectivity_service.dart';
import 'services/log/json_file_handler.dart';
import 'services/log/log_writer.dart';
import 'services/log/logger_utils.dart';
import 'services/download_service.dart';
import 'services/migration_service.dart';
import 'services/navigation/app_route_observer.dart';
import 'services/window_state_service.dart';
import 'services/windows_webview_environment_service.dart';
import 'models/user.dart';
import 'constants.dart';
import 'providers/connectivity_provider.dart';
import 'utils/dialog_utils.dart';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:ai_model_manager/ai_model_manager.dart';
import 'services/network/adapters/platform_adapter.dart';
import 'services/network/adapters/webview_http_adapter.dart';
import 'providers/preferences_provider.dart';
import 'providers/theme_provider.dart';
import 'package:dynamic_color/dynamic_color.dart';
import 'widgets/preheat_gate.dart';
import 'widgets/onboarding_gate.dart';
import 'widgets/layout/adaptive_scaffold.dart';
import 'widgets/layout/adaptive_navigation.dart';
import 'widgets/layout/android_hyper_os_insets_clamp.dart';
import 'widgets/layout/immersive_insets_hold.dart';
import 'widgets/browser/browser_dock_host.dart';
import 'theme/app_background.dart';
import 'theme/app_theme.dart' show AppThemeBridge;
import 'theme/theme_style.dart' show TextureStyle;
import 'widgets/common/app_background_layer.dart';
import 'widgets/common/app_glass_settings.dart';
import 'widgets/common/paper_texture.dart';
import 'widgets/esc_fallback_observer.dart';
import 'settings/definitions/appearance_defs.dart';
import 'widgets/notification/notification_quick_panel.dart';
import 'widgets/read_later/read_later_bubble.dart';
import 'navigation/nav_action_bus.dart';
import 'navigation/nav_entry.dart';
import 'navigation/nav_entry_registry.dart';
import 'providers/read_later_provider.dart';
import 'providers/shortcut_provider.dart';
import 'widgets/keyboard_shortcut_handler.dart';
import 'utils/platform_utils.dart';

Future<void> main() async {
  StartupPerfTracker.start();
  FluxSeekWidgetsBinding.ensureInitialized();
  // 动图首帧（挂载瞬态裸 RGBA 上传，不经 binding）复用全局解码闸门错峰；后续帧不过闸
  NativeAnimatedImageProvider.firstFrameGate = ImageDecodeGate.run;
  PaintingBinding.instance.imageCache
    ..maximumSizeBytes = 256 << 20 // 256 MiB
    ..maximumSize = 30000;
  DisplayModeService.scheduleHighRefreshRate();

  // Windows / Linux 使用 media_kit (libmpv) 作为 video_player 后端
  if (Platform.isWindows || Platform.isLinux) {
    VideoPlayerMediaKit.ensureInitialized(
      windows: Platform.isWindows,
      linux: Platform.isLinux,
    );
  }

  // 启用 Edge-to-Edge 模式（小白条沉浸式）
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);

  // 初始化本地通知服务（请求权限）
  LocalNotificationService().initialize(); // 不需要 await，后台初始化

  // 阶段 1：轻量级预启动初始化（先取得 SharedPreferences，再并行执行无阻塞初始化）
  final prefs = await SharedPreferences.getInstance();
  await Future.wait([
    AppConstants.initUserAgent(prefs: prefs),
    LogWriter.init(),
    if (Platform.isWindows || Platform.isLinux)
      WindowsWebViewEnvironmentService.instance.initialize(),
    CookieJarService().initialize(),
    CsrfTokenService().init(prefs: prefs),
    AuthIssueNoticeService.instance.initialize(prefs),
    // 桌面平台初始化 flutter_acrylic（window_manager 0.7+ 基于 nativeapi 无需初始化）
    if (Platform.isMacOS || Platform.isWindows || Platform.isLinux)
      acrylic.Window.initialize(),
  ]);

  // 桌面平台：恢复窗口状态后再显示，避免默认位置闪烁
  if (Platform.isMacOS || Platform.isWindows || Platform.isLinux) {
    await acrylic.Window.setEffect(
      effect: Platform.isMacOS
          ? acrylic.WindowEffect.sidebar
          : Platform.isWindows
          ? acrylic.WindowEffect.mica
          : acrylic.WindowEffect.disabled,
    );
    final window = WindowStateService.instance.currentWindow;
    final isVisible = window?.isVisible ?? false;
    // 立即开始监听窗口事件，确保在 OnboardingPage/PreheatGate 等
    // MainPage 尚未挂载的阶段也能正常响应窗口关闭
    WindowStateService.instance.startListening();
    if (isVisible) {
      await WindowStateService.instance.attach(prefs);
      if (Platform.isLinux) {
        window?.focus();
      }
    } else {
      await WindowStateService.instance.restore(prefs);
      if (Platform.isLinux) {
        window?.focus();
      }
    }
  }

  // 数据迁移：在所有依赖 prefs 的网络相关服务启动之前执行
  await MigrationService.runAll(prefs);

  // 阶段 2：将全部依赖 prefs 的轻量配置/语言初始化合并为单批并行，压平启动瀑布
  final crashlyticsEnabled = prefs.getBool('pref_crashlytics') ?? true;
  final savedLocale = prefs.getString('pref_locale');
  Future<void> initLocale() {
    if (savedLocale != null && savedLocale != 'system') {
      final parts = savedLocale.split('_');
      AiL10n.configureLocale(
        Locale(parts[0], parts.length > 1 ? parts[1] : null),
      );
      return LocaleSettings.setLocaleRaw(savedLocale);
    }
    return LocaleSettings.useDeviceLocale();
  }

  await Future.wait<void>([
    CfChallengeLogger.setEnabled(prefs.getBool('developer_mode') ?? false),
    CronetFallbackService.instance.initialize(prefs),
    ProxySettingsService.instance.initialize(prefs),
    if (Platform.isAndroid) AndroidCdpFeature.initialize(prefs),
    WebViewAdapterSettingsService.instance.initialize(prefs),
    NetworkSettingsService.instance.initialize(prefs),
    CfChallengeService().ensurePrefsLoaded(),
    FontDownloadService.instance.init(prefs: prefs),
    initLocale(),
  ]);
  CfClearanceRefreshService().initialize(prefs);

  // 冷启动自动清除图片缓存（如果用户开启了该选项）
  if (prefs.getBool('pref_clear_cache_on_exit') == true) {
    AppCacheManager.emptyAllCaches()
        .then((_) => CacheSizeService.deleteImageCacheDirs())
        .ignore();
  }

  // 应用竖屏锁定设置（仅移动端）
  if (Platform.isIOS || Platform.isAndroid) {
    final portraitLock = prefs.getBool('pref_portrait_lock') ?? false;
    if (portraitLock) {
      PreferencesNotifier.isPortraitLocked = true;
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
      ]);
    }
  }

  // 首页首屏由本地 SWR 缓存即时渲染，网络刷新优先走共享 Cronet HTTP/3 并按需降级 WebView。

  // 记录应用启动日志
  LogWriter.instance.write({
    'timestamp': DateTime.now().toIso8601String(),
    'level': 'info',
    'type': 'lifecycle',
    'event': 'app_start',
    'message': '应用启动',
  });

  // 注入 AI 模型管理包的消息提示实现
  AiToastDelegate.configure((message, {type = AiToastType.info}) {
    switch (type) {
      case AiToastType.success:
        ToastService.showSuccess(message);
      case AiToastType.error:
        ToastService.showError(message);
      case AiToastType.info:
        ToastService.showInfo(message);
    }
  });

  // 注入自定义加载指示器
  AiToastDelegate.configureLoading(({color, size = 48}) {
    return LoadingSpinner(color: color, size: size);
  });

  StartupPerfTracker.mark('run_app');

  // 过滤 Flutter 框架已知 bug（https://github.com/flutter/flutter/issues/115787）
  // SelectionArea + CustomScrollView 拖选时触发的断言错误，仅 debug 模式出现
  bool filterKnownFrameworkBugs(Report report) {
    final error = report.error;
    if (error is AssertionError &&
        error.message?.toString().contains(
              'Drag target size is larger than scrollable size',
            ) ==
            true) {
      return false;
    }
    return true;
  }

  // 配置 Catcher2 全局异常捕获
  final debugConfig = Catcher2Options(
    SilentReportMode(),
    [ConsoleHandler(), JsonFileHandler()],
    handlerTimeout: 10000,
    filterFunction: filterKnownFrameworkBugs,
  );
  final releaseConfig = Catcher2Options(
    SilentReportMode(),
    [JsonFileHandler()],
    handlerTimeout: 10000,
    filterFunction: filterKnownFrameworkBugs,
  );

  Catcher2(
    navigatorKey: navigatorKey,
    rootWidget: ProviderScope(
      // 禁用 Riverpod 3 默认的自动重试机制
      // 默认会对所有失败的异步 provider 指数退避重试 10 次，
      // 在网络不通时会造成大量无意义的重复请求
      retry: (_, _) => null,
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        aiSharedPreferencesProvider.overrideWithValue(prefs),
        aiDioAdapterFactoryProvider.overrideWithValue(
          createExternalHttpAdapter,
        ),
        // 内置 PromptPreset 列表：在 override 函数内 watch localeProvider，
        // locale 切换时整个 builtInPresetsProvider 重建 → 下游
        // promptPresetListProvider 的 StateNotifier 重新构造 → preset i18n
        // 文本随之刷新。
        builtInPresetsProvider.overrideWith((ref) {
          ref.watch(localeProvider);
          return BuiltInPresetsFactory.create();
        }),
      ],
      child: const MainApp(),
    ),
    debugConfig: debugConfig,
    releaseConfig: releaseConfig,
    profileConfig: releaseConfig,
    enableLogger: kDebugMode,
  );

  // 首帧渲染后再执行非关键/高开销后台初始化，避免与冷启动首屏争抢 CPU 与主线程
  WidgetsBinding.instance.addPostFrameCallback((_) {
    StartupPerfTracker.mark('first_frame');
    DownloadService().initialize();
    unawaited(
      WebViewHttpAdapter().runStartupSessionCookieSelfCheckOnce().catchError((
        Object e,
        StackTrace _,
      ) {
        debugPrint('[Main] WebView session cookie 自检失败: $e');
      }),
    );
    unawaited(HighlighterService.instance.initialize());
    unawaited(AppConstants.refreshUserAgentInBackground(prefs: prefs));
    unawaited(FontDownloadService.instance.loadActiveFonts());
    if (Platform.isAndroid) {
      unawaited(
        const MethodChannel('com.akuma.fluxseek/crashlytics')
            .invokeMethod('setCrashlyticsEnabled', {
              'enabled': crashlyticsEnabled,
            })
            .catchError((Object e) {
              debugPrint('[Main] Crashlytics 开关配置失败: $e');
            }),
      );
    }
    unawaited(
      Future<void>.delayed(
        const Duration(seconds: 5),
        () => LoggerUtils.cleanExpiredLogs(prefs: prefs),
      ),
    );
  });
}

/// 页面背景构建器需保持同一实例：[PageBackgroundScope] 按引用比较，
/// 换实例会通知所有路由重建背景（顶层函数的引用恒定）。
Widget _paperBackgroundBuilder(BuildContext context) => PaperBackground(
  color: Theme.of(context).colorScheme.surface.withValues(alpha: 1),
);

(AppBackground, WidgetBuilder)? _userBackground;

WidgetBuilder _userBackgroundBuilder(AppBackground background) {
  final cached = _userBackground;
  if (cached != null && identical(cached.$1, background)) return cached.$2;
  Widget builder(BuildContext _) => AppBackgroundLayer(background: background);
  _userBackground = (background, builder);
  return builder;
}

class MainApp extends ConsumerStatefulWidget {
  const MainApp({super.key});

  @override
  ConsumerState<MainApp> createState() => _MainAppState();
}

class _MainAppState extends ConsumerState<MainApp> {
  final _keyboardFocusGuard = KeyboardFocusGuard();
  final _escFallbackObserver = EscFallbackObserver(
    enableGlobalKeyHandler: true,
  );
  Brightness? _lastAcrylicBrightness;
  bool? _lastAcrylicPageBackground;

  @override
  void dispose() {
    _escFallbackObserver.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final themeVisual = ref.watch(
      themeProvider.select((s) => s.themeVisualKey),
    );
    final (fullscreenSwipeBack, pageTransitionStyle, predictiveBackMode) = ref
        .watch(
          preferencesProvider.select(
            (p) => (
              p.fullscreenSwipeBack,
              p.pageTransitionStyle,
              p.predictiveBackMode,
            ),
          ),
        );
    ref.listen<Locale?>(localeProvider, (_, next) {
      unawaited(_syncSlangLocale(next));
    });

    return DynamicColorBuilder(
      builder: (lightDynamic, darkDynamic) {
        // 把系统动态色原始 primary 存到 ThemeState 中
        final rawDynamicPrimary = lightDynamic?.primary;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          ref.read(themeProvider.notifier).setDynamicPrimary(rawDynamicPrimary);
        });

        // 仅注入 fontFamilyFallback，不调用 chinese_font_library 的
        // ThemeData.useSystemChineseFont（其基于 flutter/material 且会
        // 覆盖 Android OEM 字体并导致视觉偏粗）。
        final background = ref.watch(appBackgroundProvider);
        final isTransparentActive = background.hasImage;
        final isPaperTextureActive =
            !isTransparentActive &&
            themeVisual.activeSpec.style.texture == TextureStyle.paper;
        final hasPageBackground = isTransparentActive || isPaperTextureActive;
        final chineseFallback = SystemChineseFont.fontFamilyFallback;
        final themes = themeVisual.buildThemes(
          fontFamilyFallback: chineseFallback,
          fullscreenSwipeBack: fullscreenSwipeBack,
          pageBackground: hasPageBackground,
          pageTransitionStyle: pageTransitionStyle,
          predictiveBackMode: predictiveBackMode,
        );

        return TranslationProvider(
          child: Builder(
            builder: (context) => MaterialApp(
              navigatorKey: navigatorKey,
              scrollBehavior: const DesktopScrollInteractionBehavior(),
              navigatorObservers: [
                appRouteObserver,
                _keyboardFocusGuard,
                _escFallbackObserver,
              ],
              title: AppConstants.appName,
              locale: TranslationProvider.of(context).flutterLocale,
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              supportedLocales: AppLocaleUtils.supportedLocales,
              themeMode: themeVisual.mode,
              theme: themes.light,
              darkTheme: themes.dark,
              builder: (context, child) {
                final brightness = Theme.of(context).brightness;
                // 页面背景：用户背景图优先，其次是主题声明的纸张纹理（与 FluxDO 1:1 一致）
                final WidgetBuilder? pageBackground = isTransparentActive
                    ? _userBackgroundBuilder(background)
                    : isPaperTextureActive
                    ? _paperBackgroundBuilder
                    : null;
                final iconBrightness = brightness == Brightness.light
                    ? Brightness.dark
                    : Brightness.light;
                // 桌面平台：仅在明暗或页面背景状态变化时切换窗口效果，避免重复原生调用
                if ((Platform.isMacOS ||
                        Platform.isWindows ||
                        Platform.isLinux) &&
                    (_lastAcrylicBrightness != brightness ||
                        _lastAcrylicPageBackground != hasPageBackground)) {
                  _lastAcrylicBrightness = brightness;
                  _lastAcrylicPageBackground = hasPageBackground;
                  final isDark = brightness == Brightness.dark;
                  final effect = hasPageBackground
                      // 有页面背景（自定义背景、主题纹理）时禁用系统窗口
                      // 效果，避免桌面壁纸与页面背景叠在一起
                      ? acrylic.WindowEffect.disabled
                      : Platform.isMacOS
                      ? acrylic.WindowEffect.sidebar
                      : Platform.isWindows
                      ? acrylic.WindowEffect.mica
                      : acrylic.WindowEffect.disabled;
                  acrylic.Window.setEffect(effect: effect, dark: isDark);
                  if (Platform.isMacOS) {
                    acrylic.Window.overrideMacOSBrightness(dark: isDark);
                  }
                }
                Widget result = AnnotatedRegion<SystemUiOverlayStyle>(
                  value: SystemUiOverlayStyle(
                    statusBarColor: Colors.transparent,
                    statusBarIconBrightness: iconBrightness,
                    systemNavigationBarIconBrightness: iconBrightness,
                    systemNavigationBarColor: Colors.transparent,
                    // Android 28 上 dividerColor 不能完全透明，用 withAlpha(1) 兼容
                    systemNavigationBarDividerColor: Colors.transparent
                        .withAlpha(1),
                    // 关闭系统自动 scrim，实现完全沉浸
                    systemNavigationBarContrastEnforced: false,
                  ),
                  child: BrowserDockHost(
                    controller: BrowserTabsController.instance,
                    child: Stack(
                      fit: StackFit.passthrough,
                      children: [
                        // 根背景只兜底路由间隙；各普通页面独立铺壁纸，隔离前后页。
                        if (pageBackground != null)
                          Positioned.fill(child: pageBackground(context)),
                        PageBackgroundScope(
                          backgroundBuilder: pageBackground,
                          child: child!,
                        ),
                        const ReadLaterBubble(),
                      ],
                    ),
                  ),
                );

                // 桌面端：全局鼠标返回键 + 键盘快捷键（HardwareKeyboard）
                if (PlatformUtils.isDesktop) {
                  result = Listener(
                    onPointerDown: (event) {
                      // 鼠标侧键返回（第 4 按钮，bit flag 0x08）
                      if (event.buttons & 0x08 != 0) {
                        navigatorKey.currentState?.maybePop();
                      }
                    },
                    child: KeyboardShortcutHandler(
                      navigatorKey: navigatorKey,
                      child: result,
                    ),
                  );
                }

                result = ScrollBusySignal.wrap(child: result);

                // 须在 HyperOS 钳位之内，使 ImmersiveInsetsHold.begin / Scope 读到的是钳过的值
                result = ImmersiveInsetsHoldScope(child: result);
                if (Platform.isAndroid) {
                  result = AndroidHyperOsInsetsClamp(child: result);
                }

                // 恢复 Material Symbols Rounded 默认图标主题 + 柔光玻璃策略与帧截取宿主
                return AppThemeBridge(
                  child: AppGlassSettings(
                    child: Builder(
                      builder: (context) => GlassCaptureHost(
                        enabled: GlassSettingsScope.of(context).allowsBlur(
                          highContrast: MediaQuery.highContrastOf(context),
                        ),
                        child: result,
                      ),
                    ),
                  ),
                );
              },
              home: const OnboardingGate(child: PreheatGate(child: MainPage())),
            ),
          ),
        );
      },
    );
  }
}

Future<void> _syncSlangLocale(Locale? locale) async {
  if (locale == null) {
    await LocaleSettings.useDeviceLocale();
    return;
  }

  final rawLocale = locale.countryCode?.isNotEmpty == true
      ? '${locale.languageCode}_${locale.countryCode}'
      : locale.languageCode;
  await LocaleSettings.setLocaleRaw(rawLocale);
}

class MainPage extends ConsumerStatefulWidget {
  const MainPage({super.key});

  @override
  ConsumerState<MainPage> createState() => _MainPageState();
}

enum _AuthErrorDialogAction { confirm, clearData }

class _MainPageState extends ConsumerState<MainPage>
    with WidgetsBindingObserver {
  int _currentIndex = 0;
  final Set<String> _mountedPageIds = {};
  ProviderSubscription<AsyncValue<String>>? _authErrorSub;
  ProviderSubscription<AsyncValue<void>>? _authStateSub;
  ProviderSubscription<AsyncValue<bool>>? _connectivitySub;
  int? _lastTappedIndex;
  DateTime? _lastTapTime;
  Timer? _pendingSingleTap;
  List<NavEntry> _lastResolvedEntries = const [];
  Timer? _resumeDebounceTimer;
  final _backExitGuard = BackExitGuard();

  // 不能是 const，需要传入 isActive

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (Platform.isMacOS || Platform.isWindows || Platform.isLinux) {
      WindowStateService.instance.startListening();
    }

    // 设置导航 context（用于 CF 验证弹窗）
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // 标记应用已就绪（MainPage 在 PreheatGate 之后才挂载）
      ref.read(appReadyProvider.notifier).state = true;
      NodeSeekClient().setNavigatorContext(context);
      PreloadedDataService().setNavigatorContext(context);

      // 初始化 Deep Link 服务
      DeepLinkService.instance.initialize(context);

      // 自动检查更新
      _autoCheckUpdate();

      // 一次性数据收集告知（仅 Android）
      if (Platform.isAndroid) {
        _showCrashlyticsNotice();
      }

      // 首屏稳定后趁空闲预热光学玻璃 shader 与媒体几何持久备忘
      if (mounted) {
        _precacheShaders();
      }
    });
    // 监听登录失效事件
    _authErrorSub = ref.listenManual<AsyncValue<String>>(authErrorProvider, (
      _,
      next,
    ) {
      next.whenData((message) => _handleAuthError(message));
    });

    // 初始化连通性检测服务
    ConnectivityService().init();

    // 全局监听连接状态变化，弹 Toast 通知用户
    _connectivitySub = ref.listenManual<AsyncValue<bool>>(isConnectedProvider, (
      prev,
      next,
    ) {
      final wasConnected = prev?.value ?? true;
      final isNow = next.value;
      if (isNow == false && wasConnected) {
        ToastService.showError(S.current.toast_networkDisconnected);
      } else if (isNow == true && prev?.value == false) {
        ToastService.showSuccess(S.current.toast_networkRestored);
      }
    });

    _authStateSub = ref.listenManual<AsyncValue<void>>(authStateProvider, (
      _,
      next,
    ) {
      next.whenData((_) {
        if (mounted) {
          AppStateRefresher.refreshAll(ref);
        }
      });
    });
  }

  /// 首屏稳定后趁空闲提前加载光学玻璃 shader 与媒体几何持久备忘，
  /// 避免在冷启动首帧抢占 UI/光栅线程或卡住首个玻璃组件的入场动画。
  void _precacheShaders() {
    const patience = Duration(seconds: 10);
    final glass = GlassSettingsScope.of(context).allowsOptics(
      shaderSupported: GlassSurface.opticalEdgeAvailable,
      highContrast: MediaQuery.highContrastOf(context),
    );
    scheduleIdleTask(() {
      if (glass) GlassSurface.precacheProgram();
      scheduleIdleTask(
        () => unawaited(MediaGeometryMemo.ensureLoaded()),
        maxWait: patience,
      );
    }, maxWait: patience);
  }

  Future<void> _autoCheckUpdate() async {
    final prefs = ref.read(sharedPreferencesProvider);
    final updateService = UpdateService(prefs: prefs);
    await UpdateCheckerHelper.checkUpdateOnStartup(context, updateService);
  }

  Future<void> _showCrashlyticsNotice() async {
    final prefs = ref.read(sharedPreferencesProvider);
    if (prefs.getBool('crashlytics_notice_shown') ?? false) return;
    await prefs.setBool('crashlytics_notice_shown', true);
    if (!mounted) return;
    await showAppDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: Text(S.current.preferences_enableCrashlyticsTitle),
        content: Text(S.current.preferences_enableCrashlyticsContent),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: Text(S.current.common_confirm),
          ),
        ],
      ),
    );
  }

  void _onDestinationSelected(int index) {
    if (index < 0 || index >= _lastResolvedEntries.length) return;
    final entry = _lastResolvedEntries[index];

    // 非 page kind：直接触发对应回调，不改 _currentIndex
    if (entry.kind == NavEntryKind.panel) {
      _cancelPendingSingleTap();
      entry.onPanelTap?.call(context, ref);
      return;
    }
    if (entry.kind == NavEntryKind.action) {
      _cancelPendingSingleTap();
      entry.onAction?.call(context, ref);
      return;
    }

    // page kind
    final newPageIndex = _pageIndexOfBottom(index);
    if (newPageIndex < 0) return;

    final now = DateTime.now();

    // 切换 tab：只记录时间戳，不走手势分流
    if (newPageIndex != _currentIndex) {
      _cancelPendingSingleTap();
      _lastTappedIndex = index;
      _lastTapTime = now;
      ref.read(barVisibilityProvider.notifier).state = 1.0;
      setState(() => _currentIndex = newPageIndex);
      return;
    }

    // 点击已选中 tab（主要走侧栏路径；底栏在 AdaptiveBottomNavigation 内已自行分流）
    final prefs = ref.read(preferencesProvider);
    final single = prefs.bottomSingleTapAction;
    final doubleAction = prefs.bottomDoubleTapAction;

    final hasSingle = single != NavTapAction.none;
    final hasDouble = doubleAction != NavTapAction.none;
    if (!hasSingle && !hasDouble) return;

    final id = entry.id;

    final isDoubleTap =
        hasDouble &&
        _lastTappedIndex == index &&
        _lastTapTime != null &&
        now.difference(_lastTapTime!).inMilliseconds < 300;

    if (isDoubleTap) {
      _cancelPendingSingleTap();
      final navAction = doubleAction.toNavAction();
      if (navAction != null) {
        ref.dispatchNavAction(id, navAction);
      }
      _lastTappedIndex = null;
      _lastTapTime = null;
      return;
    }

    _lastTappedIndex = index;
    _lastTapTime = now;

    if (!hasSingle) return;
    final navAction = single.toNavAction();
    if (navAction == null) return;

    if (hasDouble) {
      _cancelPendingSingleTap();
      _pendingSingleTap = Timer(const Duration(milliseconds: 300), () {
        _pendingSingleTap = null;
        if (!mounted) return;
        ref.dispatchNavAction(id, navAction);
        if (_lastTappedIndex == index) {
          _lastTappedIndex = null;
          _lastTapTime = null;
        }
      });
    } else {
      ref.dispatchNavAction(id, navAction);
    }
  }

  void _cancelPendingSingleTap() {
    _pendingSingleTap?.cancel();
    _pendingSingleTap = null;
  }

  /// 底栏 index 对应的 page 维度 index；不是 page kind 返回 -1
  int _pageIndexOfBottom(int bottomIndex) {
    int pageIdx = 0;
    for (int i = 0; i < _lastResolvedEntries.length; i++) {
      final e = _lastResolvedEntries[i];
      if (i == bottomIndex) {
        return e.kind == NavEntryKind.page ? pageIdx : -1;
      }
      if (e.kind == NavEntryKind.page) pageIdx++;
    }
    return -1;
  }

  @override
  void dispose() {
    if (Platform.isMacOS || Platform.isWindows || Platform.isLinux) {
      WindowStateService.instance.stopListening();
    }
    WidgetsBinding.instance.removeObserver(this);
    _resumeDebounceTimer?.cancel();
    _pendingSingleTap?.cancel();
    _authErrorSub?.close();
    _authStateSub?.close();
    _connectivitySub?.close();
    super.dispose();
  }

  @override
  void didHaveMemoryPressure() {
    super.didHaveMemoryPressure();
    SmartAvatar.clearSvgCache();
    ImagePrivacyMaskPage.clearSharedOcrCache();
    CfClearanceRefreshService().handleMemoryPressure();
    unawaited(AppCacheManager.flushAllMetadata());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);

    if (state == AppLifecycleState.hidden) {
      // hidden 比 paused 更早触发，在系统挂起 Dart isolate 之前启动前台服务
      // 取消待执行的 resume 操作（防止配置变更等假 resume）
      _resumeDebounceTimer?.cancel();
      _resumeDebounceTimer = null;
      _enterBackground();
      CfClearanceRefreshService().pause();
    } else if (state == AppLifecycleState.detached) {
      ScrollBusySignal.reset();
      unawaited(LogWriter.instance.flush(syncToDisk: true));
      final prefs = ref.read(sharedPreferencesProvider);
      if (prefs.getBool('pref_clear_cache_on_exit') == true) {
        unawaited(
          AppCacheManager.emptyAllCaches().then(
            (_) => CacheSizeService.deleteImageCacheDirs(),
          ),
        );
      } else {
        unawaited(AppCacheManager.flushAllMetadata());
      }
    } else if (state == AppLifecycleState.resumed) {
      _backExitGuard.reset();
      // 延迟执行，避免系统配置变更（主题切换等）触发的假 resume
      _resumeDebounceTimer?.cancel();
      _resumeDebounceTimer = Timer(const Duration(milliseconds: 500), () {
        if (!mounted) return;
        _resumeDebounceTimer = null;
        // App 回到前台 — 刷新通知列表与未读计数
        ref.invalidate(notificationListProvider);
        ref.invalidate(notificationCountStateProvider);
        // 检查 DOH 代理是否在后台期间失效，若失效则自动重启
        NetworkSettingsService.instance.ensureProxyAlive();
        // 回到前台时主动检查连通性（等同浏览器 visibilitychange）
        ConnectivityService().check();
        // 恢复 cf_clearance 自动续期监控
        CfClearanceRefreshService().resume();
        // 检测剪贴板中的话题链接（FNV-1a 去重避免重复弹窗）
        if (ref.read(preferencesProvider).clipboardTopicLinkDetection) {
          final navContext = navigatorKey.currentContext;
          if (navContext != null) {
            unawaited(ClipboardTopicLinkService.checkAndPrompt(navContext));
          }
        }
      });
    }
  }

  /// App 进入后台：释放内存缓存并刷盘日志与元数据
  Future<void> _enterBackground() async {
    // 清除 Flutter 图片内存缓存，降低后台内存占用
    PaintingBinding.instance.imageCache.clear();
    ScrollBusySignal.reset();
    unawaited(AppCacheManager.flushAllMetadata());
    unawaited(LogWriter.instance.flush(syncToDisk: true));
  }

  Future<void> _handleAuthError(String message) async {
    if (!mounted) return;

    final advice = AuthIssueNoticeService.instance
        .consumeLatestPassiveLogoutAdvice();
    final content = _buildAuthErrorDialogMessage(message, advice);

    final action = await showAppDialog<_AuthErrorDialogAction>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: Text(S.current.auth_loginExpiredTitle),
        content: Text(content),
        actions: [
          if (advice.suggestClearData)
            TextButton(
              onPressed: () =>
                  Navigator.pop(context, _AuthErrorDialogAction.clearData),
              child: Text(S.current.auth_clearDataAction),
            ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(context, _AuthErrorDialogAction.confirm),
            child: Text(S.current.common_confirm),
          ),
        ],
      ),
    );

    if (mounted) {
      await AppStateRefresher.resetForLogout(ref);
    }
    if (mounted) {
      setState(() => _currentIndex = 0);
      Navigator.of(context).popUntil((route) => route.isFirst);
      navigatorKey.currentState?.popUntil((route) => route.isFirst);
    }
    if (mounted && action == _AuthErrorDialogAction.clearData) {
      await Navigator.of(
        context,
      ).push(InteractionPageRoute(builder: (_) => const DataManagementPage()));
    }
  }

  String _buildAuthErrorDialogMessage(
    String message,
    PassiveLogoutAdvice advice,
  ) {
    final buffer = StringBuffer(message);

    if (advice.mentionCookieRepair) {
      buffer.write('\n\n${S.current.auth_cookieRepairLogoutHint}');
    }

    if (advice.suggestClearData) {
      buffer.write('\n\n${S.current.auth_frequentLogoutClearDataHint}');
    }

    return buffer.toString();
  }

  @override
  Widget build(BuildContext context) {
    // 监听当前用户状态
    final currentUserAsync = ref.watch(currentUserProvider);
    final user = currentUserAsync.value;
    final authResolved = currentUserAsync.hasValue;

    // 从偏好读取底栏布局，按注册表解析为 entry 列表（含所有 kind）
    final bottomNavIds = ref.watch(
      preferencesProvider.select((p) => p.bottomNavIds),
    );
    final entries = _resolveEntries(
      bottomNavIds,
      user,
      authResolved: authResolved,
    );
    _lastResolvedEntries = entries;

    // page kind 的子集用于 IndexedStack
    final pageEntries = entries
        .where((e) => e.kind == NavEntryKind.page)
        .toList();

    // _currentIndex 维度是 pageEntries；越界时 clamp
    final safePageIndex = pageEntries.isEmpty
        ? 0
        : _currentIndex.clamp(0, pageEntries.length - 1);

    if (pageEntries.isNotEmpty) {
      _mountedPageIds.add(pageEntries[safePageIndex].id);
    }

    // 底栏 selectedIndex 是当前激活 page 在 entries（含 panel/action）中的位置
    final selectedBottomIndex = pageEntries.isEmpty
        ? 0
        : entries.indexOf(pageEntries[safePageIndex]);

    // 监听外部 tab 切换信号（快捷键触发），index 维度是 pageEntries
    ref.listen(switchTabProvider, (_, index) {
      if (index >= 0 && index < pageEntries.length && index != _currentIndex) {
        ref.read(barVisibilityProvider.notifier).state = 1.0;
        setState(() => _currentIndex = index);
      }
    });

    final destinations = [
      for (final e in entries)
        AdaptiveDestination(
          id: e.id,
          icon: e.customIconBuilder != null
              ? e.customIconBuilder!(context, ref)
              : Icon(e.iconData),
          selectedIcon: e.customSelectedIconBuilder != null
              ? e.customSelectedIconBuilder!(context, ref)
              : Icon(e.selectedIconData),
          label: e.label(context),
        ),
    ];

    // 首页的 FAB 由 TopicsScreen 内部处理，避免切换时闪烁
    Widget page = PopScope(
      canPop: false,
      onPopInvokedWithResult: (bool didPop, dynamic result) {
        if (didPop) return;
        if (CategoryDrawerHost.isOpen) {
          CategoryDrawerHost.close();
          return;
        }
        if (NotificationQuickPanel.isVisible) {
          NotificationQuickPanel.dismiss();
          return;
        }
        if (ref.read(preferencesProvider).exitOnSingleBack ||
            _backExitGuard.shouldExit()) {
          SystemNavigator.pop();
        } else {
          ToastService.showInfo(S.current.toast_pressAgainToExit);
        }
      },
      child: AdaptiveScaffold(
        selectedIndex: selectedBottomIndex,
        onDestinationSelected: _onDestinationSelected,
        destinations: destinations,
        railBottomLeading: user != null ? const NotificationIconButton() : null,
        body: IndexedStack(
          index: safePageIndex,
          children: [
            for (int i = 0; i < pageEntries.length; i++)
              KeyedSubtree(
                key: ValueKey('nav-entry-${pageEntries[i].id}'),
                child: _mountedPageIds.contains(pageEntries[i].id)
                    ? pageEntries[i].pageBuilder!(context, safePageIndex == i)
                    : const SizedBox.shrink(),
              ),
          ],
        ),
      ),
    );

    // 桌面端需要 Focus 以接收全局快捷键
    if (PlatformUtils.isDesktop) {
      page = Focus(autofocus: true, child: page);
    }

    return page;
  }

  /// 按偏好的顺序解析 entry 列表（含所有 kind）
  ///
  /// - 移除注册表里不存在的 id
  /// - 已确认未登录时过滤掉 requiresLogin 的 entry
  /// - 去重
  /// - 补齐 locked entry（防御；正常情况编辑器已保证包含）
  List<NavEntry> _resolveEntries(
    List<String> ids,
    User? user, {
    required bool authResolved,
  }) {
    final all = NavEntryRegistry.buildAll();
    final byId = {for (final e in all) e.id: e};
    final resolved = <NavEntry>[];
    final seen = <String>{};
    final allowLoginEntries = user != null || !authResolved;

    for (final id in ids) {
      final e = byId[id];
      if (e == null) continue;
      if (e.requiresLogin && !allowLoginEntries) continue;
      if (seen.contains(id)) continue;
      resolved.add(e);
      seen.add(id);
    }

    // 补 locked（防御偏好被外部写坏）
    for (final id in NavEntryRegistry.lockedIds()) {
      if (seen.contains(id)) continue;
      final e = byId[id];
      if (e == null) continue;
      if (e.requiresLogin && !allowLoginEntries) continue;
      resolved.add(e);
      seen.add(id);
    }

    return resolved;
  }
}
