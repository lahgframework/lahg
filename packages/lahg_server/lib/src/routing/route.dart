/// Route model for `lahg_server`.
///
/// Routes are objects with one shared base class:
///
/// ```dart
/// final routes = RouteTable(host: lahg)
///   ..get('/', file: 'views/index.lah')           // renders a page file
///   ..get('/tulisan/:slug', file: 'views/post.lah')  // dynamic segment
///   ..post('/masuk', handler: aksiMasuk)          // hand-written handler
///   ..redirect('/post/:slug', to: '/tulisan/:slug') // 302 with param reuse
///   ..group('/admin', (a) => a..get('/', file: 'views/admin/home.lah'));
/// ```
///
/// Resolution order in [RouteTable.resolve]:
///
/// 1. routes registered in code (highest priority),
/// 2. routes declared inside a page file (`export const route = '/x'`),
/// 3. file-based fallback (handled by `Lahg`, not by the table).
///
/// A higher layer always wins for a method it answers, however specific the
/// lower one is. Within a layer the most specific pattern wins, compared
/// segment by segment (static > `:param` > `*rest`). Two patterns of one layer
/// that could not be told apart are refused when they are registered.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:lahg_compiler/lahg_compiler.dart' show LahgException;

import '../cache_policy.dart';
import '../delivery.dart';
import '../errors.dart';
import '../host.dart';
import '../middleware.dart';
import '../page_styles.dart';
import '../request.dart';
import '../security.dart';

// ---------------------------------------------------------------------------
// Results
// ---------------------------------------------------------------------------

/// What a [RouteHandler] hands back to the framework.
///
/// Returning `null` means the handler already wrote the response itself.
abstract class RouteResult {
  const RouteResult();

  /// Writes status, headers and body to [request]'s response. The response is
  /// closed by the server, never by a result.
  Future<void> write(HttpRequest request);
}

/// Writes a complete response: [body] is already encoded, so nothing can fail
/// halfway. See [sendBody] for how it travels.
Future<void> _send(
  HttpRequest request, {
  required int status,
  required ContentType type,
  required List<int> body,
  required Map<String, String> headers,
  List<int>? identity,
}) {
  final response = request.response;
  response.statusCode = status;
  response.headers.contentType = type;
  headers.forEach(response.headers.set);
  return sendBody(request, body, identity: identity);
}

/// A rendered HTML document.
class HtmlResult extends RouteResult {
  const HtmlResult(
    this.body, {
    this.status = HttpStatus.ok,
    this.headers = const {},
  });

  final String body;
  final int status;

  /// Extra response headers.
  final Map<String, String> headers;

  @override
  Future<void> write(HttpRequest request) async {
    final page = LahgHost.current?.document(request, body) ?? body;
    final identity = PageStyles.identityOf(request, page);
    return _send(
      request,
      status: status,
      type: ContentType.html,
      body: utf8.encode(page),
      headers: headers,
      identity: identity == null ? null : utf8.encode(identity),
    );
  }
}

/// Plain text (or any [mime] type) — used for health checks, feeds, APIs.
///
/// Encoded with the charset [mime] names; UTF-8 when it names none.
class TextResult extends RouteResult {
  const TextResult(
    this.body, {
    this.status = HttpStatus.ok,
    this.mime = 'text/plain; charset=utf-8',
    this.headers = const {},
  });

  final String body;
  final int status;
  final String mime;

  /// Extra response headers.
  final Map<String, String> headers;

  @override
  Future<void> write(HttpRequest request) async {
    var type = ContentType.parse(mime);
    final charset = type.charset;
    final encoding = charset == null ? utf8 : Encoding.getByName(charset);
    if (encoding == null) {
      throw ArgumentError.value(mime, 'mime', 'unsupported charset');
    }
    if (charset == null && type.primaryType == 'text') {
      // Without it a browser would guess the encoding.
      type = ContentType(
        type.primaryType,
        type.subType,
        parameters: type.parameters,
        charset: 'utf-8',
      );
    }
    await _send(
      request,
      status: status,
      type: type,
      body: encoding.encode(body),
      headers: headers,
    );
  }
}

/// A JSON payload, encoded with [jsonEncode].
class JsonResult extends RouteResult {
  const JsonResult(
    this.value, {
    this.status = HttpStatus.ok,
    this.headers = const {},
  });

  final Object? value;
  final int status;

  /// Extra response headers.
  final Map<String, String> headers;

  @override
  Future<void> write(HttpRequest request) async => _send(
    request,
    status: status,
    type: ContentType.json,
    body: utf8.encode(jsonEncode(value)),
    headers: headers,
  );
}

/// Raw bytes: generated images, archives, exports.
class BytesResult extends RouteResult {
  const BytesResult(
    this.bytes, {
    this.status = HttpStatus.ok,
    this.mime = 'application/octet-stream',
    this.headers = const {},
  });

  final List<int> bytes;
  final int status;
  final String mime;

  /// Extra response headers.
  final Map<String, String> headers;

  @override
  Future<void> write(HttpRequest request) async => _send(
    request,
    status: status,
    type: ContentType.parse(mime),
    body: bytes,
    headers: headers,
  );
}

/// A response without a body — `204 No Content` by default.
class EmptyResult extends RouteResult {
  const EmptyResult({
    this.status = HttpStatus.noContent,
    this.headers = const {},
  });

  final int status;

  /// Extra response headers.
  final Map<String, String> headers;

  @override
  Future<void> write(HttpRequest request) async {
    final response = request.response;
    response.statusCode = status;
    response.headers.removeAll(HttpHeaders.contentTypeHeader);
    headers.forEach(response.headers.set);
    // A 204 must not carry Content-Length; everything else says "0".
    if (status != HttpStatus.noContent) response.headers.contentLength = 0;
    Delivery.announce(request);
  }
}

/// A body produced piece by piece, never held in memory as a whole.
///
/// Sent chunked unless [contentLength] is given; text without it is
/// compressed on the way, each piece readable as it arrives. An error in
/// [stream] after
/// the first byte drops the connection, so the client sees a failed transfer
/// rather than a truncated body that looks complete.
class StreamResult extends RouteResult {
  const StreamResult(
    this.stream, {
    this.status = HttpStatus.ok,
    this.mime = 'application/octet-stream',
    this.contentLength,
    this.headers = const {},
  });

  final Stream<List<int>> stream;
  final int status;
  final String mime;

  /// Exact body size, when it is known in advance.
  final int? contentLength;

  /// Extra response headers.
  final Map<String, String> headers;

  @override
  Future<void> write(HttpRequest request) async {
    final response = request.response;
    response.statusCode = status;
    response.headers.contentType = ContentType.parse(mime);
    headers.forEach(response.headers.set);
    response.headers.contentLength = contentLength ?? -1;
    CachePolicy.apply(request);
    Delivery.announce(request);
    final compress =
        contentLength == null && Delivery.of(request).compresses(request);
    if (compress) {
      response.headers.set(HttpHeaders.contentEncodingHeader, 'gzip');
    }
    if (request.method == 'HEAD') {
      // Never read, but whatever feeds it must still be released.
      await stream.listen(null).cancel();
      return;
    }
    // Otherwise a small piece waits until 8 KiB are together.
    response.bufferOutput = false;
    await response.addStream(compress ? gzipStream(stream) : stream);
  }
}

/// A redirect to [location].
///
/// Only addresses on this site are allowed (see [isLocalRedirect]); pass
/// `allowExternal: true` for a full `http(s)` URL that does **not** come from
/// the client. Anything else answers `400 unsafe_redirect`, so a hostile
/// `?next=//evil.example` goes nowhere.
class RedirectResult extends RouteResult {
  const RedirectResult(
    this.location, {
    this.status = HttpStatus.found,
    this.allowExternal = false,
  });

  final String location;
  final int status;

  /// Whether [location] may point to another site.
  final bool allowExternal;

  @override
  Future<void> write(HttpRequest request) async {
    if (!redirectStatuses.contains(status)) {
      throw ArgumentError.value(status, 'status', 'not a redirect status');
    }
    if (!isLocalRedirect(location) &&
        !(allowExternal && isExternalRedirect(location))) {
      throw ApiException(
        code: 'unsafe_redirect',
        message: 'redirect target is not allowed',
      );
    }
    final response = request.response;
    response.statusCode = status;
    response.headers.removeAll(HttpHeaders.contentTypeHeader);
    // Through Uri, so characters a header cannot carry are percent-encoded.
    response.headers.set(
      HttpHeaders.locationHeader,
      Uri.parse(location).toString(),
    );
    response.headers.contentLength = 0;
    Delivery.announce(request);
  }
}

/// The handler wrote the response itself — nothing left to do.
class WrittenResult extends RouteResult {
  const WrittenResult();

  @override
  Future<void> write(HttpRequest request) async {}
}

/// Signature of a hand-written route handler.
///
/// Returns a [RouteResult] for the framework to write, or `null` when the
/// handler already wrote to `request.response`.
typedef RouteHandler = FutureOr<RouteResult?> Function(
  HttpRequest request,
  Map<String, String> params,
);

// ---------------------------------------------------------------------------
// Matching
// ---------------------------------------------------------------------------

/// A route that matched, together with its dynamic parameters.
class RouteMatch {
  const RouteMatch(this.route, this.params);

  final Route route;
  final Map<String, String> params;
}

/// Outcome of [RouteTable.resolve]: either a [match], a method mismatch
/// (with the [allowed] methods for a `405`), or nothing at all (`404`).
class RouteResolution {
  const RouteResolution({this.match, this.allowed = const {}});

  final RouteMatch? match;
  final Set<String> allowed;

  bool get isMatch => match != null;
}

// ---------------------------------------------------------------------------
// Host
// ---------------------------------------------------------------------------

/// Services a route needs to execute, implemented by `Lahg`.
abstract class RouteHost {
  /// Renders the page file at [file] (relative to the root) with the route
  /// [params] and the request's [query] as props of the default export.
  String renderPage(
    String file,
    Map<String, String> params,
    Map<String, String> query,
  );
}

/// A [RouteHost] that can render asynchronously.
///
/// Implemented by `Lahg`: its data provider may return a [Future] and pages
/// may read async globals, neither of which the synchronous [RouteHost]
/// signature can express. [PageRoute] prefers this interface whenever the
/// host implements it, so served pages always take the async pipeline;
/// [RouteHost.renderPage] stays for direct, synchronous callers.
abstract class AsyncRouteHost implements RouteHost {
  /// Asynchronous counterpart of [RouteHost.renderPage].
  Future<String> renderPageAsync(
    String file,
    Map<String, String> params,
    Map<String, String> query,
  );
}

/// A [RouteHost] that answers a page request itself, which lets it send the
/// page in pieces.
abstract class PageHost implements RouteHost {
  /// Renders the page [file] and writes it as the answer to [request].
  Future<void> writePage(
    HttpRequest request,
    String file,
    Map<String, String> params,
  );
}

// ---------------------------------------------------------------------------
// Route
// ---------------------------------------------------------------------------

/// One entry of the route table: a URL pattern plus how to answer it.
abstract class Route {
  Route(String pattern) : this._(normalizePattern(pattern));

  Route._(this.pattern) : segments = _split(pattern), score = _score(pattern);

  /// URL pattern, e.g. `/tulisan/:slug` or `/admin/*rest`.
  final String pattern;

  /// Pattern split into segments (`['tulisan', ':slug']`).
  final List<String> segments;

  /// Specificity used to rank overlapping matches.
  final List<int> score;

  /// Middleware run around this route only, group middleware first.
  List<LahgMiddleware> get middleware => List.unmodifiable(_middleware);
  List<LahgMiddleware> _middleware = const [];

  /// Free-form data attached at registration, readable by middleware through
  /// `request.context.route` (`{'role': 'admin'}`, `{'name': 'home'}`, ...).
  Map<String, Object?> get metadata => _metadata;
  Map<String, Object?> _metadata = const {};

  /// Page file that declared this route, `null` for one registered in code.
  String? declaredIn;

  /// HTTP methods this route answers.
  Set<String> get methods;

  /// The same route with [prefix] prepended — used by [RouteTable.group].
  Route withPrefix(String prefix);

  /// Fills [params] from the dynamic segments of [path]; `false` if it
  /// does not match.
  bool matchPath(String path, Map<String, String> params);

  /// Answers the request (the response is closed by the server).
  Future<void> handle(HttpRequest request, Map<String, String> params);
}

/// How a route is named in error messages.
String _describe(Route route) {
  final source = route.declaredIn;
  return '"${route.pattern}"${source == null ? '' : ' (declared in $source)'}';
}

/// Renders a page file (`.lah`).
class PageRoute extends Route {
  PageRoute(super.pattern, {required this.file, required this.host});

  /// Page file relative to the root, e.g. `views/post.lah`.
  final String file;
  final RouteHost host;

  @override
  Set<String> get methods => const {'GET', 'HEAD'};

  @override
  Route withPrefix(String prefix) =>
      PageRoute(joinPattern(prefix, pattern), file: file, host: host);

  @override
  bool matchPath(String path, Map<String, String> params) =>
      matchSegments(path, segments, params);

  @override
  Future<void> handle(HttpRequest request, Map<String, String> params) async {
    final host = this.host;
    if (host is PageHost) return host.writePage(request, file, params);
    final query = request.query;
    final html = host is AsyncRouteHost
        ? await host.renderPageAsync(file, params, query)
        : host.renderPage(file, params, query);
    await HtmlResult(html).write(request);
  }
}

/// A hand-written handler: APIs, form actions, webhooks.
class HandlerRoute extends Route {
  HandlerRoute(
    super.pattern, {
    required this.handler,
    this.routeMethods = const {'GET', 'HEAD'},
  });

  final RouteHandler handler;
  final Set<String> routeMethods;

  @override
  Set<String> get methods => routeMethods;

  @override
  Route withPrefix(String prefix) => HandlerRoute(
    joinPattern(prefix, pattern),
    handler: handler,
    routeMethods: routeMethods,
  );

  @override
  bool matchPath(String path, Map<String, String> params) =>
      matchSegments(path, segments, params);

  @override
  Future<void> handle(HttpRequest request, Map<String, String> params) async {
    final result = await handler(request, params);
    if (result != null) await result.write(request);
  }
}

/// Sends a redirect, reusing the matched `:param` values in [to].
class RedirectRoute extends Route {
  RedirectRoute(
    super.pattern, {
    required this.to,
    this.status = HttpStatus.found,
    this.allowExternal = false,
  }) {
    if (!redirectStatuses.contains(status)) {
      throw LahgException(
        'redirect $pattern: $status is not a redirect status '
        '(use one of ${redirectStatuses.join(', ')})',
      );
    }
    if (isLocalRedirect(to)) return;
    if (!isExternalRedirect(to)) {
      throw LahgException('redirect $pattern: invalid target "$to"');
    }
    if (!allowExternal) {
      throw LahgException(
        'redirect $pattern: "$to" leaves this site; '
        'pass allowExternal: true if that is intended',
      );
    }
    if (_placeholder.hasMatch(Uri.parse(to).authority)) {
      throw LahgException(
        'redirect $pattern: a request may not choose the host of "$to"',
      );
    }
  }

  /// Target location; `:name` placeholders come from the match.
  final String to;
  final int status;

  /// Whether [to] may point to another site.
  final bool allowExternal;

  static final RegExp _placeholder = RegExp(r':([A-Za-z_]\w*)');

  /// Placeholders of [to] that [pattern] does not capture.
  Iterable<String> get _unfilled {
    final captured = {
      for (final segment in segments)
        if (segment.startsWith(':') || segment.startsWith('*'))
          segment.substring(1),
    };
    return _placeholder
        .allMatches(to)
        .map((match) => match.group(1)!)
        .where((name) => !captured.contains(name));
  }

  @override
  Set<String> get methods => const {'GET', 'HEAD'};

  @override
  Route withPrefix(String prefix) => RedirectRoute(
    joinPattern(prefix, pattern),
    to: to,
    status: status,
    allowExternal: allowExternal,
  );

  @override
  bool matchPath(String path, Map<String, String> params) =>
      matchSegments(path, segments, params);

  @override
  Future<void> handle(HttpRequest request, Map<String, String> params) async {
    // Encoded per segment: a value can fill a segment, never add a host, a
    // query or a header line. Only `*rest` keeps its slashes.
    final location = to.replaceAllMapped(_placeholder, (match) {
      final value = params[match.group(1)!];
      if (value == null) return match.group(0)!;
      return value.split('/').map(Uri.encodeComponent).join('/');
    });
    await RedirectResult(
      location,
      status: status,
      allowExternal: allowExternal,
    ).write(request);
  }
}

// ---------------------------------------------------------------------------
// Table
// ---------------------------------------------------------------------------

/// The route table: explicit routes registered in code plus the routes
/// declared inside page files.
///
/// [resolve] only ranks what is registered here; the file-based fallback
/// lives in `Lahg`, which consults it after the table found nothing.
class RouteTable {
  RouteTable({required this.host});

  /// Page rendering service (implemented by `Lahg`).
  final RouteHost host;

  final List<Route> _explicit = <Route>[];
  final List<Route> _declared = <Route>[];

  /// Routes registered in code, in declaration order.
  List<Route> get explicit => List.unmodifiable(_explicit);

  /// Routes declared inside page files (`export const route = '...'`).
  List<Route> get declared => List.unmodifiable(_declared);

  /// Every pattern known to the table, sorted.
  List<String> get patterns {
    final seen = <String>{};
    for (final route in _explicit) {
      seen.add(route.pattern);
    }
    for (final route in _declared) {
      seen.add(route.pattern);
    }
    return seen.toList()..sort();
  }

  // -- registration ---------------------------------------------------------

  /// Registers a page route: [file] is relative to the root
  /// (`views/post.lah`), rendered with `params`/`query` props.
  ///
  /// Give it a [handler] instead for a hand-written GET endpoint. Either way
  /// it answers `HEAD` too.
  ///
  /// Like every registration method it takes [middleware] run around this
  /// route only, and [metadata] middleware can read (see [Route.metadata]).
  RouteTable get(
    String pattern, {
    String? file,
    RouteHandler? handler,
    List<LahgMiddleware> middleware = const [],
    Map<String, Object?> metadata = const {},
  }) => _registerPattern(
    pattern,
    file: file,
    handler: handler,
    methods: const {'GET', 'HEAD'},
    middleware: middleware,
    metadata: metadata,
  );

  /// Registers [handler] for exactly [methods] — the general form behind
  /// [post], [put] and the others.
  RouteTable route(
    String pattern, {
    required Set<String> methods,
    required RouteHandler? handler,
    List<LahgMiddleware> middleware = const [],
    Map<String, Object?> metadata = const {},
  }) => _registerPattern(
    pattern,
    file: null,
    handler: handler,
    methods: methods,
    middleware: middleware,
    metadata: metadata,
  );

  /// A hand-written handler; give it `methods` other than GET/HEAD when it
  /// answers POST/PUT/DELETE.
  RouteTable post(
    String pattern, {
    RouteHandler? handler,
    Set<String>? methods,
    List<LahgMiddleware> middleware = const [],
    Map<String, Object?> metadata = const {},
  }) => route(
    pattern,
    methods: methods ?? const {'POST'},
    handler: handler,
    middleware: middleware,
    metadata: metadata,
  );

  RouteTable put(
    String pattern, {
    RouteHandler? handler,
    List<LahgMiddleware> middleware = const [],
    Map<String, Object?> metadata = const {},
  }) => route(
    pattern,
    methods: const {'PUT'},
    handler: handler,
    middleware: middleware,
    metadata: metadata,
  );

  RouteTable patch(
    String pattern, {
    RouteHandler? handler,
    List<LahgMiddleware> middleware = const [],
    Map<String, Object?> metadata = const {},
  }) => route(
    pattern,
    methods: const {'PATCH'},
    handler: handler,
    middleware: middleware,
    metadata: metadata,
  );

  RouteTable delete(
    String pattern, {
    RouteHandler? handler,
    List<LahgMiddleware> middleware = const [],
    Map<String, Object?> metadata = const {},
  }) => route(
    pattern,
    methods: const {'DELETE'},
    handler: handler,
    middleware: middleware,
    metadata: metadata,
  );

  /// Replaces the automatic `OPTIONS` answer (`204` plus `Allow`) of a path.
  RouteTable options(
    String pattern, {
    RouteHandler? handler,
    List<LahgMiddleware> middleware = const [],
    Map<String, Object?> metadata = const {},
  }) => route(
    pattern,
    methods: const {'OPTIONS'},
    handler: handler,
    middleware: middleware,
    metadata: metadata,
  );

  /// A handler for every method except `OPTIONS`, which stays automatic.
  RouteTable any(
    String pattern, {
    RouteHandler? handler,
    List<LahgMiddleware> middleware = const [],
    Map<String, Object?> metadata = const {},
  }) => route(
    pattern,
    methods: const {'GET', 'HEAD', 'POST', 'PUT', 'DELETE', 'PATCH'},
    handler: handler,
    middleware: middleware,
    metadata: metadata,
  );

  /// Registers a redirect; `:param` placeholders in [to] are filled at match
  /// time and must exist in [pattern].
  ///
  /// [to] must stay on this site unless [allowExternal] is set.
  RouteTable redirect(
    String pattern, {
    required String to,
    int status = HttpStatus.found,
    bool allowExternal = false,
  }) {
    _register(
      RedirectRoute(
        pattern,
        to: to,
        status: status,
        allowExternal: allowExternal,
      ),
    );
    return this;
  }

  /// Registers several routes under a shared [prefix]:
  ///
  /// ```dart
  /// ..group('/admin', (a) => a..get('/dashboard', file: 'views/admin/home.lah'))
  /// ```
  ///
  /// Groups nest: a group registered inside another group receives both
  /// prefixes — `admin.group('/api', ...)` produces `/admin/api/x`, never
  /// `/api/x`.
  ///
  /// [middleware] — and whatever the group adds with [RouteGroup.use] — runs
  /// around every route registered **inside the group**. It is attached to
  /// those routes, not to the URL prefix: a page file that happens to live at
  /// `views/admin/x.lah` is not covered; guard it with `Lahg.use`.
  RouteTable group(
    String prefix,
    void Function(RouteGroup routes) build, {
    List<LahgMiddleware> middleware = const [],
  }) {
    final group = RouteGroup(host: host, prefix: prefix);
    group._shared.addAll(middleware);
    build(group);
    // Register through `_register` instead of copying the list: a nested
    // group's routes still lack *this* table's prefix, and only `_register`
    // applies it (RouteGroup._register).
    for (final route in group._explicit) {
      route._middleware = [...group._shared, ...route._middleware];
      _register(route);
    }
    return this;
  }

  /// Registers an already-built route (used for declared routes).
  void add(Route route) => _register(route);

  /// Replaces every declared route in one go (used when page files are
  /// re-scanned for `export const route`).
  ///
  /// Throws a [LahgException] — leaving the table as it was — when a pattern
  /// is invalid or two of [routes] conflict. A declared route that an
  /// explicit one overrides is not a conflict: that is the priority rule.
  void replaceDeclared(List<Route> routes) {
    final accepted = <Route>[];
    for (final route in routes) {
      _checkPattern(route);
      _checkConflict(route, accepted);
      accepted.add(route);
    }
    _declared
      ..clear()
      ..addAll(accepted);
  }

  /// Drops all declared routes.
  void clearDeclared() => _declared.clear();

  RouteTable _registerPattern(
    String pattern, {
    required String? file,
    required RouteHandler? handler,
    required Set<String> methods,
    required List<LahgMiddleware> middleware,
    required Map<String, Object?> metadata,
  }) {
    if ((file == null) == (handler == null)) {
      throw ArgumentError('route $pattern needs exactly one of: file, handler');
    }
    final route = file != null
        ? PageRoute(pattern, file: file, host: host)
        : HandlerRoute(pattern, handler: handler!, routeMethods: methods);
    route._middleware = List.of(middleware);
    route._metadata = Map.unmodifiable(metadata);
    _register(route);
    return this;
  }

  void _register(Route route) {
    _checkPattern(route);
    _checkConflict(route, _explicit);
    if (route is RedirectRoute) {
      final unfilled = route._unfilled;
      if (unfilled.isNotEmpty) {
        throw LahgException(
          'redirect ${_describe(route)}: ":${unfilled.first}" in '
          '"${route.to}" is not a parameter of the pattern',
        );
      }
      if (route.to == route.pattern) {
        throw LahgException('redirect ${_describe(route)} points to itself');
      }
    }
    _explicit.add(route);
  }

  /// Refuses a route that answers the same requests as one in [existing].
  ///
  /// Overlapping patterns are fine as long as one is more specific, and the
  /// same pattern may be registered once per method (`get('/x')` plus
  /// `post('/x')`). What is left is always an accident: resolution would
  /// keep one of the two and silently drop the other.
  static void _checkConflict(Route route, List<Route> existing) {
    final shape = _shape(route);
    for (final other in existing) {
      if (_shape(other) != shape) continue;
      final overlap = other.methods.intersection(route.methods);
      if (overlap.isEmpty) continue;
      final methods = (overlap.toList()..sort()).join(', ');
      if (other.pattern == route.pattern) {
        throw LahgException(
          'duplicate route ${_describe(route)}: $methods already registered'
          '${other.declaredIn == null ? '' : ' by ${other.declaredIn}'}',
        );
      }
      throw LahgException(
        'ambiguous routes ${_describe(other)} and ${_describe(route)}: '
        'they match the same paths for $methods; '
        'keep one or make one more specific',
      );
    }
  }

  /// [route]'s pattern without parameter names: equal shapes match exactly
  /// the same paths.
  static String _shape(Route route) => route.segments
      .map(
        (segment) => segment.startsWith(':')
            ? ':'
            : segment.startsWith('*')
            ? '*'
            : segment,
      )
      .join('/');

  /// Refuses patterns that could never match, or not the way they read.
  static void _checkPattern(Route route) {
    Never refuse(String why) =>
        throw LahgException('invalid route ${_describe(route)}: $why');

    final names = <String>{};
    final segments = route.segments;
    for (var i = 0; i < segments.length; i++) {
      final segment = segments[i];
      if (segment.isEmpty) refuse('empty segment ("//")');
      if (segment == '.' || segment == '..') refuse('"$segment" never matches');
      if (_unusable.hasMatch(segment)) {
        refuse('"$segment" contains "?", "#", "\\" or a control character');
      }
      if (_escape.hasMatch(segment)) {
        refuse('write "$segment" decoded; paths are matched after decoding');
      }
      final dynamic = segment.startsWith(':') || segment.startsWith('*');
      if (!dynamic) continue;
      if (segment.startsWith('*') && i != segments.length - 1) {
        refuse('"$segment" must be the last segment');
      }
      if (segment == '*') continue;
      final name = segment.substring(1);
      if (!_paramName.hasMatch(name)) {
        refuse('"$segment" is not a valid parameter (letters, digits, "_")');
      }
      if (!names.add(name)) refuse('parameter "$name" appears twice');
    }
  }

  static final RegExp _unusable = RegExp(r'[?#\\\x00-\x1f\x7f]');
  static final RegExp _escape = RegExp('%[0-9A-Fa-f]{2}');
  static final RegExp _paramName = RegExp(r'^[A-Za-z_]\w*$');

  // -- resolution -----------------------------------------------------------

  /// Matches [path] (already normalized) against every registered route:
  /// explicit routes first, declared ones only when none of those answers
  /// [method].
  ///
  /// A route that answers `GET` answers `HEAD` as well.
  RouteResolution resolve(String path, String method) {
    final allowed = <String>{};
    for (final layer in [_explicit, _declared]) {
      final match =
          _bestIn(layer, path, method, allowed) ??
          (method == 'HEAD' ? _bestIn(layer, path, 'GET', allowed) : null);
      if (match != null) return RouteResolution(match: match);
    }
    return RouteResolution(allowed: allowed);
  }

  static RouteMatch? _bestIn(
    List<Route> layer,
    String path,
    String method,
    Set<String> allowed,
  ) {
    RouteMatch? best;
    for (final route in layer) {
      final params = <String, String>{};
      if (!route.matchPath(path, params)) continue;
      allowed.addAll(route.methods);
      if (!route.methods.contains(method)) continue;
      if (best == null || compareScore(route.score, best.route.score) > 0) {
        best = RouteMatch(route, params);
      }
    }
    return best;
  }
}

/// A [RouteTable] that prefixes every route registered inside it.
class RouteGroup extends RouteTable {
  RouteGroup({required super.host, required this.prefix});

  /// Prefix shared by every route of the group (`/admin`).
  final String prefix;

  final List<LahgMiddleware> _shared = <LahgMiddleware>[];

  /// Runs [middleware] around every route of this group, nested groups
  /// included — also those registered before this call.
  void use(LahgMiddleware middleware) => _shared.add(middleware);

  @override
  void _register(Route route) {
    // Every registration inside a group gains the group's prefix — including
    // the routes a nested `group()` hands back (RouteTable.group registers
    // them through this override, so outer prefixes stack instead of being
    // dropped).
    //
    // Only the outermost table sees the full pattern, so the redirect target
    // is checked there and not here.
    final prefixed = route.withPrefix(prefix)
      .._middleware = route._middleware
      .._metadata = route._metadata
      ..declaredIn = route.declaredIn;
    RouteTable._checkPattern(prefixed);
    RouteTable._checkConflict(prefixed, _explicit);
    _explicit.add(prefixed);
  }
}

// ---------------------------------------------------------------------------
// Pattern helpers
// ---------------------------------------------------------------------------

/// Splits a URL pattern or path into segments; `/a/:b` → `['a', ':b']`.
List<String> _split(String value) {
  final normalized = value.startsWith('/') ? value : '/$value';
  final trimmed = normalized.length > 1 && normalized.endsWith('/')
      ? normalized.substring(0, normalized.length - 1)
      : normalized;
  if (trimmed == '/') return const [];
  return trimmed.substring(1).split('/');
}

/// [pattern] with a leading `/` and without a trailing one.
String normalizePattern(String pattern) {
  var result = pattern.trim();
  if (!result.startsWith('/')) result = '/$result';
  if (result.length > 1 && result.endsWith('/')) {
    result = result.substring(0, result.length - 1);
  }
  return result;
}

/// Joins a group [prefix] with a child [pattern]; both are normalized, so
/// `api` + `users` is `/api/users`.
String joinPattern(String prefix, String pattern) {
  final left = normalizePattern(prefix);
  final right = normalizePattern(pattern);
  if (left == '/') return right;
  return right == '/' ? left : '$left$right';
}

/// Scores every segment: static = 3, `:param` = 2, `*rest` = 1.
List<int> _score(String pattern) => [
  for (final segment in _split(pattern))
    segment.startsWith('*')
        ? 1
        : segment.startsWith(':')
        ? 2
        : 3,
];

/// Ranks two scores: positive when [a] is more specific.
int compareScore(List<int> a, List<int> b) {
  final length = a.length < b.length ? a.length : b.length;
  for (var i = 0; i < length; i++) {
    if (a[i] != b[i]) return a[i] - b[i];
  }
  // Two patterns of different length match one path only when the longer one
  // ends in an empty `*rest`: the exact, shorter pattern wins.
  return b.length - a.length;
}

/// Matches [path] against [pattern] segments, filling [params].
bool matchSegments(
  String path,
  List<String> pattern,
  Map<String, String> params,
) {
  final parts = _split(path);
  for (var i = 0; i < pattern.length; i++) {
    final segment = pattern[i];
    if (segment.startsWith('*')) {
      params[segment.substring(1)] = i < parts.length
          ? parts.sublist(i).join('/')
          : '';
      return true;
    }
    if (i >= parts.length) return false;
    if (segment.startsWith(':')) {
      params[segment.substring(1)] = parts[i];
    } else if (segment != parts[i]) {
      return false;
    }
  }
  return parts.length == pattern.length;
}
