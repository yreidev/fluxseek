import 'dart:async';

import 'package:dio/dio.dart';

/// Exception thrown on Notion API errors.
class NotionApiException implements Exception {
  const NotionApiException(
    this.message, {
    this.statusCode,
    this.code,
  });

  final String message;
  final int? statusCode;
  final String? code;

  @override
  String toString() {
    final parts = <String>['NotionApiException'];
    if (statusCode != null) parts.add('($statusCode)');
    if (code != null && code!.isNotEmpty) parts.add('[$code]');
    return '${parts.join('')}: $message';
  }
}

/// Thin REST client for the Notion API (`2022-06-28`) backed by injectable [Dio].
class NotionClient {
  NotionClient({
    required this.token,
    Dio? dio,
    this.baseUrl = defaultBaseUrl,
    this.notionVersion = defaultNotionVersion,
    this.maxRetries = 2,
  }) : _dio = dio ?? _createDefaultDio();

  static const String defaultBaseUrl = 'https://api.notion.com/v1';
  static const String defaultNotionVersion = '2022-06-28';

  final String token;
  final String baseUrl;
  final String notionVersion;
  final int maxRetries;
  final Dio _dio;

  static Dio _createDefaultDio() {
    return Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 30),
        sendTimeout: const Duration(seconds: 30),
        validateStatus: (_) => true,
      ),
    );
  }

  Map<String, String> get _headers => {
    'Authorization': 'Bearer ${token.trim()}',
    'Notion-Version': notionVersion,
    'Content-Type': 'application/json',
  };

  Future<Map<String, dynamic>> _request(
    String method,
    String path, {
    Object? data,
    Map<String, dynamic>? queryParameters,
  }) async {
    final trimmedBase = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    final url = '$trimmedBase$path';

    var attempt = 0;
    while (true) {
      final response = await _dio.request<dynamic>(
        url,
        data: data,
        queryParameters: queryParameters,
        options: Options(
          method: method,
          headers: _headers,
          validateStatus: (_) => true,
        ),
      );
      final status = response.statusCode ?? 0;

      if (status == 429 && attempt < maxRetries) {
        final retryAfterRaw = response.headers.value('retry-after');
        final seconds = (int.tryParse(retryAfterRaw ?? '') ?? 1).clamp(1, 5);
        attempt++;
        await Future<void>.delayed(Duration(seconds: seconds));
        continue;
      }

      if (status >= 200 && status < 300) {
        final body = response.data;
        if (body is Map<String, dynamic>) return body;
        if (body is Map) return body.cast<String, dynamic>();
        return const {};
      }

      String message = 'HTTP $status';
      String? code;
      final body = response.data;
      if (body is Map) {
        code = body['code']?.toString();
        message = body['message']?.toString() ?? message;
      }
      throw NotionApiException(message, statusCode: status, code: code);
    }
  }

  Future<Map<String, dynamic>> retrieveDatabase(String databaseId) =>
      _request('GET', '/databases/$databaseId');

  Future<Map<String, dynamic>> updateDatabaseProperties(
    String databaseId,
    Map<String, dynamic> properties,
  ) => _request(
    'PATCH',
    '/databases/$databaseId',
    data: {'properties': properties},
  );

  Future<Map<String, dynamic>> queryDatabase(
    String databaseId, {
    Map<String, dynamic>? filter,
    String? startCursor,
    int pageSize = 100,
  }) {
    final body = <String, dynamic>{
      'page_size': pageSize.clamp(1, 100),
      'filter': ?filter,
      if (startCursor != null && startCursor.isNotEmpty)
        'start_cursor': startCursor,
    };
    return _request('POST', '/databases/$databaseId/query', data: body);
  }

  Future<Map<String, dynamic>> createPage({
    required String databaseId,
    required Map<String, dynamic> properties,
    List<Map<String, dynamic>>? children,
  }) {
    final body = <String, dynamic>{
      'parent': {'database_id': databaseId},
      'properties': properties,
      if (children != null && children.isNotEmpty) 'children': children,
    };
    return _request('POST', '/pages', data: body);
  }

  Future<Map<String, dynamic>> updatePageProperties(
    String pageId,
    Map<String, dynamic> properties,
  ) => _request('PATCH', '/pages/$pageId', data: {'properties': properties});

  Future<Map<String, dynamic>> archivePage(String pageId) =>
      _request('PATCH', '/pages/$pageId', data: {'archived': true});

  Future<Map<String, dynamic>> retrieveBlockChildren(
    String blockId, {
    String? startCursor,
    int pageSize = 100,
  }) => _request(
    'GET',
    '/blocks/$blockId/children',
    queryParameters: {
      'page_size': pageSize.clamp(1, 100),
      if (startCursor != null && startCursor.isNotEmpty)
        'start_cursor': startCursor,
    },
  );

  Future<Map<String, dynamic>> appendBlockChildren(
    String blockId,
    List<Map<String, dynamic>> children,
  ) => _request(
    'PATCH',
    '/blocks/$blockId/children',
    data: {'children': children},
  );

  Future<Map<String, dynamic>> deleteBlock(String blockId) =>
      _request('DELETE', '/blocks/$blockId');
}
