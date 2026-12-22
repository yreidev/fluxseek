import 'package:common_ui/common_ui.dart' show InteractionPageRoute;
import 'package:app_icons/app_icons.dart';
import 'dart:collection' show UnmodifiableListView;
import 'dart:convert';
import 'dart:io' as io;

import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/s.dart';
import '../providers/download_provider.dart';
import '../providers/web_bookmark_provider.dart';
import '../providers/web_history_provider.dart';
import '../services/app_link_service.dart';
import '../services/browser_desktop_links.dart';
import '../services/browser_tabs.dart';
import '../services/network/cookie/raw_set_cookie_queue.dart';
import '../services/toast_service.dart';
import '../services/webview_settings.dart';
import '../services/windows_webview_environment_service.dart';
import '../utils/link_launcher.dart';
import '../widgets/browser/browser_address_panel.dart';
import '../widgets/common/app_link_confirm_dialog.dart';
import '../widgets/common/dismissible_popup_menu.dart';

/// 通用内置浏览器页面：
/// - 顶栏下拉收起到底部 dock（28% 行程或 650 dp/s 阈值，跟手拖柄）
/// - 内嵌地址面板（本地收藏/历史建议 + 搜索引擎切换，自动全选）
/// - 桌面快捷键：`Ctrl/Cmd+L`、`Ctrl/Cmd+F`、`Esc`
/// - 桌面网页内 `Ctrl/Cmd+左键` 与中键新开标签
class WebViewPage extends ConsumerStatefulWidget {
  final String url;
  final String? title;
  final String? injectCss;
  final String? tabId;

  const WebViewPage({
    super.key,
    required this.url,
    this.title,
    this.injectCss,
    this.tabId,
  });

  /// 打开浏览器，url 为空字符串时显示空白页
  static Future<T?> open<T extends Object?>(
    BuildContext context,
    String url, {
    String? title,
    String? injectCss,
    String? tabId,
  }) {
    return Navigator.push<T>(
      context,
      InteractionPageRoute(
        builder: (_) => WebViewPage(
          url: url,
          title: title,
          injectCss: injectCss,
          tabId: tabId,
        ),
      ),
    );
  }

  @override
  ConsumerState<WebViewPage> createState() => _WebViewPageState();
}

class _WebViewPageState extends ConsumerState<WebViewPage> {
  static const double _minimizeTravelFraction = 0.28;
  static const double _minimizeVelocityThreshold = 650.0;

  final _tabsController = BrowserTabsController.instance;
  late final String _tabId;
  InAppWebViewController? _controller;
  FindInteractionController? _findController;
  final _findTextController = TextEditingController();
  final _findFocusNode = FocusNode();
  final _shortcutFocusNode = FocusNode();

  bool _isLoading = true;
  String _currentUrl = '';
  String _currentTitle = '';
  double _progress = 0;
  bool _canGoBack = false;
  bool _canGoForward = false;
  bool _showAddressPanel = false;
  bool _showFindBar = false;
  double _dragOffsetY = 0;

  /// 对话框或地址面板期间用静态截图盖住 WebView，避免 BackdropFilter 实时回读掉帧。
  Uint8List? _webViewSnapshot;

  @override
  void initState() {
    super.initState();
    _currentUrl = widget.url;
    _currentTitle = widget.title ?? '';

    if (widget.tabId != null) {
      _tabId = widget.tabId!;
      _tabsController.restore(tabId: _tabId);
    } else {
      final created = _tabsController.openTab(
        widget.url,
        title: _currentTitle,
        activate: true,
        minimize: false,
      );
      _tabId = created.id;
    }

    try {
      _findController = FindInteractionController();
    } catch (_) {
      _findController = null;
    }
  }

  @override
  void dispose() {
    _shortcutFocusNode.dispose();
    _findFocusNode.dispose();
    _findTextController.dispose();
    _findController?.dispose();
    _controller?.dispose();
    super.dispose();
  }

  void _syncTab({Uint8List? snapshot}) {
    _tabsController.updateTab(
      _tabId,
      url: _currentUrl,
      title: _currentTitle,
      progress: _progress,
      isLoading: _isLoading,
      canGoBack: _canGoBack,
      canGoForward: _canGoForward,
      snapshot: snapshot,
    );
  }

  Future<void> _minimizeToDock() async {
    Uint8List? snapshot;
    try {
      snapshot = await _controller?.takeScreenshot();
    } catch (_) {}
    _tabsController.minimize(tabId: _tabId, snapshot: snapshot);
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  void _closeAndPop() {
    _tabsController.closeTab(_tabId);
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _openAddressPanel() async {
    if (_showAddressPanel) return;
    Uint8List? snapshot;
    try {
      snapshot = await _controller?.takeScreenshot();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _webViewSnapshot = snapshot;
      _showAddressPanel = true;
    });
  }

  void _closeAddressPanel() {
    if (!_showAddressPanel) return;
    setState(() {
      _showAddressPanel = false;
      _webViewSnapshot = null;
    });
  }

  void _toggleFindBar() {
    setState(() {
      _showFindBar = !_showFindBar;
      if (!_showFindBar) {
        _clearFindMatches();
      } else {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _findFocusNode.requestFocus();
        });
      }
    });
  }

  Future<void> _runFind(String query, {bool forward = true}) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      await _clearFindMatches();
      return;
    }
    final finder = _findController;
    if (finder != null) {
      try {
        await finder.findAll(find: trimmed);
        await finder.findNext(forward: forward);
        return;
      } catch (_) {}
    }
    try {
      final escaped = jsonEncode(trimmed);
      await _controller?.evaluateJavascript(
        source: 'window.find && window.find($escaped, false, ${!forward}, true);',
      );
    } catch (_) {}
  }

  Future<void> _clearFindMatches() async {
    try {
      await _findController?.clearMatches();
    } catch (_) {}
  }

  void _handleEscape() {
    if (_showAddressPanel) {
      _closeAddressPanel();
    } else if (_showFindBar) {
      _toggleFindBar();
    } else {
      _minimizeToDock();
    }
  }

  @override
  Widget build(BuildContext context) {
    final windowsWebViewEnvironment =
        WindowsWebViewEnvironmentService.instance.environment;

    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final l10n = context.l10n;
    final viewportHeight = MediaQuery.sizeOf(context).height;
    final isBookmarked = ref.watch(
      webBookmarkProvider.select(
        (list) => list.any((e) => e.url == _currentUrl),
      ),
    );

    final scripts = UnmodifiableListView<UserScript>([
      ...WebViewSettings.ios15PolyfillScripts,
      BrowserDesktopLinks.userScript,
    ]);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        if (_showAddressPanel) {
          _closeAddressPanel();
          return;
        }
        if (_showFindBar) {
          _toggleFindBar();
          return;
        }
        await _handleBackNavigation();
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyL, control: true):
              _openAddressPanel,
          const SingleActivator(LogicalKeyboardKey.keyL, meta: true):
              _openAddressPanel,
          const SingleActivator(LogicalKeyboardKey.keyF, control: true):
              _toggleFindBar,
          const SingleActivator(LogicalKeyboardKey.keyF, meta: true):
              _toggleFindBar,
          const SingleActivator(LogicalKeyboardKey.escape): _handleEscape,
        },
        child: Focus(
          focusNode: _shortcutFocusNode,
          autofocus: true,
          child: Transform.translate(
            offset: Offset(0, _dragOffsetY),
            child: ClipRRect(
              borderRadius: BorderRadius.vertical(
                top: Radius.circular(_dragOffsetY > 0 ? 24 : 0),
              ),
              child: Scaffold(
                resizeToAvoidBottomInset: false,
                appBar: PreferredSize(
                  preferredSize: const Size.fromHeight(kToolbarHeight + 8),
                  child: GestureDetector(
                    onVerticalDragUpdate: (details) {
                      if (details.delta.dy > 0 || _dragOffsetY > 0) {
                        setState(() {
                          _dragOffsetY = (_dragOffsetY + details.delta.dy)
                              .clamp(0.0, viewportHeight * 0.6);
                        });
                      }
                    },
                    onVerticalDragEnd: (details) {
                      final travelRatio = _dragOffsetY / viewportHeight;
                      final velocity = details.primaryVelocity ?? 0;
                      final shouldMinimize =
                          travelRatio >= _minimizeTravelFraction ||
                          velocity >= _minimizeVelocityThreshold;
                      setState(() => _dragOffsetY = 0);
                      if (shouldMinimize) {
                        _minimizeToDock();
                      }
                    },
                    child: Material(
                      color: theme.appBarTheme.backgroundColor ?? cs.surface,
                      child: SafeArea(
                        bottom: false,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            // 下拉收起圆角托柄提示
                            Container(
                              margin: const EdgeInsets.only(top: 4),
                              width: 32,
                              height: 4,
                              decoration: BoxDecoration(
                                color: cs.onSurfaceVariant.withValues(
                                  alpha: 0.35,
                                ),
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                            SizedBox(
                              height: kToolbarHeight,
                              child: Row(
                                children: [
                                  const SizedBox(width: 8),
                                  GestureDetector(
                                    onTap: _closeAndPop,
                                    behavior: HitTestBehavior.opaque,
                                    child: Container(
                                      width: 32,
                                      height: 32,
                                      decoration: BoxDecoration(
                                        color: cs.surfaceContainerHighest,
                                        shape: BoxShape.circle,
                                      ),
                                      child: Icon(
                                        Symbols.close_rounded,
                                        size: 18,
                                        color: cs.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: GestureDetector(
                                      key: const ValueKey(
                                        'webview_address_bar',
                                      ),
                                      onTap: _openAddressPanel,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 6,
                                        ),
                                        decoration: BoxDecoration(
                                          color: cs.surfaceContainerHighest
                                              .withValues(alpha: 0.55),
                                          borderRadius: BorderRadius.circular(
                                            20,
                                          ),
                                        ),
                                        child: Row(
                                          children: [
                                            Icon(
                                              Symbols.lock_rounded,
                                              size: 14,
                                              color: cs.onSurfaceVariant,
                                            ),
                                            const SizedBox(width: 6),
                                            Expanded(
                                              child: Text(
                                                _currentTitle.isNotEmpty
                                                    ? _currentTitle
                                                    : (_currentUrl.isNotEmpty
                                                          ? _currentUrl
                                                          : l10n.webview_inputUrl),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: theme.textTheme.bodySmall
                                                    ?.copyWith(
                                                      color:
                                                          _currentTitle
                                                                  .isNotEmpty ||
                                                              _currentUrl
                                                                  .isNotEmpty
                                                          ? cs.onSurface
                                                          : cs.onSurfaceVariant,
                                                    ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                  IconButton(
                                    icon: const Icon(
                                      Symbols.keyboard_arrow_down_rounded,
                                    ),
                                    tooltip: l10n.settingsExportUx_minimize,
                                    onPressed: _minimizeToDock,
                                  ),
                                  IconButton(
                                    icon: Icon(
                                      Symbols.chevron_left_rounded,
                                      color: _canGoBack
                                          ? null
                                          : theme.disabledColor,
                                    ),
                                    onPressed: _canGoBack
                                        ? () => _controller?.goBack()
                                        : null,
                                    tooltip: l10n.webview_goBack,
                                  ),
                                  IconButton(
                                    icon: Icon(
                                      Symbols.chevron_right_rounded,
                                      color: _canGoForward
                                          ? null
                                          : theme.disabledColor,
                                    ),
                                    onPressed: _canGoForward
                                        ? () => _controller?.goForward()
                                        : null,
                                    tooltip: l10n.webview_goForward,
                                  ),
                                  SwipeDismissiblePopupMenuButton<String>(
                                    onSelected: _handleMenuAction,
                                    itemBuilder: (context) => [
                                      PopupMenuItem(
                                        value: 'refresh',
                                        child: Row(
                                          children: [
                                            const Icon(Symbols.refresh_rounded),
                                            const SizedBox(width: 8),
                                            Text(l10n.common_refresh),
                                          ],
                                        ),
                                      ),
                                      PopupMenuItem(
                                        value: 'find',
                                        child: Row(
                                          children: [
                                            const Icon(Symbols.find_in_page_rounded),
                                            const SizedBox(width: 8),
                                            Text(
                                              l10n.settingsExportUx_findInPage,
                                            ),
                                          ],
                                        ),
                                      ),
                                      PopupMenuItem(
                                        value: 'toggle_bookmark',
                                        child: Row(
                                          children: [
                                            Icon(
                                              Symbols.star_rounded,
                                              fill: isBookmarked ? 1 : 0,
                                            ),
                                            const SizedBox(width: 8),
                                            Text(
                                              isBookmarked
                                                  ? l10n.webview_removeBookmark
                                                  : l10n.webview_addBookmark,
                                            ),
                                          ],
                                        ),
                                      ),
                                      PopupMenuItem(
                                        value: 'copy_url',
                                        child: Row(
                                          children: [
                                            const Icon(Symbols.content_copy_rounded),
                                            const SizedBox(width: 8),
                                            Text(l10n.common_copyLink),
                                          ],
                                        ),
                                      ),
                                      PopupMenuItem(
                                        value: 'open_external',
                                        child: Row(
                                          children: [
                                            const Icon(Symbols.open_in_browser_rounded),
                                            const SizedBox(width: 8),
                                            Text(l10n.webview_openExternal),
                                          ],
                                        ),
                                      ),
                                      PopupMenuItem(
                                        value: 'minimize',
                                        child: Row(
                                          children: [
                                            const Icon(Symbols.picture_in_picture_alt_rounded),
                                            const SizedBox(width: 8),
                                            Text(l10n.settingsExportUx_minimize),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                body: Stack(
                  children: [
                    Column(
                      children: [
                        if (_isLoading)
                          LinearProgressIndicator(
                            value: _progress > 0 ? _progress : null,
                            backgroundColor: cs.surfaceContainerHighest,
                          ),
                        if (_showFindBar) _buildFindBar(theme, cs, l10n),
                        Expanded(
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              Offstage(
                                offstage: _webViewSnapshot != null,
                                child: WebViewSettings.wrapWithScrollFix(
                                  InAppWebView(
                                    webViewEnvironment:
                                        windowsWebViewEnvironment,
                                    findInteractionController: _findController,
                                    initialSettings: WebViewSettings.visible
                                      ..useShouldOverrideUrlLoading = true,
                                    initialUserScripts: scripts,
                                    shouldOverrideUrlLoading:
                                        _shouldOverrideUrlLoading,
                                    onReceivedServerTrustAuthRequest:
                                        (_, challenge) => WebViewSettings
                                            .handleServerTrustAuthRequest(
                                              challenge,
                                            ),
                                    onWebViewCreated: (controller) async {
                                      _controller = controller;
                                      controller.addJavaScriptHandler(
                                        handlerName:
                                            BrowserDesktopLinks.handlerName,
                                        callback: (args) {
                                          if (args.isEmpty) return;
                                          final first = args.first;
                                          final url = first is Map
                                              ? first['url']?.toString()
                                              : first?.toString();
                                          if (url == null || url.isEmpty) {
                                            return;
                                          }
                                          final tab = _tabsController.openTab(
                                            url,
                                            activate: false,
                                          );
                                          if (mounted) {
                                            ToastService.showInfo(
                                              '${l10n.settingsExportUx_newTab}: ${tab.host}',
                                            );
                                          }
                                        },
                                      );
                                      if (widget.url.isNotEmpty) {
                                        await RawSetCookieQueue.instance
                                            .flushToWebView();
                                        await controller.loadUrl(
                                          urlRequest: URLRequest(
                                            url: WebUri(widget.url),
                                          ),
                                        );
                                      }
                                      if (io.Platform.isAndroid) {
                                        WidgetsBinding.instance
                                            .addPostFrameCallback((_) {
                                              const MethodChannel(
                                                'com.akuma.fluxseek/webauthn',
                                              ).invokeMethod(
                                                'enableWebAuthentication',
                                              );
                                            });
                                      }
                                    },
                                    onLoadStart: (controller, url) {
                                      setState(() {
                                        _isLoading = true;
                                        _currentUrl = url?.toString() ?? '';
                                      });
                                      _syncTab();
                                    },
                                    onProgressChanged: (controller, progress) {
                                      setState(() => _progress = progress / 100);
                                      _syncTab();
                                    },
                                    onLoadStop: (controller, url) async {
                                      setState(() => _isLoading = false);
                                      await WebViewSettings.injectScrollFix(
                                        controller,
                                      );
                                      final title = await controller.getTitle();
                                      final canGoBack =
                                          await controller.canGoBack();
                                      final canGoForward =
                                          await controller.canGoForward();
                                      final urlString = url?.toString();
                                      setState(() {
                                        _currentUrl = urlString ?? '';
                                        _canGoBack = canGoBack;
                                        _canGoForward = canGoForward;
                                        if (title != null && title.isNotEmpty) {
                                          _currentTitle = title;
                                        }
                                      });
                                      _syncTab();
                                      if (widget.injectCss != null) {
                                        await controller.injectCSSCode(
                                          source: widget.injectCss!,
                                        );
                                      }
                                      if (urlString != null &&
                                          urlString.isNotEmpty) {
                                        ref
                                            .read(webHistoryProvider.notifier)
                                            .record(urlString, _currentTitle);
                                      }
                                    },
                                    onUpdateVisitedHistory:
                                        (controller, url, isReload) async {
                                          final canGoBack =
                                              await controller.canGoBack();
                                          final canGoForward =
                                              await controller.canGoForward();
                                          final urlString = url?.toString();
                                          setState(() {
                                            _currentUrl = urlString ?? '';
                                            _canGoBack = canGoBack;
                                            _canGoForward = canGoForward;
                                          });
                                          _syncTab();
                                        },
                                    onTitleChanged: (controller, title) {
                                      if (title != null && title.isNotEmpty) {
                                        setState(() => _currentTitle = title);
                                        _syncTab();
                                      }
                                    },
                                    onDownloadStarting: (controller, request) {
                                      final url = request.url.toString();
                                      ref
                                          .read(downloadProvider.notifier)
                                          .startDownload(
                                            url: url,
                                            suggestedFilename:
                                                request.suggestedFilename,
                                            mimeType: request.mimeType,
                                            contentLength:
                                                request.contentLength,
                                          );
                                      return DownloadStartResponse(
                                        handled: true,
                                        action:
                                            DownloadStartResponseAction.CANCEL,
                                      );
                                    },
                                  ),
                                  getController: () => _controller,
                                ),
                              ),
                              if (_webViewSnapshot != null)
                                Positioned.fill(
                                  child: RepaintBoundary(
                                    child: Image.memory(
                                      _webViewSnapshot!,
                                      fit: BoxFit.cover,
                                      gaplessPlayback: true,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    if (_showAddressPanel)
                      Positioned.fill(
                        child: ColoredBox(
                          color: cs.scrim.withValues(alpha: 0.35),
                          child: Column(
                            children: [
                              Flexible(
                                child: BrowserAddressPanel(
                                  currentUrl: _currentUrl,
                                  currentTitle: _currentTitle,
                                  onNavigate: (url) {
                                    _closeAddressPanel();
                                    _navigateToUrl(url);
                                  },
                                  onDismiss: _closeAddressPanel,
                                ),
                              ),
                              Expanded(
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: _closeAddressPanel,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFindBar(
    ThemeData theme,
    ColorScheme cs,
    AppLocalizations l10n,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      color: cs.surfaceContainerHigh,
      child: Row(
        children: [
          Expanded(
            child: TextField(
              key: const ValueKey('webview_find_input'),
              controller: _findTextController,
              focusNode: _findFocusNode,
              decoration: InputDecoration(
                hintText: l10n.settingsExportUx_findInPage,
                border: InputBorder.none,
                isDense: true,
              ),
              onChanged: (q) => _runFind(q),
              onSubmitted: (q) => _runFind(q),
            ),
          ),
          IconButton(
            icon: const Icon(Symbols.keyboard_arrow_up_rounded, size: 20),
            tooltip: l10n.settingsExportUx_findPrev,
            onPressed: () => _runFind(_findTextController.text, forward: false),
          ),
          IconButton(
            icon: const Icon(Symbols.keyboard_arrow_down_rounded, size: 20),
            tooltip: l10n.settingsExportUx_findNext,
            onPressed: () => _runFind(_findTextController.text, forward: true),
          ),
          IconButton(
            icon: const Icon(Symbols.close_rounded, size: 18),
            onPressed: _toggleFindBar,
          ),
        ],
      ),
    );
  }

  static const _allowedSchemes = {'http', 'https', 'about', 'data', 'blob'};

  Future<NavigationActionPolicy> _shouldOverrideUrlLoading(
    InAppWebViewController controller,
    NavigationAction navigationAction,
  ) async {
    final url = navigationAction.request.url;
    if (url == null) return NavigationActionPolicy.ALLOW;

    final scheme = url.scheme.toLowerCase();
    if (_allowedSchemes.contains(scheme)) {
      return NavigationActionPolicy.ALLOW;
    }
    if (scheme == 'javascript') {
      return NavigationActionPolicy.CANCEL;
    }

    final urlString = url.toString();
    if (!mounted) return NavigationActionPolicy.CANCEL;

    final appInfo = await AppLinkService.resolveAppLink(urlString);
    if (!mounted) return NavigationActionPolicy.CANCEL;

    final confirmed = await showAppLinkConfirmDialog(
      context,
      urlString,
      appName: appInfo.appName,
      appIcon: appInfo.appIcon,
    );

    if (confirmed == true) {
      final success = await AppLinkService.launchAppLink(urlString);
      if (!success && mounted) {
        ToastService.showError(S.current.webview_noAppForLink);
      }
    }

    return NavigationActionPolicy.CANCEL;
  }

  void _handleMenuAction(String action) {
    switch (action) {
      case 'refresh':
        _controller?.reload();
      case 'find':
        _toggleFindBar();
      case 'toggle_bookmark':
        _toggleBookmark();
      case 'copy_url':
        _copyUrl();
      case 'open_external':
        _openInExternalBrowser();
      case 'minimize':
        _minimizeToDock();
    }
  }

  void _navigateToUrl(String input) {
    final resolved = resolveBrowserInput(
      input,
      engine: _tabsController.searchEngine,
    );
    if (resolved.isEmpty) return;
    _controller?.loadUrl(urlRequest: URLRequest(url: WebUri(resolved)));
  }

  void _toggleBookmark() {
    if (_currentUrl.isEmpty) return;
    final added = ref
        .read(webBookmarkProvider.notifier)
        .toggle(_currentUrl, _currentTitle);
    ToastService.showSuccess(
      added
          ? S.current.webview_bookmarkAdded
          : S.current.webview_bookmarkRemoved,
    );
  }

  Future<void> _handleBackNavigation() async {
    final controller = _controller;
    if (controller == null) {
      _closeAndPop();
      return;
    }
    final canGoBack = await controller.canGoBack();
    if (canGoBack) {
      await controller.goBack();
      return;
    }
    _closeAndPop();
  }

  Future<void> _copyUrl() async {
    if (_currentUrl.isNotEmpty) {
      await Clipboard.setData(ClipboardData(text: _currentUrl));
      if (mounted) {
        ToastService.showSuccess(S.current.common_linkCopied);
      }
    }
  }

  Future<void> _openInExternalBrowser() async {
    if (_currentUrl.isEmpty) return;

    try {
      final success = await launchInExternalBrowser(_currentUrl);
      if (!success && mounted) {
        ToastService.showError(S.current.webview_cannotOpenBrowser);
      }
    } catch (e) {
      if (mounted) {
        ToastService.showError(S.current.webview_openFailed(e.toString()));
      }
    }
  }
}
