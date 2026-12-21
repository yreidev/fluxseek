import 'dart:convert';

import 'package:dio/dio.dart';

import 'webdav_config.dart';

/// Exception thrown on WebDAV protocol or transport failures.
class WebDavException implements Exception {
  const WebDavException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => statusCode != null
      ? 'WebDavException($statusCode): $message'
      : 'WebDavException: $message';
}

/// Lightweight WebDAV HTTP client built on pure [Dio] + Basic Auth.
///
/// Uses `validateStatus: (_) => true` so callers can handle 207/404/405/409
/// explicitly across Nutstore / Nextcloud / Alist servers.
class WebDavClient {
  WebDavClient({
    required this.config,
    Dio? dio,
  }) : _dio = dio ?? _createDefaultDio();

  final WebDavConfig config;
  final Dio _dio;

  static Dio _createDefaultDio() {
    return Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 30),
        sendTimeout: const Duration(seconds: 30),
        validateStatus: (_) => true,
        responseType: ResponseType.plain,
      ),
    );
  }

  String get _authHeader {
    final raw = '${config.username}:${config.password}';
    return 'Basic ${base64Encode(utf8.encode(raw))}';
  }

  Map<String, String> _headers([Map<String, String>? extra]) => {
    'Authorization': _authHeader,
    ...?extra,
  };

  /// Safely joins [config.endpointUrl] and [relativePath], encoding each
  /// path segment and rejecting `..` traversal segments.
  String buildUrl(String relativePath) {
    final baseUri = Uri.parse(config.endpointUrl.trim());
    final baseSegments = baseUri.pathSegments
        .where((s) => s.isNotEmpty)
        .toList();
    final relSegments = relativePath
        .split('/')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty && s != '.')
        .toList();
    for (final seg in relSegments) {
      if (seg == '..') {
        throw const WebDavException('Invalid relative WebDAV path segment');
      }
    }
    final combined = [...baseSegments, ...relSegments];
    final joinedPath = '/${combined.map(Uri.encodeComponent).join('/')}';
    return baseUri.replace(path: joinedPath, query: null, fragment: null).toString();
  }

  /// Verifies endpoint reachability and credentials via `PROPFIND Depth: 0`.
  Future<void> testConnection() async {
    final url = buildUrl('');
    final response = await _dio.request<String>(
      url,
      options: Options(
        method: 'PROPFIND',
        headers: _headers({'Depth': '0'}),
        validateStatus: (_) => true,
        responseType: ResponseType.plain,
      ),
    );
    final status = response.statusCode ?? 0;
    if (status == 207 || (status >= 200 && status < 300)) {
      return;
    }
    if (status == 405) {
      final optionsRes = await _dio.request<String>(
        url,
        options: Options(
          method: 'OPTIONS',
          headers: _headers(),
          validateStatus: (_) => true,
          responseType: ResponseType.plain,
        ),
      );
      final optStatus = optionsRes.statusCode ?? 0;
      if (optStatus >= 200 && optStatus < 300) return;
    }
    if (status == 401 || status == 403) {
      throw WebDavException('Authentication failed', statusCode: status);
    }
    throw WebDavException('Unexpected status $status', statusCode: status);
  }

  /// Creates each segment along [directoryPath] using `MKCOL`, ignoring
  /// already-existing directory codes (301/405/409).
  Future<void> ensureDirectory(String directoryPath) async {
    final segments = directoryPath
        .split('/')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty && s != '.')
        .toList();
    if (segments.isEmpty) return;

    final current = <String>[];
    for (final seg in segments) {
      current.add(seg);
      final url = '${buildUrl(current.join('/'))}/';
      final response = await _dio.request<String>(
        url,
        options: Options(
          method: 'MKCOL',
          headers: _headers(),
          validateStatus: (_) => true,
          responseType: ResponseType.plain,
        ),
      );
      final status = response.statusCode ?? 0;
      if ((status >= 200 && status < 300) ||
          status == 301 ||
          status == 405 ||
          status == 409) {
        continue;
      }
      if (status == 401 || status == 403) {
        throw WebDavException('Permission denied for MKCOL', statusCode: status);
      }
      throw WebDavException('MKCOL failed ($status)', statusCode: status);
    }
  }

  /// Downloads a UTF-8 text file, returning `null` if the server returns 404.
  Future<String?> getText(String relativePath) async {
    final response = await _dio.get<String>(
      buildUrl(relativePath),
      options: Options(
        headers: _headers(),
        validateStatus: (_) => true,
        responseType: ResponseType.plain,
      ),
    );
    final status = response.statusCode ?? 0;
    if (status == 404) return null;
    if (status >= 200 && status < 300) {
      return response.data ?? '';
    }
    throw WebDavException('GET failed for $relativePath', statusCode: status);
  }

  /// Uploads a UTF-8 text file via `PUT`.
  Future<void> putText(
    String relativePath,
    String content, {
    String contentType = 'text/plain; charset=utf-8',
  }) async {
    final response = await _dio.put<String>(
      buildUrl(relativePath),
      data: content,
      options: Options(
        headers: _headers({'Content-Type': contentType}),
        validateStatus: (_) => true,
        responseType: ResponseType.plain,
      ),
    );
    final status = response.statusCode ?? 0;
    if (status >= 200 && status < 300) return;
    throw WebDavException('PUT failed for $relativePath', statusCode: status);
  }

  /// Deletes a remote resource, ignoring 404 (already absent).
  Future<void> delete(String relativePath) async {
    final response = await _dio.delete<String>(
      buildUrl(relativePath),
      options: Options(
        headers: _headers(),
        validateStatus: (_) => true,
        responseType: ResponseType.plain,
      ),
    );
    final status = response.statusCode ?? 0;
    if ((status >= 200 && status < 300) || status == 404) return;
    throw WebDavException(
      'DELETE failed for $relativePath',
      statusCode: status,
    );
  }
}
