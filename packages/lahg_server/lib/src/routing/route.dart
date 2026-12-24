/// Route model for `lahg_server`.
///
/// Routes are objects with one shared base class:
///
/// ```dart
/// final routes = RouteTable(host: lahg)
///   ..get('/', file: 'views/index.html')          // renders a page file
///   ..get('/tulisan/:slug', file: 'views/post.lah')  // dynamic segment
///   ..post('/masuk', handler: aksiMasuk)          // hand-written handler
///   ..redirect('/lama', to: '/tulisan/:slug')     // 302 with param reuse
///   ..group('/admin', (a) => a..get('/', file: 'views/admin/home.lah'));
/// ```
///
/// Resolution order in [RouteTable.resolve]:
///
/// 1. routes registered in code (highest priority),
/// 2. routes declared inside a page file (`export const route = '/x'`),
/// 3. file-based fallback (handled by `Lahg`, not by the table).
///
/// When several routes match the same path, the most specific pattern wins
/// (static segment > `:param` > `*rest`), ties broken by declaration order.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:lahg_compiler/lahg_compiler.dart' show LahgException;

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

/// A rendered HTML document.
class HtmlResult extends RouteResult {
  const HtmlResult(this.body, {this.status = HttpStatus.ok});

  final String body;
  final int status;

  @override
  Future<void> write(HttpRequest request) async {
    final response = request.response;
    response.statusCode = status;
    response.headers.contentType = ContentType.html;
    if (request.method != 'HEAD') response.write(body);
  }
}

/// Plain text (or any [mime] type) — used for health checks, feeds, APIs.
class TextResult extends RouteResult {
  const TextResult(
    this.body, {
    this.status = HttpStatus.ok,
    this.mime = 'text/plain; charset=utf-8',
  });

  final String body;
  final int status;
  final String mime;

  @override
  Future<void> write(HttpRequest request) async {
    final response = request.response;
    response.statusCode = status;
    response.headers.contentType = ContentType.parse(mime);
    if (request.method != 'HEAD') response.write(body);
  }
}

/// A JSON payload, encoded with [jsonEncode].
class JsonResult extends RouteResult {
  const JsonResult(this.value, {this.status = HttpStatus.ok});

  final Object? value;
  final int status;

  @override
  Future<void> write(HttpRequest request) async {
    final response = request.response;
    response.statusCode = status;
    response.headers.contentType = ContentType.json;
    if (request.method != 'HEAD') response.write(jsonEncode(value));
  }
}

/// A redirect; `:param` placeholders in [location] are filled from the match.
class RedirectResult extends RouteResult {
  const RedirectResult(this.location, {this.status = HttpStatus.found});

  final String location;
  final int status;

  @override
  Future<void> write(HttpRequest request) async {
    final response = request.response;
    response.statusCode = status;
    response.headers.set(HttpHeaders.locationHeader, location);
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

// ---------------------------------------------------------------------------
// Route
// ---------------------------------------------------------------------------

/// One entry of the route table: a URL pattern plus how to answer it.
abstract class Route {
  Route(this.pattern) : segments = _split(pattern), score = _score(pattern);

  /// URL pattern, e.g. `/tulisan/:slug` or `/admin/*rest`.
  final String pattern;

  /// Pattern split into segments (`['tulisan', ':slug']`).
  final List<String> segments;

  /// Specificity used to rank overlapping matches.
  final List<int> score;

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

/// Renders a page file (`.lah` through the compiler, `.html` as a skeleton).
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
    final query = request.uri.queryParameters;
    final html = host is AsyncRouteHost
        ? await host.renderPageAsync(file, params, query)
        : host.renderPage(file, params, query);
    final response = request.response;
    response.statusCode = HttpStatus.ok;
    response.headers.contentType = ContentType.html;
    if (request.method != 'HEAD') response.write(html);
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
  });

  /// Target location; `:name` placeholders come from the match.
  final String to;
  final int status;

  @override
  Set<String> get methods => const {'GET', 'HEAD'};

  @override
  Route withPrefix(String prefix) =>
      RedirectRoute(joinPattern(prefix, pattern), to: to, status: status);

  @override
  bool matchPath(String path, Map<String, String> params) =>
      matchSegments(path, segments, params);

  @override
  Future<void> handle(HttpRequest request, Map<String, String> params) async {
    final location = to.replaceAllMapped(
      RegExp(r':(\w+)'),
      (match) => params[match.group(1)!] ?? match.group(0)!,
    );
    await RedirectResult(location, status: status).write(request);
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
  /// Give it a [handler] instead for a hand-written GET endpoint.
  RouteTable get(String pattern, {String? file, RouteHandler? handler}) =>
      _registerPattern(
        pattern,
        file: file,
        handler: handler,
        methods: handler == null ? null : const {'GET', 'HEAD'},
      );

  /// A hand-written handler; give it `methods` other than GET/HEAD when it
  /// answers POST/PUT/DELETE.
  RouteTable post(
    String pattern, {
    RouteHandler? handler,
    Set<String>? methods,
  }) => _registerPattern(
    pattern,
    file: null,
    handler: handler,
    methods: methods ?? const {'POST'},
  );

  RouteTable put(String pattern, {RouteHandler? handler}) => _registerPattern(
    pattern,
    file: null,
    handler: handler,
    methods: const {'PUT'},
  );

  RouteTable delete(String pattern, {RouteHandler? handler}) =>
      _registerPattern(
        pattern,
        file: null,
        handler: handler,
        methods: const {'DELETE'},
      );

  /// A handler for every method.
  RouteTable any(String pattern, {RouteHandler? handler}) => _registerPattern(
    pattern,
    file: null,
    handler: handler,
    methods: const {'GET', 'HEAD', 'POST', 'PUT', 'DELETE', 'PATCH'},
  );

  /// Registers a redirect; `:param` placeholders in [to] are filled at match
  /// time.
  RouteTable redirect(
    String pattern, {
    required String to,
    int status = HttpStatus.found,
  }) {
    _register(RedirectRoute(pattern, to: to, status: status));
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
  RouteTable group(String prefix, void Function(RouteTable routes) build) {
    final group = RouteGroup(host: host, prefix: prefix);
    build(group);
    // Register through `_register` instead of copying the list: a nested
    // group's routes still lack *this* table's prefix, and only `_register`
    // applies it (RouteGroup._register).
    for (final route in group._explicit) {
      _register(route);
    }
    return this;
  }

  /// Registers an already-built route (used for declared routes).
  void add(Route route) => _register(route);

  /// Replaces every declared route in one go (used when page files are
  /// re-scanned for `export const route`).
  void replaceDeclared(List<Route> routes) {
    _declared
      ..clear()
      ..addAll(routes);
  }

  /// Drops all declared routes.
  void clearDeclared() => _declared.clear();

  RouteTable _registerPattern(
    String pattern, {
    required String? file,
    required RouteHandler? handler,
    required Set<String>? methods,
  }) {
    if ((file == null) == (handler == null)) {
      throw ArgumentError('route $pattern needs exactly one of: file, handler');
    }
    final route = file != null
        ? PageRoute(pattern, file: file, host: host)
        : HandlerRoute(
            pattern,
            handler: handler!,
            routeMethods: methods ?? const {'GET', 'HEAD'},
          );
    _register(route);
    return this;
  }

  void _register(Route route) {
    // The same pattern answering the same method twice is always an accident:
    // resolution would keep the first registration and silently drop the
    // second. Overlapping *but different* method sets stay legal —
    // `get('/x')` plus `post('/x')` is one path with two handlers.
    for (final existing in _explicit) {
      if (existing.pattern != route.pattern) continue;
      final overlap = existing.methods.intersection(route.methods);
      if (overlap.isEmpty) continue;
      throw LahgException(
        'duplicate route "${route.pattern}" '
        '(${(overlap.toList()..sort()).join(', ')} already registered)',
      );
    }
    _explicit.add(route);
  }

  // -- resolution -----------------------------------------------------------

  /// Matches [path] (already normalized) against every registered route.
  RouteResolution resolve(String path, String method) {
    RouteMatch? best;
    final allowed = <String>{};

    void consider(Route route) {
      final params = <String, String>{};
      if (!route.matchPath(path, params)) return;
      allowed.addAll(route.methods);
      if (!route.methods.contains(method)) return;
      final current = best;
      if (current == null ||
          compareScore(route.score, current.route.score) > 0) {
        best = RouteMatch(route, params);
      }
    }

    for (final route in _explicit) {
      consider(route);
    }
    for (final route in _declared) {
      consider(route);
    }

    final match = best;
    if (match != null) return RouteResolution(match: match);
    if (allowed.isNotEmpty) return RouteResolution(allowed: allowed);
    return const RouteResolution();
  }
}

/// A [RouteTable] that prefixes every route registered inside it.
class RouteGroup extends RouteTable {
  RouteGroup({required super.host, required this.prefix});

  /// Prefix shared by every route of the group (`/admin`).
  final String prefix;

  @override
  void _register(Route route) {
    // Every registration inside a group gains the group's prefix — including
    // the routes a nested `group()` hands back (RouteTable.group registers
    // them through this override, so outer prefixes stack instead of being
    // dropped).
    super._register(route.withPrefix(prefix));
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

/// Joins a group [prefix] with a child [pattern].
String joinPattern(String prefix, String pattern) {
  final left = prefix.endsWith('/')
      ? prefix.substring(0, prefix.length - 1)
      : prefix;
  final right = pattern == '/' ? '' : pattern;
  final joined = '$left$right';
  return joined.isEmpty ? '/' : joined;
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

/// Ranks two scores: higher wins, ties resolved by declaration order.
int compareScore(List<int> a, List<int> b) {
  final length = a.length < b.length ? a.length : b.length;
  for (var i = 0; i < length; i++) {
    if (a[i] != b[i]) return a[i] - b[i];
  }
  return a.length - b.length;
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
