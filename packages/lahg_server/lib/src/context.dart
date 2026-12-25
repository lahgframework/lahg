/// Request-scoped context: one object per request, shared by middleware and
/// handlers.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'request.dart';
import 'routing/route.dart';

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
