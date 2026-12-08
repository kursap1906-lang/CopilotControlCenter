import 'dart:convert';
import 'dart:typed_data';

import 'package:copilot_control_center/src/core/api.dart';
import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

class _ErrorAdapter implements HttpClientAdapter {
  _ErrorAdapter(this.body);

  final Map<String, dynamic> body;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => ResponseBody.fromString(
    jsonEncode(body),
    422,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );

  @override
  void close({bool force = false}) {}
}

class _TransientAdapter implements HttpClientAdapter {
  _TransientAdapter(this.failure, {this.failures = 1});

  final DioExceptionType failure;
  final int failures;
  int calls = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    calls++;
    if (calls <= failures && failure != DioExceptionType.badResponse) {
      throw DioException(requestOptions: options, type: failure);
    }
    return ResponseBody.fromString(
      '{"ok":true}',
      calls <= failures ? 503 : 200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _SessionAdapter implements HttpClientAdapter {
  final actingAsHeaders = <Object?>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    actingAsHeaders.add(options.headers['X-Admin-Act-As']);
    final body = options.path.endsWith('/auth/login')
        ? '{"sessionToken":"new-session","csrfToken":"new-csrf"}'
        : '{"ok":true}';
    return ResponseBody.fromString(
      body,
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _SlowDownloadAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      Future<ResponseBody>.delayed(
        const Duration(seconds: 60),
        () => ResponseBody.fromBytes([37, 80, 68, 70], 200),
      ).timeout(
        options.receiveTimeout!,
        onTimeout: () => throw DioException(
          requestOptions: options,
          type: DioExceptionType.receiveTimeout,
        ),
      );

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'a saved PDF transfer can finish beyond the normal API deadline',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      final dio = Dio(
        BaseOptions(
          baseUrl: 'https://workspace.example.test/api',
          receiveTimeout: const Duration(seconds: 45),
        ),
      )..httpClientAdapter = _SlowDownloadAdapter();
      addTearDown(() => dio.close(force: true));
      final api = ApiClient(dio: dio);
      Uint8List? bytes;
      Object? failure;
      final download = api
          .downloadWorkspaceFile('saved-pdf')
          .then<void>(
            (value) {
              bytes = value;
            },
            onError: (Object error) {
              failure = error;
            },
          );
      await tester.pump();
      await tester.pump(const Duration(seconds: 61));
      await download;
      expect(failure, isNull);
      expect(bytes, orderedEquals([37, 80, 68, 70]));
    },
  );

  test(
    'does not carry administrator account mode into a new session',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      final adapter = _SessionAdapter();
      final dio = Dio(
        BaseOptions(baseUrl: 'https://workspace.example.test/api'),
      )..httpClientAdapter = adapter;
      addTearDown(() => dio.close(force: true));
      final api = ApiClient(dio: dio);
      api.setAdminActAsUser('cltesttarget000000000000001');

      await api.signIn(
        email: 'user@example.test',
        password: 'a-secure-password',
      );
      await api.request('/community/projects');

      expect(adapter.actingAsHeaders, ['cltesttarget000000000000001', isNull]);
    },
  );

  test('clears administrator account mode when forgetting a session', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final adapter = _SessionAdapter();
    final dio = Dio(BaseOptions(baseUrl: 'https://workspace.example.test/api'))
      ..httpClientAdapter = adapter;
    addTearDown(() => dio.close(force: true));
    final api = ApiClient(dio: dio);
    api.setAdminActAsUser('cltesttarget000000000000001');

    await api.forgetSession();
    await api.request('/community/projects');

    expect(adapter.actingAsHeaders, [isNull]);
  });

  for (final failure in [
    DioExceptionType.connectionTimeout,
    DioExceptionType.connectionError,
    DioExceptionType.receiveTimeout,
    DioExceptionType.badResponse,
  ]) {
    test('retries a transient GET once: $failure', () async {
      FlutterSecureStorage.setMockInitialValues({});
      final adapter = _TransientAdapter(failure);
      final dio = Dio(
        BaseOptions(baseUrl: 'https://workspace.example.test/api'),
      )..httpClientAdapter = adapter;
      addTearDown(() => dio.close(force: true));
      expect(await ApiClient(dio: dio).request('/community/projects'), {
        'ok': true,
      });
      expect(adapter.calls, 2);
    });
  }

  test('exhausted read retry surfaces the error, not empty data', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final adapter = _TransientAdapter(
      DioExceptionType.connectionTimeout,
      failures: 10,
    );
    final dio = Dio(BaseOptions(baseUrl: 'https://workspace.example.test/api'))
      ..httpClientAdapter = adapter;
    addTearDown(() => dio.close(force: true));
    await expectLater(
      ApiClient(dio: dio).request('/community/projects'),
      throwsA(isA<ApiException>()),
    );
    expect(adapter.calls, 2);
  });

  for (final method in ['POST', 'PUT', 'DELETE']) {
    test('never retries a $method with an uncertain result', () async {
      FlutterSecureStorage.setMockInitialValues({});
      final adapter = _TransientAdapter(DioExceptionType.receiveTimeout);
      final dio = Dio(
        BaseOptions(baseUrl: 'https://workspace.example.test/api'),
      )..httpClientAdapter = adapter;
      addTearDown(() => dio.close(force: true));
      await expectLater(
        ApiClient(dio: dio).request('/community/projects', method: method),
        throwsA(isA<ApiException>()),
      );
      expect(adapter.calls, 1);
    });
  }

  for (final failure in [
    DioExceptionType.connectionError,
    DioExceptionType.connectionTimeout,
    DioExceptionType.receiveTimeout,
    DioExceptionType.badResponse,
    DioExceptionType.badCertificate,
    DioExceptionType.cancel,
  ]) {
    test(
      'classifies reconnectable failures without claiming a request was never sent: $failure',
      () async {
        FlutterSecureStorage.setMockInitialValues({});
        final adapter = _TransientAdapter(failure, failures: 10);
        final dio = Dio(
          BaseOptions(baseUrl: 'https://workspace.example.test/api'),
        )..httpClientAdapter = adapter;
        addTearDown(() => dio.close(force: true));
        await expectLater(
          ApiClient(dio: dio)
              .request('/workspace/analyses/test', method: 'POST'),
          throwsA(
            isA<ApiException>()
                .having(
                  (error) => error.isTransientConnectionError,
                  'isTransientConnectionError',
                  failure != DioExceptionType.badCertificate &&
                      failure != DioExceptionType.cancel,
                )
                .having(
                  (error) => error.message,
                  'message',
                  isNot(contains('nie dotarło')),
                ),
          ),
        );
        expect(
          adapter.calls,
          1,
          reason: 'Reconnectability of reads must never retry a write.',
        );
      },
    );
  }

  test(
    'PDF preview retries a transient read and allows time for rendering',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      final adapter = _TransientAdapter(DioExceptionType.connectionError);
      final dio = Dio(
        BaseOptions(baseUrl: 'https://workspace.example.test/api'),
      )..httpClientAdapter = adapter;
      final requests = <RequestOptions>[];
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            requests.add(options);
            handler.next(options);
          },
        ),
      );
      addTearDown(() => dio.close(force: true));
      final bytes = await ApiClient(dio: dio)
          .downloadProjectBriefPreview('test');
      expect(bytes, isNotEmpty);
      expect(adapter.calls, 2);
      expect(
        requests.every(
          (request) =>
              request.method == 'GET' &&
              request.responseType == ResponseType.bytes &&
              request.receiveTimeout == const Duration(minutes: 3),
        ),
        isTrue,
      );
    },
  );

  test('shows the server reason for an unmapped API error', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final dio = Dio(BaseOptions(baseUrl: 'https://workspace.example.test/api'))
      ..httpClientAdapter = _ErrorAdapter({
        'error': {
          'code': 'PROJECT_BRIEF_SOURCE_MISSING',
          'message':
              'Brakuje wymaganych źródeł. Dokument nie został utworzony.',
        },
      });
    addTearDown(() => dio.close(force: true));

    await expectLater(
      ApiClient(dio: dio).request('/workspace/projects/brief'),
      throwsA(
        isA<ApiException>().having(
          (error) => error.message,
          'message',
          'Brakuje wymaganych źródeł. Dokument nie został utworzony.',
        ),
      ),
    );
  });

  test('reports an unmapped API error without a server reason', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final dio = Dio(BaseOptions(baseUrl: 'https://workspace.example.test/api'))
      ..httpClientAdapter = _ErrorAdapter({
        'error': {'code': 'PROJECT_BRIEF_SOURCE_MISSING'},
      });
    addTearDown(() => dio.close(force: true));

    await expectLater(
      ApiClient(dio: dio).request('/workspace/projects/brief'),
      throwsA(
        isA<ApiException>().having(
          (error) => error.message,
          'message',
          'Serwer zgłosił błąd (PROJECT_BRIEF_SOURCE_MISSING), ale nie podał jego opisu.',
        ),
      ),
    );
  });
}
