/// High-level API: render HTML skeletons with their JSX modules and serve
/// them over HTTP with automatic routing.
///
/// Routing has three layers, resolved in this order:
///
/// 1. **code-first** — routes registered on [routes] (`..get('/x', file: ...)`,
///    `..post('/x', handler: ...)`, `..group(...)`),
/// 2. **declared in the page file** — `export const route = '/x';` inside a
///    `.lah` file, so the URL never depends on where the file lives,
/// 3. **file-based fallback** — every remaining `*.html` / `*.lah` page under
///    [views] (or [root] when [views] is null) becomes a route named after its
///    path; segments starting with `_` are private and never become routes.
///
/// Static assets come from `publicDir` when one is set. Paths with a segment
/// starting with `_` or `.`, or a `data` directory, are never served.
///
/// ```dart
/// final lahg = Lahg(root: 'app', views: 'views')
///   ..get('/tulisan/:slug', file: 'views/post.lah')
///   ..post('/masuk', handler: masuk);
/// server.listen(lahg.serve);
/// ```
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:lahg_compiler/lahg_compiler.dart';
import 'package:lahg_core/lahg_core.dart';

import 'errors.dart';
import 'middleware.dart';
import 'request.dart';
import 'routing/route.dart';
import 'rpc.dart';
import 'service.dart';

/// Version of this package, mirrored in `pubspec.yaml` and the CHANGELOG and
/// sent as the `X-Lahg-Version` response header, so a deployed page can be
/// traced to the exact release that rendered it.
const String lahgServerVersion = '0.4.0';

/// Supplies extra props for a rendered page — the bridge between Dart-side
/// state (a database, configuration, sessions) and `.lah` pages, which are
/// JSX and cannot import Dart directly.
///
/// `params` and `query` are reserved and always win over values returned
/// here, so a provider can never shadow the request data.
///
/// The value may be a [Future]: `serve` and [Lahg.renderPageAsync] await it,
/// the synchronous [Lahg.renderPage] reports it as an error instead of
/// blocking the isolate.
typedef PageDataProvider = FutureOr<Map<String, Object?>> Function(
  String page,
  Map<String, String> params,
  Map<String, String> query,
);

/// URL the compiled lahg client runtime is served from (see
/// `package:lahg_render`).
///
/// The script behind it is written in Dart and compiled by the Dart SDK;
/// `lahg_server` only ever ships the artifact.
const String clientRuntimeUrl = '/_lahg/runtime.js';

/// Attribute marker that makes a rendered document *interactive*.
///
/// A document containing this substring receives [clientRuntimeTag] in its
/// `<head>`; a document without it — a plain, static page — never loads the
/// runtime at all, so non-interactive pages cost nothing.
const String clientRuntimeMarker = 'data-lahg-';

/// Script tag injected into interactive documents. `defer` keeps it out of
/// the critical path: the page renders and paints before it executes.
const String clientRuntimeTag =
    '<script defer src="$clientRuntimeUrl"></script>';

/// Renders HTML documents whose elements reference JSX modules, and resolves
/// URL paths to those documents automatically.
///
/// ```dart
/// final lahg = Lahg(root: Directory('app'));
/// final html = lahg.render();       // app/index.html
/// server.listen(lahg.serve);        // every *.html under app/ is a route
/// ```
class Lahg implements RouteHost, AsyncRouteHost {
  Lahg({
    required Object root,
    this.entry = 'index.html',
    this.serveStatic = true,
    this.exposeErrors = false,
    this.views,
    this.publicDir,
    this.data,
    this.clientRuntime,
    this.methodOverride = false,
    CssRegistry? css,
    bool cacheModules = true,
  }) : root = root is Directory ? root : Directory('$root'),
       runtime = LahgRuntime(root: root, css: css, cacheModules: cacheModules);

  /// Directory the HTML pages, JSX modules and assets live in.
  final Directory root;

  /// HTML file served by [render] when no path is given.
  final String entry;

  /// Whether [serve] also answers non-HTML files (css, js, images, fonts...)
  /// found under [root].
  final bool serveStatic;

  /// Whether error responses repeat the failure message to the client.
  ///
  /// `false` (the default, safe for production): clients only see
  /// `Internal Server Error` while the detail is logged to stderr.
  /// `true` (development): the response body carries `Lahg error: ...`.
  final bool exposeErrors;

  /// Sub-directory of [root] that holds the pages (e.g. `'views'`), or `null`
  /// to scan [root] itself.
  ///
  /// When set, URLs drop the prefix: `views/tentang.lah` → `/tentang`, and no
  /// file outside `views/` can ever become a route — the rest of the tree
  /// (`components/`, `partials/`, ...) is free to be organized by meaning.
  final String? views;

  /// Sub-directory of [root] that holds the static assets (e.g. `'public'`),
  /// or `null` to look for them anywhere under [root].
  ///
  /// Recommended for every deployed app: URLs drop the prefix
  /// (`public/logo.svg` → `/logo.svg`) and nothing outside the directory can
  /// ever be downloaded. When `null`, only known web asset types are served.
  final String? publicDir;

  /// Extra props merged into every rendered page (see [PageDataProvider]) —
  /// how database rows reach JSX pages, which cannot import Dart.
  final PageDataProvider? data;

  /// Path to the compiled lahg client runtime (`build/lahg.js` of
  /// `package:lahg_render`), or `null` to never serve or inject one.
  ///
  /// When set, two things happen:
  ///
  /// * [serve] answers [clientRuntimeUrl] from this file — with a 404 that
  ///   names the build command when the artifact is missing, and
  /// * every rendered document containing [clientRuntimeMarker] receives
  ///   [clientRuntimeTag], so interactive pages gain no-reload updates while
  ///   plain pages stay script-free.
  ///
  /// The path is resolved against the working directory; build the artifact
  /// with `dart run build.dart` from `packages/lahg_render`.
  final String? clientRuntime;

  /// Whether a form's `_method` field may stand in for the HTTP method.
  ///
  /// HTML forms can only send `GET` and `POST`, so a no-JavaScript delete
  /// posts `_method=delete`; with this on, [serve] reads that field before
  /// routing and matches the request as `DELETE` — while
  /// `request.method` still reports `POST`, exactly what arrived.
  ///
  /// The override only ever applies to a `POST` whose body is
  /// `application/x-www-form-urlencoded`, and only to the four methods a
  /// form may reasonably ask for (`GET`, `POST`, `PUT`, `PATCH`, `DELETE`).
  /// Anything else — a JSON body, an already-`DELETE` request — is left
  /// untouched. Off by default: enabling it costs one buffered read of a
  /// POST body (shared with `request.form()` through the body cache).
  final bool methodOverride;

  /// The underlying module loader/renderer (exposed for advanced use).
  final LahgRuntime runtime;

  /// Route table: code-first routes plus the routes declared in page files.
  late final RouteTable routes = RouteTable(host: this);

  /// Assembles `.lah` page modules into complete documents.
  ///
  /// Render warnings (e.g. an event handler the browser runtime cannot
  /// evaluate) are logged to stderr as they happen.
  late final PageCompiler compiler = PageCompiler(
    runtime: runtime,
    onWarning: (warning) => stderr.writeln('Lahg warning: $warning'),
  );

  /// CSS collected from imports and CSS-in-JS templates.
  CssRegistry get css => runtime.css;

  // -------------------------------------------------------------------------
  // Rendering
  // -------------------------------------------------------------------------

  /// Renders [path] (relative to [root], defaults to [entry]) to a complete
  /// HTML string.
  ///
  /// Elements with `module="*.jsx"` are replaced by their rendered JSX and
  /// collected CSS is injected into `<head>`.
  String render([String? path]) {
    final target = path ?? _entryPath;
    final file = File(_resolve(target));
    if (!file.existsSync()) {
      throw LahgException('HTML file not found: $target');
    }
    return _renderDocument(file);
  }

  /// Page file of [render] when no path is given — [entry] inside [views]
  /// when one is configured.
  String get _entryPath {
    final path = _viewsPath;
    if (path != null && !entry.contains('/') && !entry.contains('\\')) {
      return '$path/$entry';
    }
    return entry;
  }

  /// [views] as a normalized relative POSIX path (`views`), or `null` when
  /// pages live directly under [root].
  String? get _viewsPath => _relativeDirectory(views);

  /// [publicDir] normalized the same way, or `null` when not configured.
  String? get _publicPath => _relativeDirectory(publicDir);

  static String? _relativeDirectory(String? value) {
    if (value == null) return null;
    final trimmed = value
        .replaceAll('\\', '/')
        .replaceAll(RegExp(r'^/+|/+$'), '');
    return trimmed.isEmpty ? null : trimmed;
  }

  /// URL prefix of [views] (`/views`), or `null` when pages live at the root.
  String? get _viewsPrefix {
    final path = _viewsPath;
    return path == null ? null : '/$path';
  }

  /// Renders [path] and writes it to [request] with `Content-Type: text/html`.
  ///
  /// Rendering failures produce a 500 response with the error message.
  Future<void> respond(
    HttpRequest request, {
    String? path,
    int statusCode = HttpStatus.ok,
  }) async {
    final response = request.response;
    applySecurityHeaders(response);
    try {
      final html = render(path);
      response.statusCode = statusCode;
      response.headers.contentType = ContentType.html;
      response.write(html);
    } catch (error) {
      _writeError(response, error);
    } finally {
      await response.close();
    }
  }

  // -------------------------------------------------------------------------
  // Automatic routing
  // -------------------------------------------------------------------------

  // -------------------------------------------------------------------------
  // Scan of root: one walk, cached
  // -------------------------------------------------------------------------

  /// How long one walk of [root] stays fresh (see [invalidate]).
  ///
  /// The walk answers "which files exist" for both page and asset
  /// resolution, so it must not repeat on every request. Content edits are
  /// picked up immediately by the per-file mtime check in `_refreshDeclared`,
  /// and files that *appear* are found by the resolution fallback
  /// ([_fileUnderRoot] stats when the scan does not know a path) — this TTL
  /// is the backstop for what neither sees: a new file whose `export const
  /// route` points somewhere other than its own path.
  static const Duration _scanTtl = Duration(milliseconds: 500);

  Set<String>? _scannedFiles;
  List<String>? _scannedPages;
  DateTime _scannedAt = DateTime(0);
  bool _scanDirty = true;

  /// Walks [root] once, remembering every file it holds and every page file
  /// among them. Repeats only when marked dirty or past [_scanTtl].
  void _rescanIfNeeded() {
    if (!_scanDirty &&
        _scannedFiles != null &&
        DateTime.now().difference(_scannedAt) < _scanTtl) {
      return;
    }
    final base = _pageBasePrefix;
    final files = <String>{};
    final pagePaths = <String>{};
    final entities = root.existsSync()
        ? root.listSync(recursive: true)
        : <FileSystemEntity>[];
    for (final entity in entities) {
      if (entity is! File) continue;
      final normalized = LahgRuntime.normalizePath(entity.path);
      files.add(normalized);
      if (!normalized.startsWith(base)) continue;

      final lower = normalized.toLowerCase();
      if (!lower.endsWith('.lah') && !lower.endsWith('.html')) continue;

      final relative = normalized.substring(base.length);
      if (relative
          .split('/')
          .any(
            (segment) => segment.startsWith('_') || segment == '.dart_tool',
          )) {
        continue;
      }
      final name = relative.split('/').last.toLowerCase();
      if (name == '404.html' || name == '404.lah') continue;

      pagePaths.add(normalized);
    }
    _scannedFiles = files;
    _scannedPages = pagePaths.toList()..sort();
    _scannedAt = DateTime.now();
    _scanDirty = false;
  }

  /// Forgets the cached scan of [root]: the next [pageFiles] or file
  /// resolution walks the tree again.
  ///
  /// Ordinary edits need no call — mtime covers them — and single new files
  /// are found on first request anyway. Use it after creating, deleting or
  /// moving files in bulk (build scripts, fixtures) when the next request
  /// must see all of them at once.
  void invalidate() => _scanDirty = true;

  /// Every file under [root] from the last scan, as normalized paths.
  Set<String> get _fileSet {
    _rescanIfNeeded();
    return _scannedFiles!;
  }

  /// Whether [file] was part of the last scan — the signal that it vanished
  /// under us rather than never having existed.
  bool _wasScanned(File file) =>
      _scannedFiles?.contains(LahgRuntime.normalizePath(file.path)) ?? false;

  /// Every page file under [views] (or [root]) as a normalized path,
  /// sorted — the raw material of [pages] and of the declared-route scan.
  ///
  /// * `404.html`/`404.lah` are excluded (error page only),
  /// * any file with a `_`-prefixed segment or under `.dart_tool` is private
  ///   and excluded (`views/_partials/head.html` can never become a route).
  List<String> get pageFiles {
    _rescanIfNeeded();
    return List<String>.of(_scannedPages!);
  }

  /// All page routes under [views] (or [root]) as URL routes, sorted.
  ///
  /// * `index.html` / `index.lah` → `/`
  /// * `about.html` / `about.lah` → `/about`
  /// * `blog/index.html` → `/blog`
  /// * `blog/post.html` → `/blog/post`
  ///
  /// When `x.html` and `x.lah` describe the same route, only one entry is
  /// produced (`.lah` wins at resolution time).
  List<String> get pages =>
      (pageFiles.map(_routeOfFile).toSet().toList()..sort());

  /// URL route a page file maps to: `index.html` → `/`, `blog/post.lah` →
  /// `/blog/post`, `blog/index.html` → `/blog`.
  String _routeOfFile(String normalized) {
    var relative = normalized.startsWith(_pageBasePrefix)
        ? normalized.substring(_pageBasePrefix.length)
        : normalized;
    final lower = relative.toLowerCase();
    if (lower.endsWith('.lah')) {
      relative = relative.substring(0, relative.length - 4);
    } else if (lower.endsWith('.html')) {
      relative = relative.substring(0, relative.length - 5);
    }
    final stem = relative.toLowerCase();
    if (stem == 'index') {
      relative = '';
    } else if (stem.endsWith('/index')) {
      relative = relative.substring(0, relative.length - '/index'.length);
    }
    return relative.isEmpty ? '/' : '/$relative';
  }

  /// Directory prefix page files live under (`<root>/views/` or `<root>/`).
  String get _pageBasePrefix {
    final rootPath = LahgRuntime.normalizePath(root.path);
    final rootPrefix = rootPath.endsWith('/') ? rootPath : '$rootPath/';
    final viewsPath = _viewsPath;
    return viewsPath == null ? rootPrefix : '$rootPrefix$viewsPath/';
  }

  /// Resolves a URL path to an absolute page file under [root], or `null`.
  ///
  /// Resolution order for `/about`:
  /// `about.lah`, then `about.html`, then `about/index.lah`,
  /// then `about/index.html`. `/` maps to `index.lah`/`index.html` and
  /// `/page.html` maps to itself. Paths that escape [root] never resolve.
  /// `404.*` is not a public route; pass [errorPage] to resolve it.
  ///
  /// When [views] is configured the URL is resolved inside it: `/about` →
  /// `views/about.lah`.
  String? resolvePage(String urlPath, {bool errorPage = false}) {
    final prefix = _viewsPrefix;
    var target = urlPath;
    if (prefix != null) {
      final lower = urlPath.toLowerCase();
      final base = prefix.toLowerCase();
      target = (urlPath.isEmpty || urlPath == '/')
          ? '$prefix/'
          : (lower == base || lower.startsWith('$base/'))
          ? urlPath
          : '$prefix$urlPath';
    }
    final clean = cleanUrlPath(target);
    if (clean
        .split('/')
        .any((segment) => segment.startsWith('_') || segment == '.dart_tool')) {
      return null; // private segments are never routes
    }

    final lower = clean.toLowerCase();
    final candidates = clean == '/'
        ? const <String>['index.lah', 'index.html']
        : lower.endsWith('.html') || lower.endsWith('.lah')
        ? <String>[clean]
        : <String>[
            '$clean.lah',
            '$clean.html',
            '$clean/index.lah',
            '$clean/index.html',
          ];

    for (final candidate in candidates) {
      final file = _fileUnderRoot(candidate);
      if (file == null) continue;
      final name = file.split('/').last.toLowerCase();
      if (!errorPage && (name == '404.html' || name == '404.lah')) {
        continue; // error page only, not a public route
      }
      return file;
    }
    return null;
  }

  /// Resolves a URL path to a non-page asset under [root], or `null`.
  ///
  /// With [publicDir] set, only files inside it resolve. Without it, only
  /// known web asset types (css, js, images, fonts, media, ...) do.
  ///
  /// Source files (`.html`, `.lah`, `.jsx`) are never served raw — they are
  /// either rendered as pages or must not leak to clients. Private paths
  /// never resolve either: segments starting with `_` or `.` (`.env`, `.git`,
  /// `.dart_tool`) and directories named `data` hold app-internal files
  /// that must never be downloadable even though they live under [root].
  String? resolveAsset(String urlPath) {
    if (!serveStatic) return null;
    final clean = cleanUrlPath(urlPath);
    if (clean == '/') return null;
    if (_isPrivatePath(clean)) return null;
    final public = _publicPath;
    // Without a public directory the whole app tree is in reach, so only
    // known web asset types leave it: never Dart sources, databases, keys.
    if (public == null && !_isWebAsset(clean)) return null;
    final file = _fileUnderRoot(public == null ? clean : '/$public$clean');
    if (file == null) return null;
    // The scan may still name a file that has since been deleted; serving it
    // would fail halfway through the response, so verify before committing.
    if (!File(file).existsSync()) {
      invalidate();
      return null;
    }
    final lower = file.toLowerCase();
    if (lower.endsWith('.html') ||
        lower.endsWith('.htm') ||
        lower.endsWith('.lah') ||
        lower.endsWith('.jsx')) {
      return null;
    }
    return file;
  }

  /// Serves [request] through the middleware pipeline (see [use]) and then
  /// the three routing layers:
  ///
  /// 1. **code-first + declared** routes from [routes] — `params` and
  ///    `query` are passed to the page as props; a path that matches but not
  ///    the method answers `405` with an `Allow` header,
  /// 2. **file-based fallback** — any remaining HTML/LAH page under [views],
  /// 3. **static assets**, then a rendered `404.html` if present, else
  ///    `Not Found`.
  ///
  /// Accepts `GET` and `HEAD`; other methods answer `405`. Rendering
  /// failures answer `500` (the message only when [exposeErrors]).
  Future<void> serve(HttpRequest request) async {
    final response = request.response;
    applySecurityHeaders(response);
    var isHead = request.method == 'HEAD';

    try {
      if (methodOverride) {
        await _applyMethodOverride(request);
        isHead = request.effectiveMethod == 'HEAD';
      }

      var index = 0;
      Future<void> dispatch() async {
        if (index < _middleware.length) {
          final middleware = _middleware[index++];
          await middleware(request, dispatch);
        } else {
          await _route(request, isHead);
        }
      }

      await dispatch();
    } catch (error) {
      // Any failure — middleware bug, missing module, parse error — answers
      // a mapped status instead of leaving the connection without one.
      await _writeFailure(response, error, writeBody: !isHead);
    } finally {
      await response.close();
    }
  }

  /// Reads a form's `_method` field (when [methodOverride] is on) and stores
  /// it as the request's [LahgRequest.effectiveMethod].
  ///
  /// Only a `POST` whose body is `application/x-www-form-urlencoded` is
  /// considered — the shape an HTML form actually posts. Anything unreadable
  /// (oversized body, malformed escapes) or a `_method` naming something
  /// else leaves the method alone: routing then answers 405 rather than
  /// guessing. The body read here is the shared one, so a handler calling
  /// `request.form()` afterwards gets the same bytes from the cache.
  Future<void> _applyMethodOverride(HttpRequest request) async {
    if (request.method != 'POST') return;
    final type = request.headers.contentType?.mimeType;
    if (type != null && type != 'application/x-www-form-urlencoded') return;
    String body;
    try {
      body = await request.text();
      final asked = Uri.splitQueryString(body)['_method']?.toUpperCase();
      if (asked == null || !_overrideMethods.contains(asked)) return;
      request.effectiveMethod = asked;
    } catch (_) {
      // Never let a malformed or oversized body break the override itself.
      return;
    }
  }

  /// Methods a form may ask for through `_method`.
  static const Set<String> _overrideMethods = {
    'GET',
    'POST',
    'PUT',
    'PATCH',
    'DELETE',
  };

  /// Registered middleware, run by [serve] in registration order: the first
  /// added wraps all the others (onion, outermost first).
  final List<LahgMiddleware> _middleware = <LahgMiddleware>[];

  /// Runs [middleware] around every request — before routing when it calls
  /// `next`, instead of routing when it does not:
  ///
  /// ```dart
  /// lahg.use(logRequests());
  /// lahg.use(cors());
  /// lahg.use((request, next) async {
  ///   if (request.headers.value('x-api-key') != secret) {
  ///     request.response.statusCode = 401;
  ///     request.response.write('unauthorized');
  ///     return;                 // never calls next → routing is skipped
  ///   }
  ///   await next();
  /// });
  /// ```
  ///
  /// Order matters: `use` before `get` or after, both work — middleware
  /// wraps routing, not individual routes.
  void use(LahgMiddleware middleware) => _middleware.add(middleware);

  /// The routing body itself — layers 1 to 3 — reached once every middleware
  /// has called `next`.
  Future<void> _route(HttpRequest request, bool isHead) async {
    final response = request.response;
    final method = request.effectiveMethod;

    // Layer 1: code-first routes and routes declared in page files.
    _refreshDeclared();
    final path = cleanUrlPath(request.uri.path);

    // The lahg client runtime itself, ahead of routing: it is infrastructure,
    // not a page, and must answer even when it has not been built yet.
    if (path == clientRuntimeUrl) {
      await _serveClientRuntime(response, isHead);
      return;
    }

    // The RPC dispatcher door, also ahead of routing: one URL for every
    // action (`{"name": ..., "args": {...}}`). The per-name door
    // (/_lahg/rpc/<name>) is an ordinary registered route and resolves below.
    if (path == rpcDispatcherUrl) {
      if (method != 'POST') {
        response.statusCode = HttpStatus.methodNotAllowed;
        response.headers.set(HttpHeaders.allowHeader, 'POST');
        response.headers.contentType = ContentType.text;
        if (!isHead) response.write('Method Not Allowed');
        return;
      }
      await _rpc.serveDispatch(request);
      return;
    }

    final resolution = routes.resolve(path, method);
    final match = resolution.match;
    if (match != null) {
      await match.route.handle(request, match.params);
      return;
    }
    if (resolution.allowed.isNotEmpty) {
      final allowed = <String>{...resolution.allowed};
      if (allowed.contains('GET')) allowed.add('HEAD');
      response.statusCode = HttpStatus.methodNotAllowed;
      response.headers.set(
        HttpHeaders.allowHeader,
        (allowed.toList()..sort()).join(', '),
      );
      response.headers.contentType = ContentType.text;
      if (!isHead) response.write('Method Not Allowed');
      return;
    }
    // Anything else under the RPC prefix is an action nobody registered —
    // answered as JSON (the caller is a machine), never as an HTML page.
    if (path.startsWith(rpcPrefix)) {
      throw ApiException(
        status: HttpStatus.notFound,
        code: 'unknown_action',
        message: 'no RPC action registered for $path',
      );
    }
    if (method != 'GET' && !isHead) {
      response.statusCode = HttpStatus.methodNotAllowed;
      response.headers.set(HttpHeaders.allowHeader, 'GET, HEAD');
      response.headers.contentType = ContentType.text;
      response.write('Method Not Allowed');
      return;
    }

    // Layer 2: file-based fallback — pages under views/ (or root).
    final page = resolvePage(request.uri.path);
    if (page != null) {
      response.statusCode = HttpStatus.ok;
      response.headers.contentType = ContentType.html;
      if (!isHead) {
        response.write(
          await renderPageAsync(
            _relativeToRoot(LahgRuntime.normalizePath(page)),
            const {},
            request.uri.queryParameters,
          ),
        );
      }
      return;
    }

    // Layer 3: static assets, then 404.
    final asset = resolveAsset(request.uri.path);
    if (asset != null) {
      final file = File(asset);
      response.statusCode = HttpStatus.ok;
      response.headers.contentType = contentTypeFor(asset);
      response.headers.contentLength = await file.length();
      if (!isHead) await response.addStream(file.openRead());
      return;
    }

    await _writeNotFound(response, writeBody: !isHead);
  }

  /// Writes the response for a failed request: an [ApiException] as its own
  /// status with a JSON error envelope, a [NotFoundException] as the app's
  /// 404, anything else as the generic 500 (the message only when
  /// [exposeErrors]). Never throws — the connection always gets an answer.
  Future<void> _writeFailure(
    HttpResponse response,
    Object error, {
    required bool writeBody,
  }) async {
    if (error is ApiException) {
      _writeApiError(response, error, writeBody: writeBody);
      return;
    }
    if (error is NotFoundException) {
      await _writeNotFound(response, writeBody: writeBody);
      return;
    }
    _writeError(response, error, writeBody: writeBody);
  }

  /// Writes [error]'s status and its `{"error": {...}}` envelope as JSON.
  /// Server-side it is logged like any other failure; never throws.
  void _writeApiError(
    HttpResponse response,
    ApiException error, {
    required bool writeBody,
  }) {
    stderr.writeln('Lahg API error: $error');
    try {
      response.statusCode = error.status;
      response.headers.contentType = ContentType.json;
      if (writeBody) {
        response.write(jsonEncode(<String, Object?>{'error': error.toJson()}));
      }
    } catch (_) {
      // Headers already sent — nothing left to map.
    }
  }

  /// Writes `404 Not Found`: the rendered `404.html`/`404.lah` when the app
  /// has one, plain text otherwise.
  ///
  /// Never throws — a missing or broken error page degrades to the plain
  /// response instead of turning the 404 into a 500.
  Future<void> _writeNotFound(
    HttpResponse response, {
    required bool writeBody,
  }) async {
    try {
      response.statusCode = HttpStatus.notFound;
      final notFoundPage = resolvePage('/404', errorPage: true);
      if (notFoundPage != null && File(notFoundPage).existsSync()) {
        response.headers.contentType = ContentType.html;
        if (writeBody) {
          response.write(await _renderDocumentAsync(File(notFoundPage)));
        }
      } else {
        if (notFoundPage != null) invalidate(); // deleted since the scan
        response.headers.contentType = ContentType.text;
        if (writeBody) response.write('Not Found');
      }
    } catch (error) {
      _writeError(response, error, writeBody: writeBody);
    }
  }

  /// Answers [clientRuntimeUrl]: the compiled runtime when it exists, or a
  /// 404 that names the build command when it does not — never a silent
  /// failure that leaves the page wondering why nothing responds.
  Future<void> _serveClientRuntime(HttpResponse response, bool isHead) async {
    final path = clientRuntime;
    if (path == null) {
      response.statusCode = HttpStatus.notFound;
      response.headers.contentType = ContentType.text;
      if (!isHead) response.write('Not Found');
      return;
    }

    final file = File(path);
    if (!file.existsSync()) {
      response.statusCode = HttpStatus.notFound;
      response.headers.contentType = ContentType.text;
      if (!isHead) {
        response.write(
          'lahg client runtime is not built: $path\n'
          'run "dart run build.dart" in packages/lahg_render\n',
        );
      }
      return;
    }

    response.statusCode = HttpStatus.ok;
    response.headers.contentType = contentTypeFor(path);
    response.headers.contentLength = file.lengthSync();
    if (!isHead) await response.addStream(file.openRead());
  }

  // -------------------------------------------------------------------------
  // Code-first routes
  // -------------------------------------------------------------------------

  /// [RouteHost]: renders the page file at [file] (relative to [root]) with
  /// the route [params] and request [query] as props of the default export,
  /// plus whatever [data] returns for this page (database rows, config, ...).
  ///
  /// `.lah` files go through [compiler] (so `function Post({ params })`
  /// receives the dynamic segments), `.html` files render as skeletons.
  @override
  String renderPage(
    String file,
    Map<String, String> params,
    Map<String, String> query,
  ) {
    final target = File(_resolve(file));
    if (!target.existsSync()) {
      if (_wasScanned(target)) invalidate(); // deleted since the scan
      throw NotFoundException('HTML file not found: $file');
    }
    if (LahgRuntime.normalizePath(target.path).toLowerCase().endsWith('.lah')) {
      final provided = data?.call(file, params, query);
      if (provided is Future) {
        throw LahgException(
          'the data provider for $file returned a Future: '
          'use renderPageAsync (or serve, which awaits it)',
        );
      }
      final props = <String, Object?>{
        ...?provided,
        // Reserved: request data always wins over provider values.
        'params': params,
        'query': query,
      };
      return _withClientRuntime(
        compiler.renderResult(target, props: props).html,
      );
    }
    return _renderDocument(target);
  }

  /// [renderPage] with the data provider and every render-boundary Future
  /// awaited — the path [serve] takes for every page.
  @override
  Future<String> renderPageAsync(
    String file,
    Map<String, String> params,
    Map<String, String> query,
  ) async {
    final target = File(_resolve(file));
    if (!target.existsSync()) {
      if (_wasScanned(target)) invalidate(); // deleted since the scan
      throw NotFoundException('HTML file not found: $file');
    }
    if (LahgRuntime.normalizePath(target.path).toLowerCase().endsWith('.lah')) {
      final props = <String, Object?>{
        ...?await data?.call(file, params, query),
        // Reserved: request data always wins over provider values.
        'params': params,
        'query': query,
      };
      final result = await compiler.renderResultAsync(target, props: props);
      return _withClientRuntime(result.html);
    }
    return _renderDocumentAsync(target);
  }

  /// Registers a page route in code (highest precedence):
  /// `lahg.get('/tentang', file: 'views/tentang.lah')` — or a hand-written
  /// GET endpoint with `handler:`.
  RouteTable get(String pattern, {String? file, RouteHandler? handler}) =>
      routes.get(pattern, file: file, handler: handler);

  /// Registers a POST route with a hand-written [handler]:
  /// `lahg.post('/masuk', handler: (request, params) => ...)`.
  RouteTable post(
    String pattern, {
    RouteHandler? handler,
    Set<String>? methods,
  }) => routes.post(pattern, handler: handler, methods: methods);

  /// Registers a server-side action an island may call from
  /// `rpc('name', args)` in a JSX event handler (or a client posting to the
  /// dispatcher, see [rpcDispatcherUrl]).
  ///
  /// The action is also mounted as the route `POST /_lahg/rpc/<name>`, so a
  /// wrong method answers `405 Allow` and middleware sees the call:
  ///
  /// ```dart
  /// lahg.rpc('todos.toggle', (call) async {
  ///   toggleTodo(int.parse(call.args['id'] as String));
  ///   return {'todos': allTodos()};   // full island state → rebind
  /// });
  /// ```
  ///
  /// The handler returns the island's **full new state**; the runtime
  /// assigns it over the live state and re-binds. Names are URL-safe
  /// (letters, digits, `.`, `_`, `-`) and unique — a duplicate or an invalid
  /// name throws a [LahgException] at registration, like a duplicate route.
  void rpc(String name, RpcHandler handler) {
    _rpc.register(name, handler);
    post(
      '$rpcPrefix$name',
      handler: (request, params) async {
        await _rpc.serveNamed(request, name);
        return const WrittenResult();
      },
    );
  }

  /// Registered RPC actions (`lahg.rpc`), exposed for introspection.
  RpcRegistry get rpcRegistry => _rpc;

  /// The RPC actions registered through [rpc].
  final RpcRegistry _rpc = RpcRegistry();

  // -------------------------------------------------------------------------
  // Services (grouped RPC methods)
  // -------------------------------------------------------------------------

  /// All registered services, exposed for introspection.
  ServiceRegistry get services => _services;

  /// The service registry backed by [rpcRegistry].
  late final ServiceRegistry _services = ServiceRegistry(rpc: _rpc);

  /// Declares a **Service** — a named group of RPC-callable methods.
  ///
  /// Every method registered inside [build] becomes an RPC action
  /// `<name>.<method>` in [rpcRegistry], reachable from `.lah` JSX with
  /// `service('<name>').<method>(args)` (which the compiler compiles to the
  /// same `data-lahg-rpc` payload as `rpc()`):
  ///
  /// ```dart
  /// lahg.service('todos', (s) {
  ///   s.method('getAll', (call) async => {'todos': await allTodos()});
  ///   s.method('toggle', (call) async {
  ///     await toggleTodo(int.parse(call.args['id'] as String));
  ///     return {'todos': await allTodos()};
  ///   });
  /// });
  /// ```
  ///
  /// ```jsx
  /// <button onClick={() => service('todos').toggle({id: todo.id})}>Toggle</button>
  /// ```
  ///
  /// The service name and each method name must be URL-safe (letters,
  /// digits, `.`, `_`, `-`, starting alphanumeric). A duplicate service or
  /// method name throws a [LahgException] at registration, matching how
  /// duplicate routes behave.
  void service(String name, ServiceBuilder build) {
    final service = _services.build(name, build);
    // Mount each method as POST /_lahg/rpc/<service>.<method> so the
    // browser runtime can reach it, same as lahg.rpc() does.
    for (final entry in service.methods.entries) {
      final action = '${service.name}.${entry.key}';
      post(
        '$rpcPrefix$action',
        handler: (request, params) async {
          await _rpc.serveNamed(request, action);
          return const WrittenResult();
        },
      );
    }
  }

  /// Registers a PUT route with a hand-written [handler].
  RouteTable put(String pattern, {RouteHandler? handler}) =>
      routes.put(pattern, handler: handler);

  /// Registers a DELETE route with a hand-written [handler].
  RouteTable delete(String pattern, {RouteHandler? handler}) =>
      routes.delete(pattern, handler: handler);

  /// Registers a route that answers every HTTP method.
  RouteTable any(String pattern, {RouteHandler? handler}) =>
      routes.any(pattern, handler: handler);

  /// Registers a redirect; `:param` placeholders in [to] are filled from the
  /// matched route.
  RouteTable redirect(
    String pattern, {
    required String to,
    int status = HttpStatus.found,
  }) => routes.redirect(pattern, to: to, status: status);

  /// Registers a group of routes sharing a [prefix]:
  /// `lahg.group('/admin', (a) => a..get('/dashboard', file: 'views/admin/home.lah'))`.
  RouteTable group(String prefix, void Function(RouteTable routes) build) =>
      routes.group(prefix, build);

  // -------------------------------------------------------------------------
  // Declared routes (`export const route = '/x'` inside a page file)
  // -------------------------------------------------------------------------

  /// Routes declared inside `.lah` page files, re-scanned whenever one of
  /// those files changes on disk.
  List<Route> get declaredRoutes {
    _refreshDeclared();
    return List.unmodifiable(_declaredCache);
  }

  final Map<String, int> _declaredStamps = <String, int>{};
  List<Route> _declaredCache = const <Route>[];

  /// Re-scans `.lah` pages for `export const route = '...'` /
  /// `export const routes = [{route: '...'}]` when their mtime changed, and
  /// pushes the result into [routes].
  void _refreshDeclared() {
    // Content edits are picked up per request: a file's modification time
    // decides whether the declarations are re-read. A file that vanished
    // under the scan is dropped — and refreshes the scan — instead of
    // throwing.
    final stamps = <String, int>{};
    for (final file in pageFiles) {
      if (!file.toLowerCase().endsWith('.lah')) continue;
      final stamp = _mtimeOrNull(file);
      if (stamp != null) stamps[file] = stamp;
    }
    if (stamps.length == _declaredStamps.length &&
        stamps.entries.every(
          (entry) => _declaredStamps[entry.key] == entry.value,
        )) {
      return;
    }

    final found = <Route>[];
    final seen = <String, String>{};
    for (final file in stamps.keys) {
      final source = File(file).readAsStringSync();
      for (final route in _declaredIn(source, file)) {
        final previous = seen[route.pattern];
        if (previous != null) {
          throw LahgException(
            'duplicate route "${route.pattern}" declared in $previous and $file',
          );
        }
        seen[route.pattern] = file;
        found.add(route);
      }
    }
    // Only remember the stamps after a successful scan, so a broken
    // declaration is retried (and re-reported) on the next request.
    _declaredStamps
      ..clear()
      ..addAll(stamps);
    _declaredCache = found;
    routes.replaceDeclared(found);
  }

  /// Modification time of one `.lah` file in milliseconds, or `null` when
  /// it is gone.
  ///
  /// A file the scan still lists but the filesystem no longer has was
  /// deleted under the cache: dropping the scan (so it leaves `pageFiles`)
  /// must not itself throw — the vanished file simply stops being a route.
  int? _mtimeOrNull(String file) {
    try {
      return File(file).lastModifiedSync().millisecondsSinceEpoch;
    } on FileSystemException {
      invalidate();
      return null;
    }
  }

  /// `export const route` / `export const routes` declarations of one file.
  List<Route> _declaredIn(String source, String absolutePath) {
    final file = _relativeToRoot(LahgRuntime.normalizePath(absolutePath));
    final result = <Route>[];

    // export const route = '/tentang';
    final single = RegExp(r'''export\s+const\s+route\s*=\s*['"]([^'"]+)['"]''')
        .firstMatch(source);
    if (single != null) {
      result.add(
        PageRoute(_normalizePattern(single.group(1)!), file: file, host: this),
      );
    }

    // export const routes = [{route: '/a'}, {route: '/b', file: 'views/b.lah'}];
    final list = RegExp(
      r'''export\s+const\s+routes\s*=\s*\[(.*?)\]''',
      dotAll: true,
    ).firstMatch(source);
    if (list != null) {
      final entry = RegExp(
        r'''\{\s*route\s*:\s*['"]([^'"]+)['"]\s*(?:,\s*file\s*:\s*['"]([^'"]+)['"])?\s*\}''',
      );
      for (final match in entry.allMatches(list.group(1)!)) {
        final target = match.group(2) ?? file;
        result.add(
          PageRoute(
            _normalizePattern(match.group(1)!),
            file: target,
            host: this,
          ),
        );
      }
    }
    return result;
  }

  /// Ensures a declared pattern starts with `/` and has no trailing slash.
  static String _normalizePattern(String value) {
    var pattern = value.trim();
    if (!pattern.startsWith('/')) pattern = '/$pattern';
    if (pattern.length > 1 && pattern.endsWith('/')) {
      pattern = pattern.substring(0, pattern.length - 1);
    }
    return pattern;
  }

  // -------------------------------------------------------------------------
  // Errors
  // -------------------------------------------------------------------------

  /// Writes a 500 response for [error], always logging it server-side.
  void _writeError(
    HttpResponse response,
    Object error, {
    bool writeBody = true,
  }) {
    stderr.writeln('Lahg error: ${_describe(error)}');
    try {
      response.statusCode = HttpStatus.internalServerError;
      response.headers.contentType = ContentType.text;
      if (writeBody) {
        response.write(
          exposeErrors
              ? 'Lahg error: ${_describe(error)}'
              : 'Internal Server Error',
        );
      }
    } catch (_) {
      // Headers already sent (e.g. a stream failed halfway) — nothing to do.
    }
  }

  static String _describe(Object error) =>
      error is LahgException ? error.message : '$error';

  // -------------------------------------------------------------------------
  // Helpers
  // -------------------------------------------------------------------------

  /// Renders the page at [file]: a `.lah` module through [compiler], an
  /// HTML skeleton with its `module="*"` placeholders through [runtime].
  String _renderDocument(File file) {
    final normalized = LahgRuntime.normalizePath(file.absolute.path);
    if (normalized.toLowerCase().endsWith('.lah')) {
      return _withClientRuntime(compiler.render(file));
    }

    final absolute = file.absolute;
    final document = HtmlDocument(absolute.readAsStringSync());
    final htmlDirectory = _parentOf(absolute.path);

    return _withClientRuntime(
      document.render(
        renderModule: (modulePath) =>
            runtime.renderModule(_resolveFrom(htmlDirectory, modulePath)),
        css: () => runtime.css.render(),
      ),
    );
  }

  /// [renderModuleAsync] pipeline: every module (and its CSS) may complete
  /// asynchronously, so pages with async globals render here.
  Future<String> _renderDocumentAsync(File file) async {
    final normalized = LahgRuntime.normalizePath(file.absolute.path);
    if (normalized.toLowerCase().endsWith('.lah')) {
      return _withClientRuntime(await compiler.renderAsync(file));
    }

    final absolute = file.absolute;
    final document = HtmlDocument(absolute.readAsStringSync());
    final htmlDirectory = _parentOf(absolute.path);

    return _withClientRuntime(
      await document.renderAsync(
        renderModule: (modulePath) =>
            runtime.renderModuleAsync(_resolveFrom(htmlDirectory, modulePath)),
        css: () async => runtime.css.render(),
      ),
    );
  }

  /// Adds [clientRuntimeTag] to [html] when a client runtime is configured
  /// and the document actually uses one.
  ///
  /// Three gates, in order: no runtime configured → nothing; no `data-lahg-`
  /// marker in the document → a static page, nothing; tag already present
  /// (a page that includes it by hand) → idempotent, nothing. The tag lands
  /// before `</head>` so `defer` keeps it out of the rendering path.
  String _withClientRuntime(String html) {
    if (clientRuntime == null) return html;
    if (!html.contains(clientRuntimeMarker)) return html;
    if (html.contains(clientRuntimeTag)) return html;

    final index = html.toLowerCase().indexOf('</head>');
    if (index < 0) return '$clientRuntimeTag\n$html';
    return '${html.substring(0, index)}$clientRuntimeTag\n${html.substring(index)}';
  }

  /// Whether [urlPath] points into a private area of the app: a segment
  /// starting with `_` (the rule routes already follow) or `.` (`.env`,
  /// `.git`, `.dart_tool`), or a directory named `data` — databases and other
  /// app-internal files live there. Compared case-insensitively, because
  /// `/Data/x.db` opens the same file on Windows and macOS.
  static bool _isPrivatePath(String urlPath) => urlPath
      .split('/')
      .where((segment) => segment.isNotEmpty)
      .any(
        (segment) =>
            segment.startsWith('_') ||
            segment.startsWith('.') ||
            segment.toLowerCase() == 'data',
      );

  /// Whether a segment of [urlPath] is a spelling the filesystem may map onto
  /// a *different* name, which would slip past every name-based rule.
  ///
  /// Windows drops trailing dots and spaces (`page.lah.`), reads `:` as a
  /// stream separator (`page.lah::$DATA`) and accepts 8.3 short names
  /// (`DART_T~1`). The first two are refused on every platform so an app
  /// behaves the same wherever it runs.
  static bool _isAliasedPath(String urlPath) => urlPath
      .split('/')
      .any(
        (segment) =>
            segment.endsWith('.') ||
            segment.endsWith(' ') ||
            segment.contains(':') ||
            segment.codeUnits.any((unit) => unit < 0x20) ||
            (Platform.isWindows && _shortName.hasMatch(segment)),
      );

  static final RegExp _shortName = RegExp(r'~\d');

  /// Absolute path of [urlPath] joined under [root]; `null` if it does not
  /// exist or escapes the root directory.
  ///
  /// The scan of root answers "exists" without touching the filesystem; a
  /// path the scan has not seen yet (created after it) falls through to a
  /// stat, so a brand-new page is servable on its very first request.
  String? _fileUnderRoot(String urlPath) {
    if (_isAliasedPath(urlPath)) return null;
    final rootPath = LahgRuntime.normalizePath(root.path);
    final joined = LahgRuntime.normalizePath('$rootPath/$urlPath');
    final prefix = rootPath.endsWith('/') ? rootPath : '$rootPath/';
    if (!joined.startsWith(prefix)) return null;
    if (_fileSet.contains(joined)) return joined;
    if (File(joined).existsSync()) return joined;
    return null;
  }

  String get _rootPrefix {
    final rootPath = LahgRuntime.normalizePath(root.path);
    return rootPath.endsWith('/') ? rootPath : '$rootPath/';
  }

  /// [normalized] path relative to [root], POSIX-style (`views/post.lah`).
  String _relativeToRoot(String normalized) {
    final prefix = _rootPrefix;
    return normalized.startsWith(prefix)
        ? normalized.substring(prefix.length)
        : normalized;
  }

  String _resolve(String path) {
    if (path.startsWith('/') || RegExp(r'^[a-zA-Z]:').hasMatch(path)) {
      return path;
    }
    return '${root.path}${Platform.pathSeparator}${path.replaceAll('/', Platform.pathSeparator)}';
  }

  String _resolveFrom(String directory, String path) {
    if (path.startsWith('/') || RegExp(r'^[a-zA-Z]:').hasMatch(path)) {
      return path;
    }
    final separator = Platform.pathSeparator;
    final base = directory.replaceAll('/', separator);
    return LahgRuntime.normalizePath(
      '$base$separator${path.replaceAll('/', separator)}',
    );
  }

  String _parentOf(String path) {
    final normalized = path.replaceAll('\\', '/');
    final index = normalized.lastIndexOf('/');
    return index <= 0
        ? path
        : path.substring(0, path.length - (normalized.length - index));
  }
}

/// Security headers attached to every response served by [Lahg.serve] and
/// [Lahg.respond].
///
/// * `nosniff` — a response with a declared content type is never re-guessed
///   by the browser (stops `text/plain` sniffing into HTML/JS).
/// * `SAMEORIGIN` — the page cannot be embedded in a frame of another origin
///   (clickjacking).
/// * `strict-origin-when-cross-origin` — the full URL is only sent when
///   navigating to the same origin.
void applySecurityHeaders(HttpResponse response) {
  response.headers.set('X-Content-Type-Options', 'nosniff');
  response.headers.set('X-Frame-Options', 'SAMEORIGIN');
  response.headers.set('Referrer-Policy', 'strict-origin-when-cross-origin');
  // Which release produced this response — the traceability half of the
  // version constraint between the packages.
  response.headers.set('X-Lahg-Version', lahgServerVersion);
}

/// Whether [path] has the extension of a known web asset — the only files
/// served from an app without a `publicDir`.
bool _isWebAsset(String path) =>
    contentTypeFor(path).mimeType != 'application/octet-stream';

/// Content type for common static asset extensions.
ContentType contentTypeFor(String path) {
  final dot = path.lastIndexOf('.');
  final ext = dot < 0 ? '' : path.substring(dot + 1).toLowerCase();
  return switch (ext) {
    'html' || 'htm' => ContentType.html,
    'css' => ContentType('text', 'css', charset: 'utf-8'),
    'js' || 'mjs' => ContentType('text', 'javascript', charset: 'utf-8'),
    'json' => ContentType('application', 'json', charset: 'utf-8'),
    'txt' || 'text' => ContentType('text', 'plain', charset: 'utf-8'),
    'xml' => ContentType('text', 'xml', charset: 'utf-8'),
    'svg' => ContentType('image', 'svg+xml'),
    'png' => ContentType('image', 'png'),
    'jpg' || 'jpeg' => ContentType('image', 'jpeg'),
    'gif' => ContentType('image', 'gif'),
    'webp' => ContentType('image', 'webp'),
    'avif' => ContentType('image', 'avif'),
    'ico' => ContentType('image', 'x-icon'),
    'woff' => ContentType('font', 'woff'),
    'woff2' => ContentType('font', 'woff2'),
    'ttf' => ContentType('font', 'ttf'),
    'otf' => ContentType('font', 'otf'),
    'wasm' => ContentType('application', 'wasm'),
    'webmanifest' => ContentType('application', 'manifest+json'),
    'pdf' => ContentType('application', 'pdf'),
    'mp4' => ContentType('video', 'mp4'),
    'webm' => ContentType('video', 'webm'),
    'mp3' => ContentType('audio', 'mpeg'),
    'wav' => ContentType('audio', 'wav'),
    _ => ContentType('application', 'octet-stream'),
  };
}

/// One-liner HTTP server with automatic routing:
///
/// ```dart
/// await LahgServer(root: 'app', port: 1234).start();
/// ```
///
/// An explicit argument wins over the same setting in `config`, which wins
/// over the default.
class LahgServer {
  LahgServer({
    required Object root,
    int? port,
    String entry = 'index.html',
    bool? serveStatic,
    bool? exposeErrors,
    String? views,
    String? publicDir,
    PageDataProvider? data,
    String? clientRuntime,
    void Function(Lahg routes)? routes,
    bool methodOverride = false,
    this.idleTimeout,
    this.log = false,
    ServerConfig? config,
  }) : port = port ?? config?.port ?? 8080,
       host = config?.host ?? '127.0.0.1',
       lahg = Lahg(
         root: root,
         entry: entry,
         serveStatic: serveStatic ?? config?.serveStatic ?? true,
         exposeErrors: exposeErrors ?? config?.exposeErrors ?? false,
         views: views,
         publicDir: publicDir,
         data: data,
         clientRuntime: clientRuntime,
         methodOverride: methodOverride,
       ) {
    config?.validate();
    routes?.call(lahg);
  }

  final Lahg lahg;

  /// TCP port to bind: the `port` argument, else `config.port`, else 8080.
  final int port;

  /// Address to bind when [start] is given none: `config.host`, else
  /// loopback.
  final String host;

  /// Explicit application lifecycle: `created → initialized → starting →
  /// running → stopping → stopped`. [start] and [stop] drive it; invalid
  /// moves throw [LifecycleError] from `package:lahg_core`.
  final ApplicationLifecycle lifecycle = ApplicationLifecycle();

  /// How long an idle keep-alive connection may stay open, or `null` for the
  /// `HttpServer` default (2 minutes).
  final Duration? idleTimeout;

  /// When true, [start] and [stop] report what they are doing on stdout.
  final bool log;

  HttpServer? _server;

  /// The server started by [start], or `null` while stopped.
  HttpServer? get server => _server;

  /// Whether [start] has been called and [stop] has not.
  bool get isRunning => _server != null;

  /// Binds the port and serves every page under the root automatically.
  ///
  /// Drives [lifecycle]: first call moves `created → initialized →
  /// starting → running`; a call while already running returns the live
  /// server without rebinding; a bind failure moves to `failed`.
  Future<HttpServer> start({InternetAddress? address}) async {
    if (_server != null) return _server!; // already running: idempotent

    switch (lifecycle.state) {
      case LifecycleState.created:
        lifecycle.transition(LifecycleState.initialized);
      case LifecycleState.stopped:
        lifecycle.transition(LifecycleState.initialized);
      case LifecycleState.initialized:
        break; // ready to start
      case LifecycleState.failed:
        lifecycle.reset();
        lifecycle.transition(LifecycleState.initialized);
      case LifecycleState.starting:
      case LifecycleState.running:
      case LifecycleState.stopping:
        // A concurrent start is in flight or the state machine disagrees
        // with _server; surface it instead of double-binding.
        throw ServerError(
          'cannot start: lifecycle is ${lifecycle.state.name}',
          code: 'LAHG_CORE1201',
        );
    }

    lifecycle.transition(LifecycleState.starting);
    try {
      final server = await HttpServer.bind(address ?? host, port);
      if (idleTimeout != null) server.idleTimeout = idleTimeout!;
      _server = server;
      server.listen(lahg.serve);
      lifecycle.transition(LifecycleState.running);
      if (log) {
        stdout.writeln(
          'lahg: serving http://${server.address.host}:${server.port}',
        );
      }
      return server;
    } catch (error, stackTrace) {
      lifecycle.fail(cause: error, stackTrace: stackTrace);
      rethrow;
    }
  }

  /// Closes the server started by [start]: stops accepting connections and
  /// waits for in-flight requests to finish ([force] cuts them off instead).
  /// Safe to call when already stopped.
  Future<void> stop({bool force = false}) async {
    final server = _server;
    if (server == null) return;
    if (lifecycle.state == LifecycleState.running) {
      lifecycle.transition(LifecycleState.stopping);
    }
    _server = null;
    if (log) stdout.writeln('lahg: stopping');
    try {
      await server.close(force: force);
      if (lifecycle.state == LifecycleState.stopping) {
        lifecycle.transition(LifecycleState.stopped);
      }
    } catch (error, stackTrace) {
      lifecycle.fail(cause: error, stackTrace: stackTrace);
      rethrow;
    }
    if (log) stdout.writeln('lahg: stopped');
  }
}
