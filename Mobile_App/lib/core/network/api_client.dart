import 'dart:async';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:uuid/uuid.dart';

import 'api_exception.dart';
import 'offline.dart';

/// Supplies and renews the bearer token for one ERP.  Implemented by the
/// session layer (spoke refresh-token rotation, control-plane re-exchange).
enum RenewResult { renewed, offline, lost }

abstract class AuthHandler {
  String? get accessToken;

  /// Renew credentials.  MUST be single-flight: concurrent 401s share one
  /// renewal (refresh tokens are single-use and rotated server-side, exactly
  /// the race the web app's api.ts guards against).  `offline` keeps the user
  /// signed in (only this request fails); `lost` means sign in again.
  Future<RenewResult> renew();

  /// Called when renewal failed: the user has to sign in again.
  void onAuthLost();
}

/// One page of a list endpoint (`meta.pagination` from app/common/pagination.py).
class PageResult<T> {
  const PageResult({
    required this.items,
    required this.page,
    required this.pageSize,
    required this.totalRecords,
    required this.totalPages,
    required this.hasNext,
    this.extra = const {},
  });

  final List<T> items;
  final int page;
  final int pageSize;
  final int totalRecords;
  final int totalPages;
  final bool hasNext;

  /// Any other keys the endpoint returned beside the items (counters, totals…).
  final Map<String, dynamic> extra;
}

/// Thin Dio wrapper for one backend (`<origin>/api/v1`): bearer auth with
/// single-flight renewal, request ids, envelope unwrapping, cold-start-friendly
/// timeouts and automatic retry of idempotent GETs on network failures.
class ApiClient {
  ApiClient({required this.apiV1, this.auth, this.clientTag = 'erp-mobile', this.offlineKey, Dio? dio})
      : _dio = dio ??
            Dio(BaseOptions(
              baseUrl: apiV1,
              // Render instances can take up to ~60 s to wake up.
              connectTimeout: const Duration(seconds: 30),
              receiveTimeout: const Duration(seconds: 75),
              sendTimeout: const Duration(seconds: 75),
              headers: {'Accept': 'application/json'},
            )) {
    _dio.interceptors.add(InterceptorsWrapper(onRequest: _onRequest, onError: _onError));
  }

  final String apiV1;
  final AuthHandler? auth;
  final String clientTag;

  /// ERP key used for the offline cache / queue (null = no offline support, e.g. unauthenticated calls).
  final String? offlineKey;

  /// Writes that must never be replayed later (auth, devices, GPS punches / tracking, uploads).
  static final _noQueue = RegExp(r'^/(auth|mobile|global)/|/punch-(in|out)|/biometric-punch|/tracking/|/check-(in|out)|upload|/read(-all)?$');
  final Dio _dio;
  static const _uuid = Uuid();
  static const _maxGetRetries = 2;

  Dio get dio => _dio;

  void _onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    final token = auth?.accessToken;
    if (token != null && token.isNotEmpty && options.extra['skipAuth'] != true) {
      options.headers['Authorization'] = 'Bearer $token';
    }
    options.headers['X-Request-ID'] ??= _uuid.v4();
    options.headers['X-Client'] = clientTag;
    handler.next(options);
  }

  Future<void> _onError(DioException err, ErrorInterceptorHandler handler) async {
    final options = err.requestOptions;

    // 1) Expired / revoked access token -> renew once, then replay the request.
    if (err.response?.statusCode == 401 &&
        auth != null &&
        options.extra['skipAuth'] != true &&
        options.extra['authRetried'] != true) {
      final result = await auth!.renew();
      if (result == RenewResult.renewed) {
        options.extra['authRetried'] = true;
        options.headers['Authorization'] = 'Bearer ${auth!.accessToken}';
        try {
          return handler.resolve(await _dio.fetch(options));
        } on DioException catch (e) {
          return handler.next(e);
        }
      }
      if (result == RenewResult.lost) auth!.onAuthLost();
      return handler.next(err);
    }

    // 2) Network hiccup / server waking up -> retry idempotent GETs with backoff.
    final transient = err.type == DioExceptionType.connectionError ||
        err.type == DioExceptionType.connectionTimeout ||
        (err.response?.statusCode == 502 || err.response?.statusCode == 503 || err.response?.statusCode == 504);
    final attempt = (options.extra['attempt'] as int?) ?? 0;
    if (transient && options.method.toUpperCase() == 'GET' && attempt < _maxGetRetries) {
      options.extra['attempt'] = attempt + 1;
      await Future<void>.delayed(Duration(milliseconds: 600 * pow(2, attempt).toInt()));
      try {
        return handler.resolve(await _dio.fetch(options));
      } on DioException catch (e) {
        return handler.next(e);
      }
    }
    handler.next(err);
  }

  /// Returns the envelope's `data` (or the raw body for endpoints without an envelope).
  static dynamic unwrap(dynamic body) {
    if (body is Map && body.containsKey('success') && body.containsKey('data')) return body['data'];
    return body;
  }

  Future<T> _call<T>(
    Future<Response<dynamic>> Function() send,
    T Function(Response<dynamic>) read, {
    String? cacheKey,
    String? queueMethod,
    String? queuePath,
    Map<String, dynamic>? queueQuery,
    Object? queueBody,
  }) async {
    try {
      final response = await send();
      final body = response.data;
      if (body is Map && body['success'] == false) {
        throw ApiException.fromBody(response.statusCode, body);
      }
      if (cacheKey != null) OfflineStore.instance.put(cacheKey, body);
      return read(response);
    } on DioException catch (e) {
      final err = ApiException.fromDio(e);
      if (err.isOffline) {
        // Read: serve the last copy of this screen, if we have one.
        if (cacheKey != null) {
          final cached = OfflineStore.instance.get(cacheKey);
          if (cached != null) {
            OfflineStore.instance.emit(const OfflineEvent(OfflineEventKind.servedFromCache));
            return read(Response<dynamic>(requestOptions: e.requestOptions, data: cached, statusCode: 200));
          }
        }
        // Write: keep it and send it when the phone is back online.
        if (queueMethod != null && offlineKey != null && queueBody is! FormData && !_noQueue.hasMatch(queuePath ?? '')) {
          OfflineStore.instance.enqueue(erpKey: offlineKey!, method: queueMethod, path: queuePath!, query: queueQuery, body: queueBody);
          return read(Response<dynamic>(requestOptions: e.requestOptions, data: {'success': true, 'data': {'queued': true, 'offline': true}}, statusCode: 202));
        }
      }
      throw err;
    }
  }

  String? _ck(String path, Map<String, dynamic>? query) => offlineKey == null ? null : OfflineStore.keyFor(offlineKey!, path, query);

  /// Replays one queued write (used by the offline sync; never re-queues).
  Future<void> replay(QueuedWrite w) => _call(
        () => _dio.request(w.path, data: w.body, queryParameters: _clean(w.query), options: Options(method: w.method)),
        (r) => r.data,
      );

  Future<dynamic> get(String path, {Map<String, dynamic>? query, bool skipAuth = false, CancelToken? cancel}) =>
      _call(
        () => _dio.get(path, queryParameters: _clean(query), cancelToken: cancel, options: Options(extra: {'skipAuth': skipAuth})),
        (r) => unwrap(r.data),
        cacheKey: skipAuth ? null : _ck(path, query),
      );

  /// Full response body (envelope incl. `meta`) for endpoints with their own paging shape.
  Future<Map<String, dynamic>> getEnvelope(String path, {Map<String, dynamic>? query, CancelToken? cancel}) => _call(
        () => _dio.get(path, queryParameters: _clean(query), cancelToken: cancel),
        (r) => r.data is Map ? Map<String, dynamic>.from(r.data as Map) : <String, dynamic>{'data': r.data},
        cacheKey: _ck(path, query),
      );

  Future<dynamic> post(String path, {Object? body, Map<String, dynamic>? query, bool skipAuth = false}) => _call(
        () => _dio.post(path, data: body, queryParameters: _clean(query), options: Options(extra: {'skipAuth': skipAuth})),
        (r) => unwrap(r.data),
        queueMethod: skipAuth ? null : 'POST',
        queuePath: path,
        queueQuery: query,
        queueBody: body,
      );

  Future<dynamic> put(String path, {Object? body}) =>
      _call(() => _dio.put(path, data: body), (r) => unwrap(r.data), queueMethod: 'PUT', queuePath: path, queueBody: body);

  Future<dynamic> patch(String path, {Object? body}) =>
      _call(() => _dio.patch(path, data: body), (r) => unwrap(r.data), queueMethod: 'PATCH', queuePath: path, queueBody: body);

  Future<dynamic> delete(String path, {Object? body}) =>
      _call(() => _dio.delete(path, data: body), (r) => unwrap(r.data), queueMethod: 'DELETE', queuePath: path, queueBody: body);

  /// List endpoint helper: accepts `data` as a list or as `{items|records|results: [...]}`
  /// and reads `meta.pagination`.
  Future<PageResult<T>> getPage<T>(
    String path, {
    required T Function(Map<String, dynamic>) parse,
    int page = 1,
    int pageSize = 20,
    Map<String, dynamic>? query,
    CancelToken? cancel,
  }) {
    return _call(
      () => _dio.get(
        path,
        queryParameters: _clean({...?query, 'page': page, 'page_size': pageSize}),
        cancelToken: cancel,
      ),
      cacheKey: page == 1 ? _ck(path, {...?query, 'page': page, 'page_size': pageSize}) : null,
      (r) {
        final body = r.data;
        final data = unwrap(body);
        List<dynamic> raw = const [];
        var extra = <String, dynamic>{};
        if (data is List) {
          raw = data;
        } else if (data is Map) {
          raw = (data['items'] ?? data['records'] ?? data['results'] ?? data['data'] ?? const []) as List<dynamic>;
          extra = Map<String, dynamic>.from(data)..removeWhere((k, _) => k == 'items' || k == 'records' || k == 'results');
        }
        Map<String, dynamic> pagination = const {};
        if (body is Map && body['meta'] is Map && (body['meta'] as Map)['pagination'] is Map) {
          pagination = Map<String, dynamic>.from((body['meta'] as Map)['pagination'] as Map);
        } else if (data is Map && data['pagination'] is Map) {
          pagination = Map<String, dynamic>.from(data['pagination'] as Map);
        } else if (data is Map && data['total'] != null) {
          pagination = {'total_records': data['total'], 'current_page': data['page'] ?? page, 'page_size': data['page_size'] ?? pageSize};
        }
        final items = raw.whereType<Map>().map((m) => parse(Map<String, dynamic>.from(m))).toList();
        final total = _toInt(pagination['total_records']) ?? items.length;
        final size = _toInt(pagination['page_size']) ?? pageSize;
        final current = _toInt(pagination['current_page']) ?? page;
        final pages = _toInt(pagination['total_pages']) ?? (size > 0 ? (total + size - 1) ~/ size : 1);
        final hasNext = pagination['has_next'] is bool ? pagination['has_next'] as bool : current < pages;
        return PageResult<T>(
          items: items,
          page: current,
          pageSize: size,
          totalRecords: total,
          totalPages: pages,
          hasNext: hasNext,
          extra: extra,
        );
      },
    );
  }

  static int? _toInt(dynamic v) => v is int ? v : (v is num ? v.toInt() : int.tryParse('${v ?? ''}'));

  static Map<String, dynamic>? _clean(Map<String, dynamic>? query) {
    if (query == null) return null;
    final out = <String, dynamic>{};
    query.forEach((k, v) {
      if (v == null) return;
      if (v is String && v.isEmpty) return;
      out[k] = v;
    });
    return out;
  }
}
