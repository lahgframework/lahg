/// Typed failures that `lahg_server` maps to a status code instead of the
/// blanket `500 Internal Server Error`.
///
/// * [NotFoundException] — the page or resource behind a route is gone → `404`.
/// * [ApiException] — a handler's deliberate failure → its own status plus a
///   JSON error envelope.
library;

import 'dart:io';

import 'package:lahg_compiler/lahg_compiler.dart' show LahgException;

/// The requested resource does not exist → `404 Not Found`.
///
/// Thrown by `renderPage`/`renderPageAsync` when the page file behind a route
/// has vanished (deleted after the route was resolved); `Lahg.serve` answers
/// it with the rendered `404.html` — or plain `Not Found` — never a 500.
///
/// It extends `LahgException`, so existing `catch (e) where e is LahgException`
/// handlers keep working.
class NotFoundException extends LahgException {
  NotFoundException([String message = 'Not Found']) : super(message);
}

/// A typed API failure: [status] reaches the client together with a JSON
/// error envelope — `{"error": {"code", "message", "details"}}` — instead of
/// the generic `500 Internal Server Error`.
///
/// ```dart
/// lahg.post('/api/todos/:id', handler: (request, params) async {
///   final id = int.tryParse(params['id'] ?? '');
///   if (id == null) {
///     throw ApiException(
///       status: HttpStatus.badRequest,
///       code: 'invalid_id',
///       message: 'id must be an integer',
///     );
///   }
///   ...
/// });
/// ```
class ApiException implements Exception {
  ApiException({
    this.status = HttpStatus.badRequest,
    required this.code,
    required this.message,
    this.details,
  });

  /// HTTP status sent with the envelope (400, 401, 403, 404, 409, 422, ...).
  final int status;

  /// Stable machine-readable identifier (`invalid_json`, `not_found`, ...).
  final String code;

  /// Human-readable description — safe to show to the client.
  final String message;

  /// Extra structured context (field errors, hints); omitted when `null`.
  final Object? details;

  /// The `error` object of the envelope.
  Map<String, Object?> toJson() => <String, Object?>{
    'code': code,
    'message': message,
    if (details != null) 'details': details,
  };

  @override
  String toString() => 'ApiException($status $code): $message';
}

/// Status [error] is answered with when nothing else handles it.
int statusOf(Object error) => switch (error) {
  ApiException(:final status) => status,
  NotFoundException() => HttpStatus.notFound,
  _ => HttpStatus.internalServerError,
};
