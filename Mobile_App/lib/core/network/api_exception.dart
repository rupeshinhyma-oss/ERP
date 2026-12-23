import 'package:dio/dio.dart';

/// One error type for the whole app, built from the backend's standard error
/// envelope (`{success:false, message, errors:[{code,message}], meta}`) or from
/// FastAPI's plain `{detail: ...}` shape, or from a network failure.
class ApiException implements Exception {
  ApiException({
    required this.message,
    this.statusCode,
    this.code,
    this.requestId,
    this.fieldErrors = const {},
    this.isNetwork = false,
    this.isTimeout = false,
  });

  final String message;
  final int? statusCode;
  final String? code;
  final String? requestId;

  /// Field name -> message, for validation errors (422).
  final Map<String, String> fieldErrors;
  final bool isNetwork;
  final bool isTimeout;

  bool get isUnauthorized => statusCode == 401;
  bool get isForbidden => statusCode == 403;
  bool get isNotFound => statusCode == 404;
  bool get isServerError => (statusCode ?? 0) >= 500;
  bool get isOffline => isNetwork || isTimeout;

  factory ApiException.fromDio(DioException e) {
    switch (e.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.sendTimeout:
        return ApiException(
          message: 'The server is taking too long to respond (it may be waking up). Please try again.',
          isTimeout: true,
        );
      case DioExceptionType.connectionError:
        return ApiException(message: 'No connection to the server. Check your internet and try again.', isNetwork: true);
      case DioExceptionType.badCertificate:
        return ApiException(message: 'Secure connection to the server failed.', isNetwork: true);
      case DioExceptionType.cancel:
        return ApiException(message: 'Request cancelled.');
      case DioExceptionType.badResponse:
      case DioExceptionType.unknown:
        break;
      default:
        // Newer dio versions add types (e.g. transformTimeout): handled like an unknown failure below.
        break;
    }
    final response = e.response;
    if (response == null) {
      return ApiException(message: 'No connection to the server. Check your internet and try again.', isNetwork: true);
    }
    return ApiException.fromBody(response.statusCode, response.data, response.headers.value('x-request-id'));
  }

  factory ApiException.fromBody(int? status, dynamic body, [String? requestId]) {
    String? message;
    String? code;
    final fields = <String, String>{};
    if (body is Map) {
      message = body['message']?.toString();
      final errors = body['errors'];
      if (errors is List && errors.isNotEmpty) {
        for (final err in errors) {
          if (err is Map) {
            code ??= err['code']?.toString();
            final field = err['field'] ?? err['loc'];
            final msg = err['message']?.toString() ?? err['msg']?.toString();
            if (field != null && msg != null) {
              final name = field is List ? field.where((p) => p != 'body').join('.') : field.toString();
              fields[name] = msg;
            }
          }
        }
      }
      final detail = body['detail'];
      if (message == null || message.isEmpty || message == 'Success') {
        if (detail is String) {
          message = detail;
        } else if (detail is List && detail.isNotEmpty && detail.first is Map) {
          message = (detail.first as Map)['msg']?.toString();
        }
      }
      final meta = body['meta'];
      if (meta is Map) requestId ??= meta['request_id']?.toString();
    } else if (body is String && body.isNotEmpty && body.length < 300) {
      message = body;
    }
    return ApiException(
      message: (message == null || message.isEmpty) ? _defaultFor(status) : message,
      statusCode: status,
      code: code,
      requestId: requestId,
      fieldErrors: fields,
    );
  }

  static String _defaultFor(int? status) {
    switch (status) {
      case 400:
        return 'The request could not be processed.';
      case 401:
        return 'Your session has ended. Please sign in again.';
      case 403:
        return 'You do not have permission to do this.';
      case 404:
        return 'Not found.';
      case 409:
        return 'This record was changed by someone else. Refresh and try again.';
      case 422:
        return 'Please check the highlighted fields.';
      case 429:
        return 'Too many attempts. Please wait a moment and try again.';
      case 503:
        return 'The server is temporarily unavailable. Please try again shortly.';
      default:
        return 'Something went wrong. Please try again.';
    }
  }

  @override
  String toString() => 'ApiException($statusCode, $code): $message';
}
