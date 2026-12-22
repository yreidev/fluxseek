import 'dart:async';
import 'package:app_links/app_links.dart';
import 'package:common_ui/common_ui.dart' show InteractionPageRoute;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import '../constants.dart';
import '../models/category.dart';
import '../pages/category_topics_page.dart';
import '../pages/topic_detail_page/topic_detail_page.dart';
import '../pages/user_profile_page.dart';
import '../pages/webview_login_page.dart';
import '../pages/webview_page.dart';
import '../providers/category_provider.dart';
import '../utils/node_seek_url_parser.dart';
import 'nodeseek/node_seek_service.dart';

/// Deep Link 服务
/// 处理从外部链接打开应用的场景（纯 NodeSeek 路由：`/post-`、`/categories/`、`/space/`、`/signIn.html`）
class DeepLinkService {
  DeepLinkService._();
  static final DeepLinkService _instance = DeepLinkService._();
  static DeepLinkService get instance => _instance;

  static final RegExp _categoryPathRegex = RegExp(
    r'^/categories/([^/?#]+)',
    caseSensitive: false,
  );

  final AppLinks _appLinks = AppLinks();
  StreamSubscription<Uri>? _linkSubscription;
  BuildContext? _navigatorContext;
  bool _initialized = false;

  /// 防重复：记录最近处理的链接和时间
  Uri? _lastHandledUri;
  DateTime? _lastHandledTime;

  /// Deep Link 登录成功回调（用于 Onboarding 页面完成引导）
  VoidCallback? onEmailLoginSuccess;

  /// 初始化服务
  /// 在主页面初始化后调用
  void initialize(BuildContext context) {
    _navigatorContext = context;

    if (_initialized) return;
    _initialized = true;

    // 处理应用冷启动时的链接
    _handleInitialLink();

    // 监听后续链接
    _linkSubscription = _appLinks.uriLinkStream.listen(_handleLink);
  }

  /// 更新导航 context
  void updateContext(BuildContext context) {
    _navigatorContext = context;
  }

  /// 处理初始链接（冷启动）
  Future<void> _handleInitialLink() async {
    try {
      final uri = await _appLinks.getInitialLink();
      if (uri != null) {
        // 延迟处理，确保导航 context 已就绪
        await Future.delayed(const Duration(milliseconds: 500));
        _handleLink(uri);
      }
    } catch (e) {
      debugPrint('DeepLinkService: 获取初始链接失败: $e');
    }
  }

  /// 处理链接
  void _handleLink(Uri uri) {
    if (_navigatorContext == null) {
      debugPrint('DeepLinkService: 导航 context 未就绪');
      return;
    }

    // 防重复：1秒内相同链接不重复处理
    final now = DateTime.now();
    if (_lastHandledUri == uri &&
        _lastHandledTime != null &&
        now.difference(_lastHandledTime!).inSeconds < 1) {
      debugPrint('DeepLinkService: 忽略重复链接 $uri');
      return;
    }
    _lastHandledUri = uri;
    _lastHandledTime = now;

    final context = _navigatorContext!;
    final url = uri.toString();

    debugPrint('DeepLinkService: 收到链接 $url');

    // 自定义 scheme (fluxseek://... 或 nodeseek://...)
    if (uri.scheme == AppConstants.primaryScheme || uri.scheme == 'nodeseek') {
      _handleCustomScheme(context, uri);
      return;
    }

    final baseHost = Uri.parse(AppConstants.baseUrl).host.toLowerCase();
    final host = uri.host.toLowerCase();
    final isCurrentSiteHost =
        host == baseHost ||
        host == 'nodeseek.com' ||
        host.endsWith('.$baseHost');

    if (!isCurrentSiteHost) {
      debugPrint('DeepLinkService: 忽略非站点链接 $url');
      return;
    }

    // 1. NodeSeek 用户空间 /space/{uid}（兼容旧用户路径）
    final userInfo = NodeSeekUrlParser.parseUser(uri.path);
    if (userInfo != null) {
      Navigator.of(context).push(
        InteractionPageRoute(
          builder: (_) =>
              UserProfilePage(username: userInfo.username, uid: userInfo.uid),
        ),
      );
      return;
    }

    // 1.5 NodeSeek 按用户名查询页 /member?q={username}
    if (uri.path.toLowerCase() == '/member') {
      final queryUsername = uri.queryParameters['q']?.trim();
      if (queryUsername != null && queryUsername.isNotEmpty) {
        Navigator.of(context).push(
          InteractionPageRoute(
            builder: (_) => UserProfilePage(username: queryUsername),
          ),
        );
        return;
      }
    }

    // 2. NodeSeek 话题链接 /post-{id}-{page}
    final topicInfo = NodeSeekUrlParser.parseTopic(uri.path);
    if (topicInfo != null) {
      Navigator.of(context).push(
        InteractionPageRoute(
          builder: (_) => TopicDetailPage(
            topicId: topicInfo.topicId,
            scrollToPostNumber: topicInfo.postNumber,
          ),
        ),
      );
      return;
    }

    // 3. NodeSeek 分类版块链接 /categories/{slug}
    final categoryMatch = _categoryPathRegex.firstMatch(uri.path);
    if (categoryMatch != null) {
      final slug = categoryMatch.group(1)!.toLowerCase();
      if (_openCategoryBySlug(context, slug)) {
        return;
      }
    }

    // 4. NodeSeek 登录页 /signIn.html（及邮箱/短信登录页）
    final lowerPath = uri.path.toLowerCase();
    if (lowerPath == '/signin.html' ||
        lowerPath == '/emailsignin.html' ||
        lowerPath == '/smssignin.html') {
      _handleWebLogin(context, url);
      return;
    }

    // 5. 其他 NodeSeek 站内链接：使用内置浏览器
    WebViewPage.open(context, url);
  }

  bool _openCategoryBySlug(BuildContext context, String slug) {
    Category? matched;
    try {
      final categories = ProviderScope.containerOf(
        context,
        listen: false,
      ).read(categoriesProvider).value;
      if (categories != null) {
        for (final category in categories) {
          if (category.slug.toLowerCase() == slug) {
            matched = category;
            break;
          }
        }
      }
    } catch (_) {}

    if (matched == null) {
      for (final category in NodeSeekService.staticCategories()) {
        if (category.slug.toLowerCase() == slug) {
          matched = category;
          break;
        }
      }
    }

    if (matched == null) return false;
    final category = matched;
    Navigator.of(context).push(
      InteractionPageRoute(builder: (_) => CategoryTopicsPage(category: category)),
    );
    return true;
  }

  /// 处理自定义 scheme
  /// 支持格式：
  /// - fluxseek://topic/123
  /// - fluxseek://topic/123/5 (指定楼层)
  /// - fluxseek://categories/tech
  /// - fluxseek://space/123
  /// - fluxseek://user/username
  void _handleCustomScheme(BuildContext context, Uri uri) {
    final pathSegments = [
      if (uri.host.isNotEmpty) uri.host,
      ...uri.pathSegments,
    ];

    if (pathSegments.isEmpty) return;

    switch (pathSegments[0].toLowerCase()) {
      case 'topic':
      case 'post':
        if (pathSegments.length >= 2) {
          final topicId = int.tryParse(pathSegments[1]);
          final postNumber = pathSegments.length >= 3
              ? int.tryParse(pathSegments[2])
              : null;

          if (topicId != null) {
            Navigator.of(context).push(
              InteractionPageRoute(
                builder: (_) => TopicDetailPage(
                  topicId: topicId,
                  scrollToPostNumber: postNumber,
                ),
              ),
            );
          }
        }
        break;

      case 'category':
      case 'categories':
        if (pathSegments.length >= 2) {
          final slug = pathSegments[1].toLowerCase();
          if (!_openCategoryBySlug(context, slug)) {
            WebViewPage.open(context, '${AppConstants.baseUrl}/categories/$slug');
          }
        }
        break;

      case 'space':
      case 'user':
      case 'u':
        if (pathSegments.length >= 2) {
          final uid = int.tryParse(pathSegments[1]);
          final username = uid == null ? pathSegments[1] : 'user$uid';
          Navigator.of(context).push(
            InteractionPageRoute(
              builder: (_) => UserProfilePage(username: username, uid: uid),
            ),
          );
        }
        break;

      default:
        // 未知路径，打开网页版
        final webUrl = '${AppConstants.baseUrl}/${pathSegments.join('/')}';
        WebViewPage.open(context, webUrl);
    }
  }

  /// 处理 NodeSeek 登录链接
  Future<void> _handleWebLogin(BuildContext context, String url) async {
    debugPrint('DeepLinkService: 处理登录链接: $url');
    final result = await Navigator.of(context).push<bool>(
      InteractionPageRoute(builder: (_) => WebViewLoginPage(initialUrl: url)),
    );
    if (result == true) {
      onEmailLoginSuccess?.call();
    }
  }

  /// 释放资源
  void dispose() {
    _linkSubscription?.cancel();
    _linkSubscription = null;
    _navigatorContext = null;
    _initialized = false;
    _lastHandledUri = null;
    _lastHandledTime = null;
  }
}
