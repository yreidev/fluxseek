import 'dart:async';

import 'package:dio/dio.dart' as dio;
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../constants.dart';
import 'network/adapters/platform_adapter.dart';
import 'network/interceptors/cronet_fallback_interceptor.dart';
import 'network/node_seek_dio.dart';

/// 包装 Dio 的 `http.BaseClient` 实现（供 `flutter_cache_manager` 的 `HttpFileService` 使用）。
///
/// 按目标域名双路分流：
/// - **同源主站**（[AppConstants.baseUrl]）：走带认证与 CF/Cookie 能力的 [NodeSeekDio]；
/// - **外部图床 / CDN 域名**：走精简 CDN Dio 客户端，跳过 `AppCookieManager`（零 CookieJar 磁盘 IO）、
///   `CfChallengeInterceptor`、`RequestHeaderInterceptor`（零 CSRF/签名）与 `NetworkLogInterceptor`，
///   同时保留平台适配器（Cronet/Cupertino/DoH/代理）与自动重定向。
class DioHttpClient extends http.BaseClient {
  static DioHttpClient? _instance;

  final dio.Dio _authenticatedDio;
  final dio.Dio _cdnDio;
  final String? _originBaseUrl;

  factory DioHttpClient() {
    _instance ??= DioHttpClient._internal();
    return _instance!;
  }

  DioHttpClient._internal()
    : _authenticatedDio = _createAuthenticatedDio(),
      _cdnDio = createCdnDio(),
      _originBaseUrl = null;

  /// 仅用于测试：注入自定义的主站 Dio 与 CDN Dio 客户端。
  @visibleForTesting
  factory DioHttpClient.forTesting({
    required dio.Dio authenticatedDio,
    required dio.Dio cdnDio,
    String? originBaseUrl,
  }) => DioHttpClient._(authenticatedDio, cdnDio, originBaseUrl);

  DioHttpClient._(
    this._authenticatedDio,
    this._cdnDio,
    this._originBaseUrl,
  );

  static dio.Dio _createAuthenticatedDio() {
    return NodeSeekDio.create(
      defaultHeaders: {
        'Accept': '*/*',
        'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.8',
      },
      // 图片/文件下载不走 API 速率限制
      maxConcurrent: null,
    );
  }

  /// 创建外部/CDN 图片专用的精简 Dio 客户端。
  ///
  /// 跳过 CookieJar、CF 挑战、CSRF/签名与网络日志拦截器，
  /// 避免同屏数十张第三方图片触发大量磁盘读写与拦截器开销。
  static dio.Dio createCdnDio() {
    final client = dio.Dio(
      dio.BaseOptions(
        connectTimeout: const Duration(seconds: 30),
        receiveTimeout: const Duration(seconds: 30),
        headers: {
          'Accept': '*/*',
          'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.8',
        },
        followRedirects: true,
        maxRedirects: 5,
        validateStatus: (status) => true,
      ),
    );

    // 复用平台适配器，保留 Cronet / Cupertino / DoH / 代理配置
    configurePlatformAdapter(client);
    client.interceptors.add(CronetFallbackInterceptor(client));
    client.interceptors.add(
      dio.InterceptorsWrapper(
        onRequest: (options, handler) {
          options.headers.putIfAbsent(
            'User-Agent',
            () => AppConstants.userAgent,
          );
          options.extra['skipWebViewAdapter'] = true;
          handler.next(options);
        },
      ),
    );
    return client;
  }

  /// 判断目标 URI 是否属于 [AppConstants.baseUrl] 同源主站。
  ///
  /// 相对路径（空 host）视作同源；其他任何域名（包括第三方图床及独立 CDN 子域）
  /// 均视作外部/CDN 资源走精简客户端。
  static bool isSameOriginHost(Uri uri, {String? baseUrl}) {
    final host = uri.host.toLowerCase();
    if (host.isEmpty) return true;
    final origin = Uri.tryParse(baseUrl ?? AppConstants.baseUrl);
    if (origin == null || origin.host.isEmpty) return false;
    return host == origin.host.toLowerCase();
  }

  /// 获取主站认证 Dio 实例（保留向后兼容）。
  dio.Dio get dioInstance => _authenticatedDio;

  /// 获取外部/CDN 精简 Dio 实例。
  dio.Dio get cdnDioInstance => _cdnDio;

  /// 按 URI 选择对应的底层 Dio 实例。
  dio.Dio selectClientForUri(Uri uri) {
    return isSameOriginHost(uri, baseUrl: _originBaseUrl)
        ? _authenticatedDio
        : _cdnDio;
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    try {
      final headers = <String, dynamic>{};
      request.headers.forEach((key, value) {
        headers[key] = value;
      });

      Uint8List? bodyBytes;
      if (request is http.Request && request.bodyBytes.isNotEmpty) {
        bodyBytes = request.bodyBytes;
      } else if (request is http.MultipartRequest) {
        final stream = request.finalize();
        final bytes = await stream.toBytes();
        bodyBytes = Uint8List.fromList(bytes);
      }

      final client = selectClientForUri(request.url);
      final response = await client.request<dio.ResponseBody>(
        request.url.toString(),
        options: dio.Options(
          method: request.method,
          headers: headers,
          responseType: dio.ResponseType.stream,
          validateStatus: (status) => true,
        ),
        data: bodyBytes != null ? Stream.fromIterable([bodyBytes]) : null,
      );

      final responseHeaders = <String, String>{};
      response.headers.forEach((name, values) {
        responseHeaders[name] = values.join(', ');
      });

      final contentLengthStr = responseHeaders['content-length'];
      final contentLength = contentLengthStr != null
          ? int.tryParse(contentLengthStr)
          : null;

      final responseBody = response.data;
      final Stream<List<int>> responseStream = responseBody != null
          ? responseBody.stream
          : Stream.value(<int>[]);

      return http.StreamedResponse(
        responseStream,
        response.statusCode ?? 200,
        headers: responseHeaders,
        contentLength: contentLength,
        request: request,
        reasonPhrase: response.statusMessage,
      );
    } on dio.DioException catch (e) {
      if (e.type == dio.DioExceptionType.connectionTimeout ||
          e.type == dio.DioExceptionType.receiveTimeout) {
        throw http.ClientException(
          'Request timeout: ${e.message}',
          request.url,
        );
      }
      throw http.ClientException('Dio error: ${e.message}', request.url);
    }
  }

  @override
  void close() {
    // 不关闭共享的 Dio 实例
  }
}
