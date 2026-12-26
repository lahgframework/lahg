/// Request-scoped context: one object per request, shared by middleware and
/// handlers.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:lahg_compiler/lahg_compiler.dart' show LahgException;
import 'package:lahg_core/lahg_core.dart' show LogLevel;

import 'access.dart';
import 'errors.dart';
import 'log.dart';
import 'request.dart';
import 'routing/route.dart';
import 'security.dart' show csrfField, randomToken;
import 'session.dart';

import 'package:lahg_validation/lahg_validation.dart';

final Expando<LahgContext> _contexts = Expando<LahgContext>('lahg.context');

/// Access to the [LahgContext] of a request.
extension LahgRequestContext on HttpRequest {
  /// This request's context — the same object everywhere the request goes,
  /// and never shared with another request.
  ///
  /// ```dart
  /// lahg.use((request, next) async {
  ///   request.context.state['tenant'] = await tenantOf(request);
  ///   await next();
  /// });
  /// lahg.get('/me', handler: (request, params) =>
  ///     JsonResult(request.context.state['tenant']));
  /// ```
  LahgContext get context => _contexts[this] ??= LahgContext._(this);
}

/// Typed view of one request plus the state attached to it while it travels
/// through the pipeline.
class LahgContext {
  LahgContext._(this.request);

  /// The context of the request being answered by the calling code, or `null`
  /// outside of one. For code that is not handed the request, above all the
  /// page data provider:
  ///
  /// ```dart
  /// data: (page, params, query) async {
  ///   final user = LahgContext.current?.principal;
  ///   return {'notes': user == null ? const [] : await notesOf(user.id)};
  /// }
  /// ```
  static LahgContext? get current => Zone.current[_zoneKey] as LahgContext?;

  static final Object _zoneKey = Object();

  /// Runs [work] with [current] set to this context, then whatever was
  /// registered with [onDone]. Called by the server.
  Future<void> run(Future<void> Function() work, {ServerLog? log}) =>
      runZoned(() async {
        try {
          await work();
        } finally {
          while (_cleanups.isNotEmpty) {
            try {
              await _cleanups.removeLast()();
            } catch (error, stackTrace) {
              ServerLog.current.add(
                LogLevel.error,
                'Lahg: cleanup of request $id failed: $error',
                request: this,
                error: error,
                stackTrace: stackTrace,
              );
            }
          }
        }
      }, zoneValues: {_zoneKey: this, ServerLog: ?log});

  final List<FutureOr<void> Function()> _cleanups = [];

  /// Runs [cleanup] once the response was sent, or failed; the last one
  /// registered runs first.
  void onDone(FutureOr<void> Function() cleanup) => _cleanups.add(cleanup);

  /// Random identifier of this request, sent as `X-Request-Id` and written
  /// next to every logged error, so a user's report leads to its log entry.
  final String id = randomToken(12);

  /// The underlying request.
  final HttpRequest request;

  /// Method routing matches (see [LahgRequest.effectiveMethod]).
  String get method => request.effectiveMethod;

  Uri get uri => request.uri;

  /// Decoded, normalized path — what routing matches.
  String get path => request.normalizedPath;

  /// Query string (see [LahgRequest.query]).
  Map<String, String> get query => request.query;

  /// Query string with repeated keys kept.
  Map<String, List<String>> get queryAll => request.queryAll;

  HttpHeaders get headers => request.headers;

  ContentType? get contentType => request.headers.contentType;

  /// The authenticated caller, `null` when anonymous. Set by the server only:
  /// by the session, or by `authenticate` middleware.
  Principal? principal;

  /// The browser session. Throws a [StateError] unless `lahg.useSessions` is
  /// installed.
  Session get session =>
      _session ??
      (throw StateError('sessions are not enabled: call lahg.useSessions()'));
  Session? _session;

  /// The session, `null` when sessions are not enabled.
  Session? get sessionOrNull => _session;

  /// Attaches the session. Called by the session middleware.
  void attachSession(Session session) => _session = session;

  /// Refuses the request unless [allowed] — the check on one particular
  /// resource, once it is loaded:
  ///
  /// ```dart
  /// final note = await notes.find(id);
  /// context.ensure(note != null && note.owner == context.principal?.id,
  ///     hide: true);
  /// ```
  ///
  /// Throws `401` for an anonymous caller and `403` otherwise, or always
  /// `404` with [hide], which does not reveal that the resource exists.
  void ensure(bool allowed, {bool hide = false}) {
    if (allowed) return;
    if (hide) throw ApiException.notFound();
    if (principal == null) throw ApiException.unauthenticated();
    throw ApiException.forbidden();
  }

  /// The application service of type [T] registered with `lahg.provide`.
  T read<T extends Object>() =>
      (_services ??
      (throw LahgException('no services outside of Lahg.serve')))<T>();
  T Function<T extends Object>()? _services;

  /// Connects [read]. Called by the server.
  void attachServices(T Function<T extends Object>() services) =>
      _services = services;

  /// Whether the server gave up on this request: it is shutting down and the
  /// grace period is over, or the answer took longer than the configured
  /// `responseTimeout`. Long-running work should check it and stop.
  ///
  /// A client that disconnects is not noticed; dart:io only reports that when
  /// the response is written.
  bool get isCancelled => _cancelled.isCompleted;

  /// Completes when [isCancelled] becomes true.
  Future<void> get cancelled => _cancelled.future;
  final Completer<void> _cancelled = Completer<void>();

  /// Cancels the request. Called by the server.
  void cancel() {
    if (!_cancelled.isCompleted) _cancelled.complete();
  }

  /// User attached by the auth middleware, if any.
  Map<String, Object?>? get user => request.user;

  /// The matched route — `null` in global middleware before `next()`, and for
  /// file-based pages and static assets.
  Route? get route => _route;
  Route? _route;

  /// Dynamic segments of [route]; empty until one matched.
  Map<String, String> get params => _params;
  Map<String, String> _params = const {};

  /// Values middleware and handlers share for this request only.
  final Map<String, Object?> state = <String, Object?>{};

  /// Records the routing decision. Called by the server.
  void matched(RouteMatch match) {
    _route = match.route;
    _params = Map<String, String>.unmodifiable(match.params);
  }

  /// Body decoded by its content type (see [LahgRequest.body]).
  Future<Object?> body({int? maxBytes}) => request.body(maxBytes: maxBytes);

  Future<Uint8List> bytes({int? maxBytes}) => request.bytes(maxBytes: maxBytes);

  Future<String> text({int? maxBytes}) => request.text(maxBytes: maxBytes);

  Future<Object?> json({int? maxBytes}) => request.json(maxBytes: maxBytes);

  Future<Map<String, String>> form({int? maxBytes}) =>
      request.form(maxBytes: maxBytes);

  /// The JSON or form body, checked by [validator].
  ///
  /// Answers `415` for any other content type, `400` for malformed JSON,
  /// `413` when too large and `422` when a value is not valid. Values of a
  /// form are text, so numbers and booleans are read from it.
  Future<T> validBody<T>(Validator<T> validator, {int? maxBytes}) async {
    final mime = contentType?.mimeType ?? '';
    final isForm = mime == 'application/x-www-form-urlencoded';
    if (!isForm && mime != 'application/json' && !mime.endsWith('+json')) {
      throw ApiException(
        status: HttpStatus.unsupportedMediaType,
        code: 'unsupported_media_type',
        message: 'send the body as application/json',
      );
    }
    if (!isForm) {
      return _valid(validator, await json(maxBytes: maxBytes));
    }
    final fields = {...await form(maxBytes: maxBytes)}
      ..remove(csrfField)
      ..remove('_method');
    return _valid(validator, fields, fromText: true);
  }

  static Future<T> _valid<T>(
    Validator<T> validator,
    Object? value, {
    bool fromText = false,
  }) async {
    final result = await validator.validateAsync(value, fromText: fromText);
    if (!result.isValid) throw ApiException.validation(result.errors);
    return result.value;
  }

  /// The query string, checked by [validator]; see [validBody].
  T validQuery<T>(Validator<T> validator) {
    final result = validator.validate(query, fromText: true);
    if (!result.isValid) throw ApiException.validation(result.errors);
    return result.value;
  }

  /// The route parameters, checked by [validator]. A value that does not fit
  /// names nothing that exists, hence `404` rather than `422`.
  T validParams<T>(Validator<T> validator) {
    final result = validator.validate(params, fromText: true);
    if (!result.isValid) throw ApiException.notFound();
    return result.value;
  }

  /// Answers the request with [result] — how a middleware short-circuits with
  /// the same typed results handlers return:
  ///
  /// ```dart
  /// if (!allowed) {
  ///   return request.context.send(const JsonResult({'ok': false}, status: 403));
  /// }
  /// ```
  Future<void> send(RouteResult result) => result.write(request);
}
