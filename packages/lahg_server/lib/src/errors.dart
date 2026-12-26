/// Typed failures that `lahg_server` maps to a status code instead of the
/// blanket `500 Internal Server Error`.
///
/// * [NotFoundException] — the page or resource behind a route is gone → `404`.
/// * [ApiException] — a handler's deliberate failure → its own status plus a
///   JSON error envelope.
/// * `ValidationException` — input that is not valid → `422`, field by field.
/// * `DatabaseException` — `409` for a value that conflicts with stored data,
///   otherwise `503` or `500`, always without the database's own words.
library;

import 'dart:io';

import 'package:lahg_compiler/lahg_compiler.dart' show LahgException;
import 'package:lahg_database/lahg_database.dart';
import 'package:lahg_validation/lahg_validation.dart' show ValidationException;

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
    this.headers = const {},
  });

  /// `422 validation_error`: [fields] maps a field path to its problem.
  ApiException.validation(Map<String, String> fields)
    : this(
        status: HttpStatus.unprocessableEntity,
        code: 'validation_error',
        message: 'Some values are not valid',
        details: {'fields': fields},
      );

  /// `401 authentication_required`.
  ApiException.unauthenticated([String message = 'Authentication required'])
    : this(
        status: HttpStatus.unauthorized,
        code: 'authentication_required',
        message: message,
      );

  /// `403 permission_denied`.
  ApiException.forbidden([String message = 'You are not allowed to do this'])
    : this(
        status: HttpStatus.forbidden,
        code: 'permission_denied',
        message: message,
      );

  /// `404 not_found`. Also the right answer when even the existence of
  /// something must not be revealed.
  ApiException.notFound([String message = 'Not found'])
    : this(status: HttpStatus.notFound, code: 'not_found', message: message);

  /// `409 conflict`.
  ApiException.conflict([String message = 'Conflicts with existing data'])
    : this(status: HttpStatus.conflict, code: 'conflict', message: message);

  /// `429 rate_limited`, with `Retry-After`.
  ApiException.rateLimited({Duration retryAfter = const Duration(minutes: 1)})
    : this(
        status: HttpStatus.tooManyRequests,
        code: 'rate_limited',
        message: 'Too many requests, try again later',
        headers: {
          'Retry-After': '${(retryAfter.inMilliseconds / 1000).ceil()}',
        },
      );

  /// What a client may learn about [error], whatever it is.
  factory ApiException.from(Object error) => switch (error) {
    ApiException() => error,
    NotFoundException() => ApiException.notFound(),
    ValidationException(:final errors) => ApiException.validation(errors),
    DatabaseException(
      kind: DatabaseErrorKind.uniqueViolation ||
          DatabaseErrorKind.foreignKeyViolation,
    ) =>
      ApiException.conflict(),
    DatabaseException(:final kind) => ApiException(
      status: switch (kind) {
        DatabaseErrorKind.connection ||
        DatabaseErrorKind.timeout ||
        DatabaseErrorKind.conflict => HttpStatus.serviceUnavailable,
        _ => HttpStatus.internalServerError,
      },
      code: 'database_error',
      message: 'The request could not be completed',
    ),
    _ => ApiException(
      status: HttpStatus.internalServerError,
      code: 'internal_error',
      message: 'Internal Server Error',
    ),
  };

  /// HTTP status sent with the envelope (400, 401, 403, 404, 409, 422, ...).
  final int status;

  /// Stable machine-readable identifier (`invalid_json`, `not_found`, ...).
  final String code;

  /// Human-readable description — safe to show to the client.
  final String message;

  /// Extra structured context (field errors, hints); omitted when `null`.
  final Object? details;

  /// Extra response headers.
  final Map<String, String> headers;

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
int statusOf(Object error) => ApiException.from(error).status;
