import 'package:dio/dio.dart';

import '../../../constants.dart';
import '../cookie/csrf_token_service.dart';
import '../dynamic_sign.dart';
import '../header_utils.dart';

/// NodeSeek 内容写接口路径（需要 `x-csrf-challenge: simple-token` + 随机 16 位 `csrf-token`）。
const Set<String> nodeSeekContentWritePaths = {
  '/api/content/new-discussion',
  '/api/content/new-comment',
  '/api/content/edit-discussion',
  '/api/content/edit-comment',
};

/// NodeSeek 版块列表接口路径（不携带 CSRF 头，不触发 token 刷新）。
const String nodeSeekListCategoriesPath = '/api/content/list-categories';

/// NodeSeek 购买邀请码接口路径（需要 `x-csrf-challenge: simple-token` + `x-csrf-token`）。
const String nodeSeekInviteBuyPath = '/api/invite/buyOne';

String _normalizePath(String path) {
  if (path.length > 1 && path.endsWith('/')) {
    return path.substring(0, path.length - 1);
  }
  return path;
}

bool isNodeSeekContentWriteRequest(String method, String path) {
  return method.toUpperCase() == 'POST' &&
      nodeSeekContentWritePaths.contains(_normalizePath(path));
}

bool isNodeSeekInviteBuyRequest(String method, String path) {
  return method.toUpperCase() == 'POST' &&
      _normalizePath(path) == nodeSeekInviteBuyPath;
}

bool isNodeSeekListCategoriesPath(String path) {
  return _normalizePath(path) == nodeSeekListCategoriesPath;
}

/// 请求头拦截器
/// 负责设置 User-Agent、Client Hints、CSRF 头和 `x-dynamic-sign` 签名。
///
/// NodeSeek CSRF 策略：
/// - `POST /api/content/list-categories`：不附加 CSRF 头，不刷新 token
/// - `POST /api/content/{new-discussion,new-comment,edit-discussion,edit-comment}`：
///   `x-csrf-challenge: simple-token` + 16 位随机 `csrf-token`（小写、无 `x-` 前缀）
/// - `POST /api/invite/buyOne`：`x-csrf-challenge: simple-token` + 持久化的 `x-csrf-token`
/// - 其他非 GET 请求：`x-csrf-challenge: simple-token`（非 NodeSeek host 才附带遗留 `X-CSRF-Token`）
class RequestHeaderInterceptor extends Interceptor {
  RequestHeaderInterceptor(
    CsrfTokenService csrfTokenService, {
    String? Function()? readCsrfToken,
    // 保留参数签名以兼容旧调用方/测试，NodeSeek 不再请求 /session/csrf
    Future<void> Function()? updateCsrfToken,
    String Function()? generateContentCsrfToken,
  }) : _readCsrfToken = readCsrfToken ?? (() => csrfTokenService.csrfToken),
       _generateContentCsrfToken =
           generateContentCsrfToken ??
           csrfTokenService.generateContentCsrfToken;

  final String? Function() _readCsrfToken;
  final String Function() _generateContentCsrfToken;

  @override
  Future<void> onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    // 1. 设置 User-Agent
    options.headers['User-Agent'] = await AppConstants.getUserAgent();

    // 2. 注入 Client Hints 请求头（Sec-CH-UA 系列，仅移动端可用）
    final hints = AppConstants.clientHints;
    if (hints != null) {
      options.headers.addAll(hints);
    }

    // 3. 设置 CSRF 请求头
    final skipCsrf = options.extra['skipCsrf'] == true;
    final method = options.method.toUpperCase();
    final path = options.uri.path;
    if (!skipCsrf && method != 'GET' && !isNodeSeekListCategoriesPath(path)) {
      options.headers['x-csrf-challenge'] = 'simple-token';

      if (isNodeSeekContentWriteRequest(method, path)) {
        removeHeaderCaseInsensitive(options.headers, 'x-csrf-token');
        final existing = _readHeaderCaseInsensitive(
          options.headers,
          'csrf-token',
        );
        removeHeaderCaseInsensitive(options.headers, 'csrf-token');
        final contentToken = (existing != null && existing.trim().isNotEmpty)
            ? existing.trim()
            : _generateContentCsrfToken();
        if (contentToken.isNotEmpty) {
          options.headers['csrf-token'] = contentToken;
        }
      } else if (isNodeSeekInviteBuyRequest(method, path)) {
        removeHeaderCaseInsensitive(options.headers, 'x-csrf-token');
        final csrfToken = _readCsrfToken();
        if (csrfToken != null && csrfToken.isNotEmpty) {
          options.headers['x-csrf-token'] = csrfToken;
        }
      } else if (!_isNodeSeekHost(options.uri)) {
        final csrfToken = _readCsrfToken();
        if (csrfToken != null && csrfToken.isNotEmpty) {
          options.headers['X-CSRF-Token'] = csrfToken;
        }
      }
    }

    // 4. API 请求（XHR）设置 Origin、Referer 和 Sec-Fetch-* 头
    if (options.headers['X-Requested-With'] == 'XMLHttpRequest') {
      options.headers['Origin'] = AppConstants.baseUrl;
      options.headers['Referer'] = '${AppConstants.baseUrl}/';
      // Sec-Fetch-* 系列头：Chrome 从 2019 年起每个请求都自动添加，
      // 缺失会被 Cloudflare Bot Management 识别为非浏览器客户端
      options.headers['Sec-Fetch-Dest'] = 'empty';
      options.headers['Sec-Fetch-Mode'] = 'cors';
      options.headers['Sec-Fetch-Site'] = 'same-origin';
    }

    // 5. 为需要动态签名的 NodeSeek API 注入 x-dynamic-sign
    final skipDynamicSign = options.extra['skipDynamicSign'] == true;
    if (!skipDynamicSign && requiresDynamicSign(options.uri)) {
      removeHeaderCaseInsensitive(options.headers, 'x-dynamic-sign');
      final userAgent = options.headers['User-Agent']?.toString() ?? '';
      final body = encodeRequestBodyForDynamicSign(options.data);
      options.headers['x-dynamic-sign'] = computeDynamicSign(
        method: options.method,
        url: options.uri.toString(),
        userAgent: userAgent,
        body: body,
      );
    }

    handler.next(options);
  }

  String? _readHeaderCaseInsensitive(
    Map<String, dynamic> headers,
    String name,
  ) {
    final normalized = name.toLowerCase();
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == normalized) {
        return entry.value?.toString();
      }
    }
    return null;
  }

  bool _isNodeSeekHost(Uri uri) {
    final host = uri.host.toLowerCase();
    if (host.isEmpty) return true;
    final baseHost = Uri.parse(AppConstants.baseUrl).host.toLowerCase();
    return host == baseHost ||
        host == 'nodeseek.com' ||
        host.endsWith('.nodeseek.com');
  }
}
