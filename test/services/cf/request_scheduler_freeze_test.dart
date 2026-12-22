import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/services/network/interceptors/request_scheduler_interceptor.dart';

class _TestRequestHandler extends RequestInterceptorHandler {
  final Completer<RequestOptions> nextCalled = Completer<RequestOptions>();
  final Completer<DioException> rejectCalled = Completer<DioException>();

  @override
  void next(RequestOptions requestOptions) {
    if (!nextCalled.isCompleted) nextCalled.complete(requestOptions);
  }

  @override
  void reject(
    DioException error, [
    bool callFollowingErrorInterceptor = false,
  ]) {
    if (!rejectCalled.isCompleted) rejectCalled.complete(error);
  }
}

void main() {
  group('RequestSchedulerInterceptor CF freeze', () {
    test('cancels silent request immediately during CF verification', () async {
      final idle = Completer<void>();
      var escalated = false;
      final interceptor = RequestSchedulerInterceptor(
        isCfVerifying: () => true,
        waitForCfIdle: () => idle.future,
        onVisibleRequestBlocked: () => escalated = true,
      );

      final handler = _TestRequestHandler();
      final options = RequestOptions(
        path: '/api/notification/unread-count',
        extra: {'isSilent': true},
      );
      interceptor.onRequest(options, handler);

      final err = await handler.rejectCalled.future;
      expect(err.type, DioExceptionType.cancel);
      expect(escalated, isFalse);
      expect(handler.nextCalled.isCompleted, isFalse);
      idle.complete();
    });

    test('blocks visible request until CF finishes and escalates', () async {
      final idle = Completer<void>();
      var escalated = false;
      final interceptor = RequestSchedulerInterceptor(
        isCfVerifying: () => true,
        waitForCfIdle: () => idle.future,
        onVisibleRequestBlocked: () => escalated = true,
      );

      final handler = _TestRequestHandler();
      final options = RequestOptions(path: '/api/account/getInfo/1');
      interceptor.onRequest(options, handler);

      await Future<void>.delayed(Duration.zero);
      expect(escalated, isTrue);
      expect(handler.nextCalled.isCompleted, isFalse);
      expect(handler.rejectCalled.isCompleted, isFalse);

      idle.complete();
      final passed = await handler.nextCalled.future;
      expect(passed.path, '/api/account/getInfo/1');
    });

    test('skipCfBlock bypasses freeze even while CF verifying', () async {
      final idle = Completer<void>();
      var escalated = false;
      final interceptor = RequestSchedulerInterceptor(
        isCfVerifying: () => true,
        waitForCfIdle: () => idle.future,
        onVisibleRequestBlocked: () => escalated = true,
      );

      final handler = _TestRequestHandler();
      final options = RequestOptions(
        path: '/api/content/list-categories',
        extra: {'skipCfBlock': true, 'isSilent': true},
      );
      interceptor.onRequest(options, handler);

      final passed = await handler.nextCalled.future;
      expect(passed.path, '/api/content/list-categories');
      expect(escalated, isFalse);
      idle.complete();
    });

    test('rejects visible request cancelled while waiting for CF', () async {
      final idle = Completer<void>();
      final cancelToken = CancelToken();
      final interceptor = RequestSchedulerInterceptor(
        isCfVerifying: () => true,
        waitForCfIdle: () => idle.future,
        onVisibleRequestBlocked: () {},
      );

      final handler = _TestRequestHandler();
      final options = RequestOptions(
        path: '/api/topics',
        cancelToken: cancelToken,
      );
      interceptor.onRequest(options, handler);

      await Future<void>.delayed(Duration.zero);
      cancelToken.cancel('user left page');
      idle.complete();

      final err = await handler.rejectCalled.future;
      expect(err.type, DioExceptionType.cancel);
    });
  });
}
