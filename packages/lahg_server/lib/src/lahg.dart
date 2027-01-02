/// High-level API: render pages and serve them over HTTP with automatic
/// routing.
///
/// Routing has three layers, resolved in this order:
///
/// 1. **code-first** — routes registered on [routes] (`..get('/x', file: ...)`,
///    `..post('/x', handler: ...)`, `..group(...)`),
/// 2. **declared in the page file** — `export const route = '/x';` inside a
///    `.lah` file, so the URL never depends on where the file lives,
/// 3. **file-based fallback** — every remaining `*.lah` page under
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
import 'package:lahg_core/lahg_core.dart'
    show LogLevel, PluginException, PluginRegistry, closestName;
import 'package:lahg_validation/lahg_validation.dart';

import 'access.dart';
import 'build_assets.dart';
import 'cache_policy.dart';
import 'context.dart';
import 'delivery.dart';
import 'errors.dart';
import 'host.dart';
import 'log.dart';
import 'middleware.dart';
import 'page_styles.dart';
import 'request.dart';
import 'routing/route.dart';
import 'rpc.dart';
import 'security.dart';
import 'server_function.dart';
import 'server_plugin.dart';
import 'service.dart';
import 'session.dart';
import 'static_files.dart';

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

/// Answers a failed request in place of the default error mapping (see
/// [Lahg.onError]); returns `null` to leave [error] to the next handler.
typedef LahgErrorHandler = FutureOr<RouteResult?> Function(
  HttpRequest request,
  Object error,
  StackTrace stackTrace,
);

/// Renders pages written in LAH, and resolves URL paths to them
/// automatically.
///
/// ```dart
/// final lahg = Lahg(root: Directory('app'));
/// final html = lahg.render();       // app/index.lah
/// server.listen(lahg.serve);        // every *.lah under app/ is a route
/// ```
class Lahg implements RouteHost, AsyncRouteHost, PageHost {
  Lahg({
    required Object root,
    this.entry = 'index.lah',
    this.serveStatic = true,
    this.exposeErrors = false,
    this.views,
    this.publicDir,
    this.data,
    this.clientRuntime,
    this.methodOverride = false,
    this.maxBodyBytes = defaultMaxBodyBytes,
    this.assetCacheControl = 'no-cache',
    this.watchFiles = true,
    this.bodyTimeout = const Duration(seconds: 30),
    this.assets,
    bool compression = true,
    bool etags = true,
    ServerLog? log,
    CssRegistry? css,
    bool cacheModules = true,
    bool optimize = true,
    this.plugins,
    bool pluginsApplied = false,
  }) : root = _anchored(root is Directory ? root : Directory('$root')),
       runtime = LahgRuntime(
         root: _anchored(root is Directory ? root : Directory('$root')),
         css: css,
         cacheModules: cacheModules,
         watchFiles: watchFiles,
         optimize: optimize,
         assets: assets?.manifest,
         plugins: plugins == null
             ? null
             : PluginPipeline(plugins, prepared: pluginsApplied),
       ),
       log = log ?? ServerLog(),
       _delivery = Delivery(compression: compression, etags: etags) {
    runtime
      ..checkServerFunction = _checkFunction
      ..checkAddress = _checkAddress;
    runtime.plugins?.onWarning = (warning) =>
        this.log.add(LogLevel.warning, 'Lahg warning: $warning');
    plugins?.log ??= (message) =>
        this.log.add(LogLevel.info, 'Lahg plugin $message');
  }

  /// [root], made absolute when it is the working directory (`.`) or climbs
  /// out of it (`../app`): normalized paths, which every lookup compares,
  /// have neither segment.
  static Directory _anchored(Directory root) =>
      root.isAbsolute ||
          !root.path
              .split(RegExp(r'[/\\]'))
              .any((segment) => segment == '.' || segment == '..')
      ? root
      : Directory(LahgRuntime.normalizePath(root.absolute.path));

  /// Directory the pages, components and assets live in.
  final Directory root;

  /// The page at `/`, and the one [render] shows when no path is given: a
  /// file in [views], or a path below [root] when it has a `/`.
  ///
  /// It can have any name, such as `home.lah`. `index.lah` is only the name
  /// that is looked for when you set none.
  final String entry;

  /// Whether [serve] also answers other files (css, js, images, fonts...)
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

  /// Largest request body the body helpers accept, in bytes, unless a call
  /// names its own `maxBytes`. Larger bodies answer `413`.
  final int maxBodyBytes;

  /// `Cache-Control` sent with static assets.
  ///
  /// The default, `no-cache`, lets browsers keep a copy but makes them ask
  /// whether it is still current (a `304` when it is) — always correct. Use
  /// something like `public, max-age=31536000, immutable` only when file
  /// names change with their content.
  final String assetCacheControl;

  /// Whether requests see changes to the files under [root].
  ///
  /// `false` is for an application whose files stay as they are while it
  /// runs, and spares each request the checks: pages, modules, stylesheets
  /// and declared routes are read once. [invalidate] makes the next request
  /// read them again. A static file that is added later is still found.
  final bool watchFiles;

  /// How long a request body may pause before its request is answered with
  /// `408`; [Duration.zero] waits forever.
  final Duration bodyTimeout;

  /// The static files of a production build, whose hashed addresses pages
  /// then use. `lahg build` provides it.
  final BuildAssets? assets;

  /// The plugins of the application, `null` when it uses none.
  ///
  /// [initialize] starts them, before anything else, and [dispose] releases
  /// them, after everything else. A registry belongs to one application.
  final PluginRegistry? plugins;

  /// Where the server reports what happens.
  final ServerLog log;

  final Delivery _delivery;

  /// The address of the static file [path] (`/logo.svg`) for code that writes
  /// HTML or headers itself; pages get it without asking. In a production
  /// build it names the content, elsewhere it is [path].
  String asset(String path) => assets?.manifest.urlOf(path) ?? path;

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
    onWarning: (warning) => log.add(LogLevel.warning, 'Lahg warning: $warning'),
    styles: _styles?.write ?? styleElement,
  );

  /// The stylesheets of the build, when it has any.
  late final PageStyles? _styles = switch (assets) {
    final assets? => switch (PageStyles(assets)) {
      final styles when !styles.isEmpty => styles,
      _ => null,
    },
    null => null,
  };

  /// CSS collected from imports and CSS-in-JS templates.
  CssRegistry get css => runtime.css;

  // -------------------------------------------------------------------------
  // Rendering
  // -------------------------------------------------------------------------

  /// Renders [path] (relative to [root], defaults to [entry]) to a complete
  /// HTML string.
  String render([String? path]) {
    final target = path ?? _entryPath;
    final file = File(_resolve(target));
    if (!file.existsSync()) {
      throw LahgException('page not found: $target');
    }
    return _renderDocument(file);
  }

  /// Page file of [render] when no path is given — [entry] inside [views]
  /// when one is configured.
  String get _entryPath {
    final path = _viewsPath;
    final name = entry.replaceAll('\\', '/');
    return path != null && !name.contains('/') ? '$path/$name' : name;
  }

  /// [entry] as an absolute path, in lower case: file names may ignore it.
  late final String _entryFile = LahgRuntime.normalizePath(
    '${root.path}/$_entryPath',
  ).toLowerCase();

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
  /// Rendering failures are mapped like in [serve] (see [onError]).
  Future<void> respond(
    HttpRequest request, {
    String? path,
    int statusCode = HttpStatus.ok,
  }) async {
    final response = request.response;
    applySecurityHeaders(response);
    try {
      await HtmlResult(render(path), status: statusCode).write(request);
    } catch (error, stackTrace) {
      await _writeFailure(request, error, stackTrace);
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

  /// Pages with an ending like `.LAH`, by their path with `.lah`: a page has
  /// the same address where file names keep case apart.
  Map<String, String> _otherEndings = const {};

  /// Files that were pages before LAHG 2.0, or their components.
  List<String> _formerPages = const [];
  static final RegExp _wasPage = RegExp(r'\.(html|jsx)$', caseSensitive: false);

  DateTime _scannedAt = DateTime(0);
  bool _scanDirty = true;

  /// Walks [root] once, remembering every file it holds and every page file
  /// among them. Repeats only when marked dirty or past [_scanTtl].
  void _rescanIfNeeded() {
    if (!_scanDirty &&
        _scannedFiles != null &&
        (!watchFiles || DateTime.now().difference(_scannedAt) < _scanTtl)) {
      return;
    }
    final base = _pageBasePrefix;
    final files = <String>{};
    final pagePaths = <String>{};
    final former = <String>[];
    final otherEndings = <String, String>{};
    _walk(root, files, <String>{});
    for (final normalized in files) {
      if (!normalized.startsWith(base)) continue;

      final relative = normalized.substring(base.length);
      if (isPrivatePath(relative, isFile: true)) continue;
      if (!normalized.toLowerCase().endsWith('.lah')) {
        if (_wasPage.hasMatch(normalized)) former.add(normalized);
        continue;
      }
      if (!normalized.endsWith('.lah')) {
        final stem = normalized.substring(0, normalized.length - 4);
        otherEndings['$stem.lah'] = normalized;
      }
      if (_isErrorPage(relative)) continue;

      pagePaths.add(normalized);
    }
    _scannedFiles = files;
    _scannedPages = pagePaths.toList()..sort();
    _otherEndings = otherEndings;
    _formerPages = former..sort();
    _scannedAt = DateTime.now();
    _scanDirty = false;
  }

  /// Collects the files below [directory] into [files].
  ///
  /// Links are followed only while they stay inside [root], and every real
  /// directory is entered once, so a link cycle ends. Tool directories
  /// (`.git`, `.dart_tool`) are skipped, and a directory that cannot be read
  /// hides its own files instead of failing every request.
  void _walk(Directory directory, Set<String> files, Set<String> visited) {
    final List<FileSystemEntity> entries;
    try {
      if (!visited.add(directory.resolveSymbolicLinksSync())) return;
      entries = directory.listSync(followLinks: false);
    } on FileSystemException {
      return;
    }
    for (final entry in entries) {
      final path = LahgRuntime.normalizePath(entry.path);
      final name = path.split('/').last;
      var type = FileSystemEntityType.notFound;
      if (entry is File) {
        type = FileSystemEntityType.file;
      } else if (entry is Directory) {
        type = FileSystemEntityType.directory;
      } else if (realRelativePath(entry.path, root.path) != null) {
        type = FileSystemEntity.typeSync(entry.path);
      }
      if (type == FileSystemEntityType.file) {
        files.add(path);
      } else if (type == FileSystemEntityType.directory &&
          name != '.git' &&
          name != '.dart_tool') {
        _walk(Directory(entry.path), files, visited);
      }
    }
  }

  /// Whether [path] is `404.lah` or `500.lah` at any level: pages that describe
  /// an error, never routes of their own.
  static bool _isErrorPage(String path) =>
      const {'404.lah', '500.lah'}.contains(path.split('/').last.toLowerCase());

  /// Forgets the cached scan of [root]: the next [pageFiles] or file
  /// resolution walks the tree again.
  ///
  /// Ordinary edits need no call — mtime covers them — and single new files
  /// are found on first request anyway. Use it after creating, deleting or
  /// moving files in bulk (build scripts, fixtures) when the next request
  /// must see all of them at once, or without [watchFiles] after any change.
  void invalidate() {
    _scanDirty = true;
    if (watchFiles) return;
    runtime.clearCache();
    _realPaths.clear();
    _declarations.clear();
    _declarationsRead = false;
  }

  /// Without [watchFiles]: where scanned files really are, by path and
  /// directory (see [realRelativePath]).
  final Map<(String, String), String?> _realPaths = {};

  bool _declarationsRead = false;

  String? _realPathOf(String file, String directory) =>
      watchFiles || !_fileSet.contains(file)
      ? realRelativePath(file, directory)
      : _realPaths.putIfAbsent((
          file,
          directory,
        ), () => realRelativePath(file, directory));

  bool _exists(File file) =>
      (!watchFiles && _wasScanned(file)) || file.existsSync();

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
  /// * `404.lah` and `500.lah` are excluded (error pages only),
  /// * private files are excluded: a segment starting with `_` or `.`, or a
  ///   `data` directory (`views/_partials/head.lah` never becomes a route).
  List<String> get pageFiles {
    _rescanIfNeeded();
    return List<String>.of(_scannedPages!);
  }

  /// All page routes under [views] (or [root]) as URL routes, sorted.
  ///
  /// * [entry] → `/`
  /// * `about.lah` → `/about`
  /// * `blog/index.lah` → `/blog`
  /// * `blog/post.lah` → `/blog/post`
  List<String> get pages =>
      (pageFiles.map(_routeOfFile).toSet().toList()..sort());

  /// The address of the page a request for [urlPath] would get, as listed in
  /// [pages]; `null` when there is no such page.
  ///
  /// A page can be reached under more than one address: `/about.lah`,
  /// `/about/` and `/views/about` all lead to `/about`, and where file names
  /// ignore case so does `/ABOUT`. Whatever decides by the address who may see
  /// a page has to look at this one, in lower case.
  String? pageAddressOf(String urlPath) {
    final file = resolvePage(urlPath);
    return file == null ? null : _routeOfFile(LahgRuntime.normalizePath(file));
  }

  /// Page files that nobody can reach, and an [entry] that is not there, as
  /// messages; empty when there are none. `LahgServer.start` prints these.
  ///
  /// Of `about.lah` and `about/index.lah`, which compete for one URL, only one
  /// is served. An `.html` page or a `.jsx` file is not, since LAHG 2.0.
  List<String> get pageConflicts {
    final byRoute = <String, List<String>>{};
    for (final file in pageFiles) {
      byRoute.putIfAbsent(_routeOfFile(file), () => <String>[]).add(file);
    }
    String stem(String file) => file.substring(0, file.lastIndexOf('.'));
    final conflicts = <String>[
      for (final file in _formerPages)
        '${_relativeToRoot(file)} is not served: pages and components are .lah '
            'files; run "lahg migrate"',
      // Without pages, as in an API, nobody has set one.
      if (entry != 'index.lah' && resolvePage('/') == null)
        'there is no page $_entryPath, which is the entry',
    ];
    for (final MapEntry(key: route, value: files) in byRoute.entries) {
      if (files.map(stem).toSet().length < 2) continue;
      final winner = resolvePage(route);
      final hidden = files.where((file) => file != winner);
      conflicts.add(
        'several page files answer $route: serving '
        '${winner == null ? 'none' : _relativeToRoot(winner)}, ignoring '
        '${hidden.map(_relativeToRoot).join(', ')}',
      );
    }
    return conflicts..sort();
  }

  /// URL route a page file maps to: [entry] → `/`, `blog/post.lah` →
  /// `/blog/post`, `blog/index.lah` → `/blog`.
  String _routeOfFile(String normalized) {
    if (normalized.toLowerCase() == _entryFile) return '/';
    var relative = normalized.startsWith(_pageBasePrefix)
        ? normalized.substring(_pageBasePrefix.length)
        : normalized;
    if (relative.toLowerCase().endsWith('.lah')) {
      relative = relative.substring(0, relative.length - 4);
    }
    if (relative.toLowerCase().endsWith('/index')) {
      relative = relative.substring(0, relative.length - '/index'.length);
    }
    return '/$relative';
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
  /// Resolution order for `/about`: `about.lah`, then `about/index.lah`. `/`
  /// maps to [entry] and `/page.lah` to itself. Paths that escape [root]
  /// never resolve. `404.lah` and `500.lah` are not public routes; pass
  /// [errorPage] to resolve them. Private paths (see [isPrivatePath]) never resolve.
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
    final lower = clean.toLowerCase();
    final candidates = lower == (prefix ?? '/').toLowerCase()
        ? <String>['/$_entryPath']
        : lower.endsWith('.lah')
        ? <String>[clean]
        : <String>['$clean.lah', '$clean/index.lah'];

    for (final candidate in candidates) {
      final file = _fileUnderRoot(candidate);
      if (file == null) continue;
      // The rules apply to the file itself, not only to its URL: links are
      // resolved first, so a link cannot give a private page a public name.
      if (!file.startsWith(_pageBasePrefix)) continue;
      final relative = file.substring(_pageBasePrefix.length);
      final real = _realPathOf(file, _pageBasePrefix);
      if (real == null) {
        if (!File(file).existsSync()) invalidate(); // deleted since the scan
        continue;
      }
      if (isPrivatePath(relative, isFile: true)) continue;
      if (isPrivatePath(real, isFile: true)) continue;
      if (!errorPage && _isErrorPage(file)) continue;
      return file;
    }
    return null;
  }

  /// Resolves a URL path to a non-page asset under [root], or `null`.
  ///
  /// With [publicDir] set, only files inside it resolve. Without it, only
  /// known web asset types (css, js, images, fonts, media, ...) do.
  ///
  /// Source files (`.lah`) are never served raw — they are either rendered as
  /// pages or must not leak to clients — and neither are `.html` and `.jsx`
  /// files, which an application does not have. Private paths
  /// never resolve either: segments starting with `_` or `.` (`.env`, `.git`,
  /// `.dart_tool`) and directories named `data` hold app-internal files
  /// that must never be downloadable even though they live under [root].
  String? resolveAsset(String urlPath) {
    if (!serveStatic) return null;
    final clean = cleanUrlPath(urlPath);
    if (clean == '/') return null;
    if (isPrivatePath(clean)) return null;
    final public = _publicPath;
    // Without a public directory the whole app tree is in reach, so only
    // known web asset types leave it: never Dart sources, databases, keys.
    if (public == null && !isWebAsset(clean)) return null;
    final file = _fileUnderRoot(public == null ? clean : '/$public$clean');
    if (file == null) return null;
    // Links resolved, the file must still be inside the directory it was asked
    // from, and still be neither private nor a source file.
    final real = _realPathOf(
      file,
      public == null ? root.path : '$_rootPrefix$public',
    );
    if (real == null) {
      if (!File(file).existsSync()) invalidate(); // deleted since the scan
      return null;
    }
    if (isPrivatePath(real) || isSourceFile(real) || isSourceFile(file)) {
      return null;
    }
    if (public == null && !isWebAsset(real)) return null;
    return file;
  }

  /// Serves [request] through the middleware pipeline (see [use]) and then
  /// the routing layers, each only for the methods it answers:
  ///
  /// 1. **code-first** routes, then routes **declared** in page files —
  ///    `params` and `query` are passed to the page as props,
  /// 2. **file-based fallback** — any remaining page under [views],
  /// 3. **static assets**.
  ///
  /// When none of them answers:
  ///
  /// * the path exists for other methods → `405` with `Allow`, or `204` with
  ///   `Allow` for `OPTIONS`,
  /// * a method neither HTTP's common set nor any route knows → `501`,
  /// * otherwise → the app's `404.lah`, else `Not Found`.
  ///
  /// `HEAD` is answered like `GET`, without the body. Failures are mapped as
  /// described at [onError]. The response is always closed here, and this
  /// method never throws.
  Future<void> serve(HttpRequest request) async {
    final context = request.context..attachServices(read);
    _serving.add(context);
    final clock = Stopwatch()..start();
    try {
      await context.run(() => _serve(request), log: log);
    } finally {
      _serving.remove(context);
    }
    if (log.isJson) {
      log.request(context, request.response.statusCode, clock.elapsed);
    }
  }

  /// Contexts of the requests being answered right now.
  final Set<LahgContext> _serving = {};

  /// Tells every running request that nobody waits for it any more (see
  /// [LahgContext.isCancelled]). Called when the server stops.
  void cancelRequests() {
    for (final context in _serving.toList()) {
      context.cancel();
    }
  }

  Future<void> _serve(HttpRequest request) async {
    try {
      applySecurityHeaders(request.response);
      request.response.headers.set('X-Request-Id', request.context.id);
      request
        ..maxBodyBytes = maxBodyBytes
        ..bodyTimeout = bodyTimeout;
      _delivery.attach(request);
      if (assets?.manifest.originalOf(request.uri.path) case final original?) {
        request.aliasOf = original;
      }
      if (methodOverride) await _applyMethodOverride(request);
      for (final hook in _extensions.requestHooks) {
        hook(request);
      }
      if (!await _serveStyles(request)) {
        await runMiddleware(
          _extensions.middleware.isEmpty
              ? _middleware
              : [..._extensions.middleware, ..._middleware],
          request,
          () => _route(request),
        );
      }
    } catch (error, stackTrace) {
      await _writeFailure(request, error, stackTrace);
    }
    try {
      await request.response.close();
    } catch (error) {
      // The client left, or a body did not match its Content-Length: there is
      // nobody to answer any more.
      log.add(
        LogLevel.warning,
        'Lahg connection error: $error',
        request: request.context,
        error: error,
      );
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

  final List<LahgErrorHandler> _errorHandlers = <LahgErrorHandler>[];

  /// Registers a handler for failures no middleware caught: handlers, page
  /// rendering, middleware itself.
  ///
  /// ```dart
  /// lahg.onError((request, error, stackTrace) =>
  ///     error is QuotaExceeded ? const JsonResult({'error': 'quota'}, status: 429) : null);
  /// ```
  ///
  /// Handlers are asked in registration order; the first non-null result is
  /// the answer. Without one — or if a handler itself fails — the default
  /// mapping applies: [ApiException] to its status with a JSON envelope,
  /// [NotFoundException] to the app's 404 page, anything else to its
  /// `500.lah`, or plain `Internal Server Error`.
  void onError(LahgErrorHandler handler) => _errorHandlers.add(handler);

  // -------------------------------------------------------------------------
  // Sessions
  // -------------------------------------------------------------------------

  /// Gives every request a `context.session` and protects state-changing
  /// requests against CSRF (see [SessionManager] and [CsrfProtection]).
  ///
  /// Call it after `cors()` and before anything that asks who the caller is.
  /// The middleware loads the session, checks CSRF, then sets
  /// `context.principal`.
  void useSessions(SessionManager sessions) => use(sessions.middleware);

  // -------------------------------------------------------------------------
  // Application services
  // -------------------------------------------------------------------------

  final List<_Provided> _provided = [];
  final Map<Type, _Provided> _ready = {};
  Future<void>? _initializing;

  /// Registers a service that lives as long as the server: a database, a
  /// mail client, a repository.
  ///
  /// ```dart
  /// lahg
  ///   ..provide<Database>((_) async {
  ///     final db = await PostgresDatabase.open(PostgresConfig.fromEnv());
  ///     return db;
  ///   }, dispose: (db) => db.close())
  ///   ..provide<Notes>((app) => Notes(app.read<Database>()));
  /// ```
  ///
  /// `LahgServer.start` creates the services in this order before it accepts
  /// connections, and `stop` disposes them in reverse once the last request
  /// is answered. If one fails to start, those before it are disposed and
  /// the server does not come up. Handlers get them with
  /// `context.read<Database>()`.
  ///
  /// Without `LahgServer`, call [initialize] and [dispose] yourself.
  void provide<T extends Object>(
    FutureOr<T> Function(Lahg app) create, {
    FutureOr<void> Function(T service)? dispose,
  }) {
    if (_provided.any((provided) => provided.type == T)) {
      throw LahgException('a service of type $T is already provided');
    }
    if (_initializing != null || _startingPlugins != null) {
      throw LahgException('provide $T before the server starts');
    }
    _provided.add(_Service<T>(create, dispose));
  }

  /// What the plugins added; empty while they are not running.
  late _Extensions _extensions = _Extensions(this);
  Future<void>? _startingPlugins;

  /// The service registered as [T]. Throws a [LahgException] when there is
  /// none, or when it has not been created yet.
  T read<T extends Object>() {
    final provided = _ready[T];
    if (provided is _Service<T>) return provided.value!;
    throw LahgException(
      _provided
              .followedBy(_extensions.provided)
              .any((provided) => provided.type == T)
          ? 'service $T is not created yet: provide it earlier'
          : 'no service of type $T: register it with lahg.provide<$T>()',
    );
  }

  /// Starts the [plugins], once. [initialize] does it too; on its own it lets
  /// pages be read — which plugins may change — before any service exists.
  Future<void> initializePlugins() => _startingPlugins ??= _startPlugins();

  Future<void> _startPlugins() async {
    final plugins = this.plugins;
    if (plugins == null) return;
    try {
      await plugins.initialize();
      for (final plugin in plugins.active<ServerPlugin>()) {
        final id = plugin.info.id;
        _extensions.plugin = id;
        try {
          plugin.install(_extensions);
        } catch (error, stackTrace) {
          throw PluginException(
            'plugin "$id" cannot be added to the server: '
            '${error is LahgException ? error.message : error}',
            code: PluginException.initialization,
            pluginId: id,
            cause: error,
            stackTrace: stackTrace,
          );
        } finally {
          _extensions.plugin = null;
        }
      }
      _delivery.beforeSend.addAll(_extensions.responseHooks);
    } catch (_) {
      await _stopPlugins();
      rethrow;
    }
  }

  Future<void> _stopPlugins() async {
    _extensions = _Extensions(this);
    _delivery.beforeSend.clear();
    try {
      await plugins?.dispose();
    } catch (error, stackTrace) {
      _log('disposing plugins failed', error, stackTrace);
    }
    _startingPlugins = null;
  }

  /// Starts the [plugins] and creates the services registered with
  /// [provide], once.
  Future<void> initialize() => _initializing ??= _initialize();

  Future<void> _initialize() async {
    try {
      await initializePlugins();
      for (final provided in [..._extensions.provided, ..._provided]) {
        await provided.start(this);
        _ready[provided.type] = provided;
      }
      for (final plugin
          in plugins?.active<ServerPlugin>() ?? const <ServerPlugin>[]) {
        await plugin.onStart(this);
        _extensions.running.add(plugin);
      }
    } catch (_) {
      await dispose();
      rethrow;
    }
  }

  /// Disposes the created services, last one first, and then the [plugins].
  /// One that fails is reported and does not keep the others open.
  Future<void> dispose() async {
    for (final plugin in _extensions.running.reversed.toList()) {
      _extensions.running.remove(plugin);
      try {
        await plugin.onStop(this);
      } catch (error, stackTrace) {
        _log('stopping plugin "${plugin.info.id}" failed', error, stackTrace);
      }
    }
    for (final provided in _ready.values.toList().reversed) {
      _ready.remove(provided.type);
      try {
        await provided.stop();
      } catch (error, stackTrace) {
        _log('disposing ${provided.type} failed', error, stackTrace);
      }
    }
    await _stopPlugins();
    _initializing = null;
  }

  /// The routing body itself, reached once every middleware has called `next`.
  Future<void> _route(HttpRequest request) async {
    final method = request.effectiveMethod;
    if (method == 'OPTIONS' && request.uri.path == '*') {
      // "OPTIONS *" asks about the server, not about a resource.
      return _writeOptions(request, _knownMethods);
    }
    final path = request.normalizedPath;
    _refreshDeclared();

    // The lahg client runtime itself, ahead of routing: it is infrastructure,
    // not a page, and must answer even when it has not been built yet.
    if (method == 'GET' || method == 'HEAD') {
      if (path.startsWith('/_lahg/')) {
        if (assets?.files[path] case final script?) {
          return _serveAsset(
            request,
            '${assets!.directory}/${script.file}',
            path,
          );
        }
      }
      if (path == clientRuntimeUrl) return _serveClientRuntime(request);
    }

    // The RPC dispatcher door, also ahead of routing: one URL for every
    // action (`{"name": ..., "args": {...}}`). The per-name door
    // (/_lahg/rpc/<name>) is an ordinary registered route and resolves below.
    if (path == rpcDispatcherUrl && method == 'POST') {
      return _rpc.serveDispatch(request);
    }

    final resolution = routes.resolve(path, method);
    if (resolution.match case final match?) {
      request.context.matched(match);
      return runMiddleware(
        match.route.middleware,
        request,
        () => match.route.handle(request, match.params),
      );
    }

    final target = request.aliasOf ?? request.uri.path;
    final page = resolvePage(target);
    final asset = page == null ? resolveAsset(target) : null;
    if (method == 'GET' || method == 'HEAD') {
      if (page != null) {
        return writePage(
          request,
          _relativeToRoot(LahgRuntime.normalizePath(page)),
          const {},
        );
      }
      if (asset != null) return _serveAsset(request, asset, path);
    }

    // What plugins offer, where the application has nothing of its own.
    final offered = _extensions.routes.resolve(path, method);
    if (offered.match case final match?) {
      request.context.matched(match);
      return runMiddleware(
        match.route.middleware,
        request,
        () => match.route.handle(request, match.params),
      );
    }

    // Nobody answers this method: what would the path have accepted?
    final allowed = <String>{
      ...resolution.allowed,
      ...offered.allowed,
      if (page != null || asset != null || path == clientRuntimeUrl) 'GET',
      if (path == rpcDispatcherUrl) 'POST',
    };
    if (allowed.contains('GET')) allowed.add('HEAD');
    if (method == 'OPTIONS' && allowed.isNotEmpty) {
      return _writeOptions(request, allowed);
    }
    if (!_knownMethods.contains(method)) {
      if (_wantsJson(request)) {
        throw ApiException(
          status: HttpStatus.notImplemented,
          code: 'not_implemented',
          message: 'Not Implemented',
        );
      }
      return const TextResult(
        'Not Implemented',
        status: HttpStatus.notImplemented,
      ).write(request);
    }
    if (allowed.isNotEmpty) {
      final headers = {
        HttpHeaders.allowHeader: (allowed.toList()..sort()).join(', '),
      };
      if (_wantsJson(request)) {
        throw ApiException(
          status: HttpStatus.methodNotAllowed,
          code: 'method_not_allowed',
          message: 'Method Not Allowed',
          headers: headers,
        );
      }
      return TextResult(
        'Method Not Allowed',
        status: HttpStatus.methodNotAllowed,
        headers: headers,
      ).write(request);
    }
    // Anything else under the RPC prefix is an action nobody registered —
    // answered as JSON (the caller is a machine), never as an HTML page.
    if (path.startsWith(rpcPrefix)) {
      throw ApiException(
        status: HttpStatus.notFound,
        code: 'unknown_action',
        message: 'no RPC action is registered under this name',
      );
    }
    throw NotFoundException();
  }

  /// Methods the server knows how to refuse; anything else is `501` unless a
  /// route answers it.
  static const Set<String> _knownMethods = {
    'DELETE',
    'GET',
    'HEAD',
    'OPTIONS',
    'PATCH',
    'POST',
    'PUT',
  };

  static Future<void> _writeOptions(HttpRequest request, Set<String> methods) {
    final allow = {...methods, 'OPTIONS'}.toList()..sort();
    return EmptyResult(headers: {HttpHeaders.allowHeader: allow.join(', ')})
        .write(request);
  }

  /// Answers a request for the styles of a page. What a middleware refuses, a
  /// page before signing in for example, may contain them nevertheless, so they
  /// are not asked.
  Future<bool> _serveStyles(HttpRequest request) async {
    final styles = _styles;
    if (styles == null || request.method != 'GET' && request.method != 'HEAD') {
      return false;
    }
    final path = request.aliasOf ?? styles.currentOf(request.uri.path);
    if (path == null || !path.startsWith(BuildAssets.stylesPath)) return false;
    final file = '${assets!.directory}/${assets!.files[path]!.file}';
    await _serveAsset(request, file, path);
    return true;
  }

  /// Sends the static [file] that is written as [path] in the source.
  Future<void> _serveAsset(HttpRequest request, String file, String path) {
    final digest = assets?.files[path]?.sha256.substring(0, 32);
    if (request.aliasOf == null) {
      return sendFile(
        request,
        file,
        cacheControl: path.startsWith('/_lahg/')
            ? 'no-cache'
            : assetCacheControl,
        digest: digest,
      );
    }
    // Its content is part of this address, so browsers may keep it. The
    // session middleware marks every answer of a visitor it knows as private;
    // that has to stay, but asking again each time does not.
    final headers = request.response.headers;
    final set = headers.value(HttpHeaders.cacheControlHeader);
    if (set == null || set == const CachePolicy.revalidate().header) {
      headers.set(
        HttpHeaders.cacheControlHeader,
        set == null && !CachePolicy.isPersonal(request)
            ? _immutable.header
            : _privateImmutable.header,
      );
    }
    return sendFile(
      request,
      file,
      cacheControl: assetCacheControl,
      digest: digest,
    );
  }

  static const _immutable = CachePolicy.public(
    maxAge: Duration(days: 365),
    immutable: true,
  );
  static const _privateImmutable = CachePolicy.private(
    maxAge: Duration(days: 365),
    immutable: true,
  );

  /// Answers [clientRuntimeUrl]: the compiled runtime when it exists, or a
  /// 404 that names the build command when it does not — never a silent
  /// failure that leaves the page wondering why nothing responds.
  Future<void> _serveClientRuntime(HttpRequest request) async {
    final path = clientRuntime;
    if (path != null && File(path).existsSync()) {
      return sendFile(request, path, cacheControl: 'no-cache');
    }
    if (path != null) {
      log.add(LogLevel.error, 'Lahg: client runtime missing at $path');
    }
    return TextResult(
      path == null
          ? 'Not Found'
          : 'lahg client runtime is not built\n'
                'run "dart run build.dart" in packages/lahg_render\n',
      status: HttpStatus.notFound,
    ).write(request);
  }

  // -------------------------------------------------------------------------
  // Code-first routes
  // -------------------------------------------------------------------------

  /// [RouteHost]: renders the page file at [file] (relative to [root]) with
  /// the route [params] and request [query] as props of the default export,
  /// plus whatever [data] returns for this page (database rows, config, ...).
  ///
  /// It receives the dynamic segments: `function Post({ params })`.
  @override
  String renderPage(
    String file,
    Map<String, String> params,
    Map<String, String> query,
  ) {
    final target = File(_resolve(file));
    if (!_exists(target)) {
      if (_wasScanned(target)) invalidate(); // deleted since the scan
      throw NotFoundException('page not found: $file');
    }
    LahgHost.current?.rendering(LahgContext.current, file);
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
    return _withClientRuntime(compiler.renderResult(target, props: props).html);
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
    if (!_exists(target)) {
      if (_wasScanned(target)) invalidate(); // deleted since the scan
      throw NotFoundException('page not found: $file');
    }
    LahgHost.current?.rendering(LahgContext.current, file);
    final result = await compiler.renderResultAsync(
      target,
      props: await _propsOf(file, params, query),
    );
    return _withClientRuntime(result.html);
  }

  Future<Map<String, Object?>> _propsOf(
    String file,
    Map<String, String> params,
    Map<String, String> query,
  ) async => {
    'csrfToken': ?LahgContext.current?.sessionOrNull?.csrfToken,
    ...?await _dataOf(file, params, query),
    // Reserved: request data always wins over provider values.
    'params': params,
    'query': query,
  };

  /// What [data] returns for the page [file]. An [ApiException] it throws is
  /// marked as one of a page.
  Future<Map<String, Object?>?> _dataOf(
    String file,
    Map<String, String> params,
    Map<String, String> query,
  ) async {
    try {
      return await data?.call(file, params, query);
    } on ApiException catch (error) {
      _failedPages[error] = true;
      rethrow;
    }
  }

  /// The exceptions that [data] threw for a page.
  static final Expando<bool> _failedPages = Expando();

  /// Renders the page [file] as the answer to [request].
  ///
  /// When [data] returns a [Deferred] value, everything above the place that
  /// shows it is sent first, and the rest as the values arrive. Status and
  /// headers are then fixed before the page is complete: a failure further
  /// down breaks the transfer off, which the client notices, instead of
  /// becoming an error page.
  @override
  Future<void> writePage(
    HttpRequest request,
    String file,
    Map<String, String> params,
  ) async {
    final query = request.query;
    if (request.method == 'HEAD' || data == null) {
      return HtmlResult(await renderPageAsync(file, params, query))
          .write(request);
    }
    final target = File(_resolve(file));
    if (!_exists(target)) {
      if (_wasScanned(target)) invalidate(); // deleted since the scan
      throw NotFoundException('page not found: $file');
    }
    LahgHost.current?.rendering(LahgContext.current, file);
    final props = await _propsOf(file, params, query);
    if (!props.values.any((value) => value is Deferred)) {
      final result = await compiler.renderResultAsync(target, props: props);
      return HtmlResult(_withClientRuntime(result.html)).write(request);
    }

    final context = request.context;
    final response = request.response;
    GzipPieces? gzip;
    var started = false;
    var hasRuntime = false;
    var interactive = false;
    final whole = await compiler.renderStreamed(
      target,
      props: props,
      write: (html, {required last}) async {
        if (!started) {
          started = true;
          response
            ..bufferOutput = false
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.html
            ..headers.contentLength = -1;
          CachePolicy.apply(request);
          Delivery.announce(request);
          if (_delivery.compresses(request)) {
            response.headers.set(HttpHeaders.contentEncodingHeader, 'gzip');
            gzip = GzipPieces();
          }
          final head = _withClientRuntime(html);
          hasRuntime = head.length != html.length;
          html = LahgHost.current?.document(request, head) ?? head;
        } else {
          interactive = interactive || html.contains(clientRuntimeMarker);
        }
        if (last && interactive && !hasRuntime && clientRuntime != null) {
          // Nothing in the first piece asked for it.
          final end = html.lastIndexOf('</body>');
          html =
              '${html.substring(0, end)}${_runtimeTags(html)}\n'
              '${html.substring(end)}';
        }
        final bytes = utf8.encode(html);
        response.add(gzip?.add(bytes) ?? bytes);
        if (last) {
          if (gzip != null) response.add(gzip!.close());
        } else {
          // Waits for a slow client, so at most one piece is in memory.
          await response.flush();
          if (context.isCancelled) {
            throw ApiException(
              status: HttpStatus.serviceUnavailable,
              code: 'cancelled',
              message: 'the request was cancelled',
            );
          }
        }
      },
    );
    if (whole != null) {
      await HtmlResult(_withClientRuntime(whole.html)).write(request);
    }
  }

  /// Registers a page route in code (highest precedence):
  /// `lahg.get('/tentang', file: 'views/tentang.lah')` — or a hand-written
  /// GET endpoint with `handler:`.
  ///
  /// `middleware` runs around this route only; `metadata` is readable through
  /// `request.context.route`. Every registration method takes both.
  RouteTable get(
    String pattern, {
    String? file,
    RouteHandler? handler,
    List<LahgMiddleware> middleware = const [],
    Map<String, Object?> metadata = const {},
  }) => routes.get(
    pattern,
    file: file,
    handler: handler,
    middleware: middleware,
    metadata: metadata,
  );

  /// Registers [handler] for exactly [methods].
  RouteTable route(
    String pattern, {
    required Set<String> methods,
    required RouteHandler? handler,
    List<LahgMiddleware> middleware = const [],
    Map<String, Object?> metadata = const {},
  }) => routes.route(
    pattern,
    methods: methods,
    handler: handler,
    middleware: middleware,
    metadata: metadata,
  );

  /// Registers a POST route with a hand-written [handler]:
  /// `lahg.post('/masuk', handler: (request, params) => ...)`.
  RouteTable post(
    String pattern, {
    RouteHandler? handler,
    Set<String>? methods,
    List<LahgMiddleware> middleware = const [],
    Map<String, Object?> metadata = const {},
  }) => routes.post(
    pattern,
    handler: handler,
    methods: methods,
    middleware: middleware,
    metadata: metadata,
  );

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

  /// Registers a server function: typed and validated input, an explicit
  /// [access] rule and any JSON value as the answer. See [ServerFunction].
  ///
  /// It is called like an action of [rpc] — `rpc('name', args)`,
  /// `service('group').name(args)` or the endpoints below `/_lahg/rpc` — and
  /// shares its names.
  void serverFunction<T>(
    String name, {
    required Access access,
    required Validator<T> input,
    required FutureOr<Object?> Function(LahgContext context, T input) handler,
  }) {
    _rpc.registerFunction(
      ServerFunction<T>(name, access: access, input: input, handler: handler),
    );
    post(
      '$rpcPrefix$name',
      handler: (request, params) async {
        await _rpc.serveNamed(request, name);
        return const WrittenResult();
      },
    );
  }

  /// What to say about a page that calls the server function [name], or
  /// `null` when there is one, or a route of its own for the address.
  String? _checkFunction(String name) {
    if (_rpc.contains(name)) return null;
    if (routes.resolve('$rpcPrefix$name', 'POST').match != null) return null;
    final close = closestName(name, _rpc.names);
    return 'there is no server function ${jsonEncode(name)}'
        '${close == null ? '' : ', did you mean "$close"?'}';
  }

  /// What to say about a page that opens [address], such as `/tasks/:id`,
  /// with `cycle.navigator`, or `null` when something answers there.
  String? _checkAddress(String address) {
    final end = address.indexOf(RegExp('[?#]'));
    final written = end < 0 ? address : address.substring(0, end);
    final path = cleanUrlPath(written);
    try {
      _refreshDeclared();
    } on LahgException {
      return null; // every request says what is wrong with the routes
    }
    // A place such as `:id` is a segment like any other to a pattern.
    if (routes.resolve(path, 'GET').match != null ||
        resolvePage(written) != null ||
        resolveAsset(written) != null ||
        _extensions.routes.resolve(path, 'GET').match != null) {
      return null;
    }
    final close = closestName(path, [
      for (final known in {...pages, ...routes.patterns})
        if (known != '/') known,
    ]);
    return 'there is no page ${jsonEncode(path)}'
        '${close == null ? '' : ', did you mean "$close"?'}';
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
  RouteTable put(
    String pattern, {
    RouteHandler? handler,
    List<LahgMiddleware> middleware = const [],
    Map<String, Object?> metadata = const {},
  }) => routes.put(
    pattern,
    handler: handler,
    middleware: middleware,
    metadata: metadata,
  );

  /// Registers a PATCH route with a hand-written [handler].
  RouteTable patch(
    String pattern, {
    RouteHandler? handler,
    List<LahgMiddleware> middleware = const [],
    Map<String, Object?> metadata = const {},
  }) => routes.patch(
    pattern,
    handler: handler,
    middleware: middleware,
    metadata: metadata,
  );

  /// Registers a DELETE route with a hand-written [handler].
  RouteTable delete(
    String pattern, {
    RouteHandler? handler,
    List<LahgMiddleware> middleware = const [],
    Map<String, Object?> metadata = const {},
  }) => routes.delete(
    pattern,
    handler: handler,
    middleware: middleware,
    metadata: metadata,
  );

  /// Replaces the automatic `OPTIONS` answer of a path.
  RouteTable options(
    String pattern, {
    RouteHandler? handler,
    List<LahgMiddleware> middleware = const [],
    Map<String, Object?> metadata = const {},
  }) => routes.options(
    pattern,
    handler: handler,
    middleware: middleware,
    metadata: metadata,
  );

  /// Registers a route for every method (`OPTIONS` stays automatic).
  RouteTable any(
    String pattern, {
    RouteHandler? handler,
    List<LahgMiddleware> middleware = const [],
    Map<String, Object?> metadata = const {},
  }) => routes.any(
    pattern,
    handler: handler,
    middleware: middleware,
    metadata: metadata,
  );

  /// Registers a redirect; `:param` placeholders in [to] are filled from the
  /// matched route. [to] must stay on this site unless [allowExternal] is set.
  RouteTable redirect(
    String pattern, {
    required String to,
    int status = HttpStatus.found,
    bool allowExternal = false,
  }) => routes.redirect(
    pattern,
    to: to,
    status: status,
    allowExternal: allowExternal,
  );

  /// Registers a group of routes sharing a [prefix] and [middleware]:
  /// `lahg.group('/admin', (a) => a..get('/dashboard', file: 'views/admin/home.lah'))`.
  ///
  /// The middleware covers routes registered in the group, not page files
  /// under the same URL (see [RouteTable.group]).
  RouteTable group(
    String prefix,
    void Function(RouteGroup routes) build, {
    List<LahgMiddleware> middleware = const [],
  }) => routes.group(prefix, build, middleware: middleware);

  /// Registers a JSON API under [prefix]: a [group] whose every failure is
  /// JSON as well — unknown paths, wrong methods and unexpected errors
  /// included — instead of the site's error pages.
  ///
  /// ```dart
  /// lahg.api('/api', (api) => api
  ///   ..get('/notes/:id', handler: (request, params) async {
  ///     final id = request.context.validParams(noteId)['id']! as int;
  ///     return JsonResult(await notes.find(id) ?? (throw ApiException.notFound()));
  ///   }),
  ///   middleware: [authorize(Access.authenticated)]);
  /// ```
  ///
  /// The [middleware] covers the routes registered here; an unknown path
  /// under [prefix] answers `404` to everybody.
  RouteTable api(
    String prefix,
    void Function(RouteGroup routes) build, {
    List<LahgMiddleware> middleware = const [],
  }) {
    _apiPrefixes.add(cleanUrlPath(prefix));
    return group(prefix, build, middleware: middleware);
  }

  final Set<String> _apiPrefixes = {};

  /// Whether a failure of [request] is answered with JSON.
  bool _wantsJson(HttpRequest request) {
    final path = cleanUrlPath(request.uri.path);
    if (_isRpc(path)) return true;
    if (_apiPrefixes.any((api) => path == api || path.startsWith('$api/'))) {
      return true;
    }
    final accept = request.headers.value(HttpHeaders.acceptHeader) ?? '';
    return accept.contains('application/json') && !accept.contains('text/html');
  }

  static bool _isRpc(String path) =>
      path == rpcDispatcherUrl || path.startsWith(rpcPrefix);

  // -------------------------------------------------------------------------
  // Declared routes (`export const route = '/x'` inside a page file)
  // -------------------------------------------------------------------------

  /// Routes declared inside `.lah` page files, re-scanned whenever one of
  /// those files changes on disk.
  List<Route> get declaredRoutes {
    _refreshDeclared();
    return List.unmodifiable(_declaredCache);
  }

  /// Per page file: the modification time it was read at and what it declared.
  final Map<String, ({int stamp, List<DeclaredRoute> routes})> _declarations =
      {};
  List<Route> _declaredCache = const <Route>[];
  bool _declaredStale = true;

  /// Re-reads the declarations (see [ModuleMetadata]) of every `.lah` page
  /// whose mtime changed and pushes the result into [routes].
  ///
  /// Throws a [LahgException] for an invalid or conflicting declaration, and
  /// keeps throwing until it is fixed.
  void _refreshDeclared() {
    if (!watchFiles && _declarationsRead && !_declaredStale) return;
    // Content edits are picked up per request: a file's modification time
    // decides whether the declarations are re-read. A file that vanished
    // under the scan is dropped — and refreshes the scan — instead of
    // throwing.
    final present = <String>{};
    for (final file in pageFiles) {
      final stamp = _mtimeOrNull(file);
      if (stamp == null) continue;
      present.add(file);
      final known = _declarations[file];
      if (known != null && known.stamp == stamp) continue;
      _declarations[file] = (
        stamp: stamp,
        routes: _readDeclarations(file, known?.routes ?? const []),
      );
      _declaredStale = true;
    }
    final before = _declarations.length;
    _declarations.removeWhere((file, _) => !present.contains(file));
    if (_declarations.length != before) _declaredStale = true;
    if (!_declaredStale) return;

    final found = <Route>[
      for (final file in _declarations.keys.toList()..sort())
        for (final declared in _declarations[file]!.routes)
          PageRoute(
            declared.pattern,
            file: declared.file ?? _relativeToRoot(file),
            host: this,
          )..declaredIn = _relativeToRoot(file),
    ];
    routes.replaceDeclared(found);
    _declaredCache = found;
    _declaredStale = false;
    _declarationsRead = true;
  }

  /// Declarations of one page [file].
  ///
  /// A file that does not even parse keeps its [previous] routes: one broken
  /// page must not take the rest of the site down, and requesting it reports
  /// the syntax error.
  List<DeclaredRoute> _readDeclarations(
    String file,
    List<DeclaredRoute> previous,
  ) {
    try {
      return ModuleMetadata.parse(runtime.readSource(file), file: file).routes;
    } on LahgException catch (error) {
      throw LahgException(
        '${_relativeToRoot(file)}: ${error.message}',
        span: error.span,
        file: file,
      );
    } on PluginException {
      rethrow;
    } on FileSystemException {
      return previous; // vanished or unreadable; its page says so
    } catch (error) {
      log.add(
        LogLevel.error,
        'Lahg: ${_relativeToRoot(file)} does not parse: $error',
        error: error,
      );
      return previous;
    }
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

  // -------------------------------------------------------------------------
  // Errors
  // -------------------------------------------------------------------------

  /// Writes the response for a failed request (see [onError]). Never throws —
  /// the connection always gets an answer.
  Future<void> _writeFailure(
    HttpRequest request,
    Object error,
    StackTrace stackTrace,
  ) async {
    for (final handler in _errorHandlers.followedBy(
      _extensions.errorHandlers,
    )) {
      try {
        final result = await handler(request, error, stackTrace);
        if (result == null) continue;
        _discardPartial(request.response);
        await result.write(request);
        return;
      } catch (failure, trace) {
        // Report it and fall back: a failing handler must not loop into
        // itself.
        _log('error handler failed', failure, trace);
        break;
      }
    }

    // As a handler would have thrown it itself.
    if (error is ValidationException) {
      error = ApiException.validation(error.errors);
    }
    var logged = false;
    try {
      _discardPartial(request.response);
      final id = request.context.id;
      logged = true;
      if (error is ApiException) {
        log.add(
          LogLevel.warning,
          'Lahg API error: $error [$id]',
          request: request.context,
          error: error,
        );
      } else if (error is! NotFoundException) {
        _log('error [$id]', error, stackTrace);
      }
      // Somebody who opens a page that is not there gets a page as well.
      final isMissingPage =
          error is ApiException &&
          error.status == HttpStatus.notFound &&
          _failedPages[error] == true;
      final RouteResult result;
      if (error is ApiException && !isMissingPage || _wantsJson(request)) {
        final answer = ApiException.from(error);
        result = JsonResult(
          {
            if (_isRpc(cleanUrlPath(request.uri.path))) 'success': false,
            'error': {
              ...answer.toJson(),
              if (exposeErrors && !identical(answer, error))
                'debug': _describe(error),
            },
          },
          status: answer.status,
          headers: answer.headers,
        );
      } else if (error is NotFoundException || isMissingPage) {
        result =
            await _errorPage(HttpStatus.notFound) ??
            const TextResult('Not Found', status: HttpStatus.notFound);
      } else {
        final status = statusOf(error);
        final hosted = await LahgHost.current?.failed(
          request,
          error,
          stackTrace,
        );
        result = hosted != null
            ? hosted
            : exposeErrors
            ? TextResult('Lahg error: ${_describe(error)}', status: status)
            : await _errorPage(status) ??
                  await _errorPage(
                    HttpStatus.internalServerError,
                    as: status,
                  ) ??
                  TextResult(
                    status == HttpStatus.internalServerError
                        ? 'Internal Server Error'
                        : ApiException.from(error).message,
                    status: status,
                  );
      }
      await result.write(request);
    } catch (_) {
      // Part of the body is already on its way. Ending it normally would
      // present a truncated answer as complete, so break the transfer.
      if (!logged) {
        _log('error [${request.context.id}]', error, stackTrace);
      }
      await _abort(request, error);
    }
  }

  /// The app's own page for [status] (`404.lah`, `500.lah`, ...), or `null`
  /// when it has none or the page itself fails — which is logged, and answered
  /// with plain text rather than another error page. The answer has the status
  /// [as] when given.
  Future<HtmlResult?> _errorPage(int status, {int? as}) async {
    try {
      final page = resolvePage('/$status', errorPage: true);
      if (page == null) return null;
      LahgHost.current?.rendering(
        LahgContext.current,
        _relativeToRoot(LahgRuntime.normalizePath(page)),
      );
      return HtmlResult(
        await _renderErrorPage(page),
        status: as ?? status,
        // May contain the visitor's CSRF token.
        headers: {
          if (LahgContext.current?.sessionOrNull?.exists ?? false)
            HttpHeaders.cacheControlHeader: 'private, no-cache',
        },
      );
    } catch (error, stackTrace) {
      _log('error page $status failed', error, stackTrace);
      return null;
    }
  }

  /// Renders the error page [page] with what [data] returns for it, as it does
  /// for others. That may be what has just failed: the page is then shown
  /// without.
  Future<String> _renderErrorPage(String page) async {
    final file = File(page);
    if (data != null) {
      final name = _relativeToRoot(LahgRuntime.normalizePath(page));
      try {
        final query = LahgContext.current?.request.query ?? const {};
        final result = await compiler.renderResultAsync(
          file,
          props: await _propsOf(name, const {}, query),
        );
        return _withClientRuntime(result.html);
      } catch (error, stackTrace) {
        _log('$name is shown without its data', error, stackTrace);
      }
    }
    return _renderDocumentAsync(file);
  }

  /// Drops headers describing the body that will not be sent after all.
  /// Throws when the response has already started.
  static void _discardPartial(HttpResponse response) {
    response.statusCode = HttpStatus.internalServerError;
    response.headers.contentLength = -1;
    for (final name in const [
      HttpHeaders.cacheControlHeader,
      HttpHeaders.contentEncodingHeader,
      HttpHeaders.etagHeader,
      HttpHeaders.expiresHeader,
      HttpHeaders.lastModifiedHeader,
      HttpHeaders.locationHeader,
      'content-disposition',
    ]) {
      response.headers.removeAll(name);
    }
  }

  Future<void> _abort(HttpRequest request, Object error) async {
    final response = request.response;
    // With a Content-Length the client can tell a short body by itself — and
    // a complete one (a middleware failed after it) must still arrive.
    if (response.headers.contentLength >= 0) return;
    log.add(
      LogLevel.error,
      'Lahg: response aborted after ${error.runtimeType}',
      request: request.context,
    );
    try {
      // dart:io drops the connection when a body stream fails.
      await response.addStream(Stream<List<int>>.error(error));
    } catch (_) {
      // Expected: that is the failure reported back.
    }
  }

  /// Full detail for the server log; clients never see it unless
  /// [exposeErrors]. A [LahgException] describes itself, anything else is a
  /// defect whose stack trace is needed.
  void _log(String what, Object error, StackTrace stackTrace) {
    var message = 'Lahg $what: ${_describe(error)}';
    if (diagnosticOf(error)
        case Diagnostic(:final file?, :final line?) && final at) {
      message += '\n  at ${_relativeToRoot(file)}:$line:${at.column}';
    }
    log.add(
      LogLevel.error,
      message,
      request: LahgContext.current,
      error: error,
      stackTrace: error is LahgException ? null : stackTrace,
    );
  }

  static String _describe(Object error) =>
      error is LahgException ? error.message : '$error';

  // -------------------------------------------------------------------------
  // Helpers
  // -------------------------------------------------------------------------

  /// Renders the page at [file] through [compiler].
  String _renderDocument(File file) =>
      _withClientRuntime(compiler.render(file));

  /// [_renderDocument], with every value awaited.
  Future<String> _renderDocumentAsync(File file) async =>
      _withClientRuntime(await compiler.renderAsync(file));

  /// Adds the tag of the client runtime to [html] when a client runtime is configured
  /// and the document actually uses one.
  ///
  /// Three gates, in order: no runtime configured → nothing; no `data-lahg-`
  /// marker in the document → a static page, nothing; tag already present
  /// (a page that includes it by hand) → idempotent, nothing. The tag lands
  /// before `</head>` so `defer` keeps it out of the rendering path.
  String _withClientRuntime(String html) {
    if (clientRuntime == null) return html;
    if (!html.contains(clientRuntimeMarker)) return html;

    final tags = _runtimeTags(html);
    if (tags.isEmpty) return html;

    // The page of the compiler has it in small letters, and early.
    var index = html.indexOf('</head>');
    if (index < 0) index = html.toLowerCase().indexOf('</head>');
    if (index < 0) return '$tags\n$html';
    return '${html.substring(0, index)}$tags\n${html.substring(index)}';
  }

  /// What [html] needs in its head to be interactive.
  String _runtimeTags(String html) {
    // base64url and "~", "." only, so nothing to escape.
    final session = LahgContext.current?.sessionOrNull;
    final csrf = session?.csrfToken;
    final user = session == null ? null : sessionUserTag(session);
    final runtime = asset(clientRuntimeUrl);
    final islands = asset(_islandsUrl);
    return [
      if (csrf != null) '<meta name="lahg-csrf" content="$csrf">',
      if (user != null) '<meta name="lahg-user" content="$user">',
      // The runtime would only ask for it once it runs. With a page that
      // waits for some of its islands, that may be never.
      if ((assets?.files.containsKey(_islandsUrl) ?? false) &&
          html.contains('data-lahg-island=') &&
          !html.contains('data-lahg-hydrate'))
        '<link rel="preload" as="script" href="$islands">',
      if (!html.contains('src="$runtime"'))
        '<script defer src="$runtime"></script>',
    ].join('\n');
  }

  static const String _islandsUrl = '/_lahg/islands.js';

  /// Absolute path of [urlPath] joined under [root]; `null` if it does not
  /// exist or escapes the root directory.
  ///
  /// The scan of root answers "exists" without touching the filesystem; a
  /// path the scan has not seen yet (created after it) falls through to a
  /// stat, so a brand-new page is servable on its very first request.
  String? _fileUnderRoot(String urlPath) {
    if (isAliasedPath(urlPath)) return null;
    final rootPath = LahgRuntime.normalizePath(root.path);
    final joined = LahgRuntime.normalizePath('$rootPath/$urlPath');
    final prefix = rootPath.endsWith('/') ? rootPath : '$rootPath/';
    if (!joined.startsWith(prefix)) return null;
    if (_fileSet.contains(joined)) return joined;
    if (_otherEndings[joined] case final file?) return file;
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
}

/// What the plugins of [app] added to it.
class _Extensions implements ServerExtensions {
  _Extensions(this.app) : routes = RouteTable(host: app);

  final Lahg app;

  /// The plugin that is being installed.
  String? plugin;

  final RouteTable routes;
  final List<LahgMiddleware> middleware = [];
  final List<_Provided> provided = [];
  final List<RequestHook> requestHooks = [];
  final List<RequestHook> responseHooks = [];
  final List<LahgErrorHandler> errorHandlers = [];

  /// The plugins whose `onStart` succeeded.
  final List<ServerPlugin> running = [];

  void _checkOpen() {
    if (plugin == null) {
      throw LahgException('add to the server only inside of install()');
    }
  }

  @override
  bool get isProduction => app.plugins!.isProduction;

  @override
  void use(LahgMiddleware middleware) {
    _checkOpen();
    this.middleware.add(middleware);
  }

  @override
  void route(
    String pattern, {
    Set<String> methods = const {'GET'},
    required RouteHandler handler,
    List<LahgMiddleware> middleware = const [],
    Map<String, Object?> metadata = const {},
  }) {
    _checkOpen();
    if (normalizePattern(pattern).split('/')[1] == '_lahg') {
      throw LahgException(
        'the route $pattern is not possible: '
        'addresses below /_lahg belong to the framework',
      );
    }
    routes.route(
      pattern,
      methods: methods,
      handler: handler,
      middleware: middleware,
      metadata: metadata,
    );
    routes.explicit.last.declaredIn = 'plugin "$plugin"';
  }

  @override
  void provide<T extends Object>(
    FutureOr<T> Function(Lahg app) create, {
    FutureOr<void> Function(T service)? dispose,
  }) {
    _checkOpen();
    if (app._provided.followedBy(provided).any((other) => other.type == T)) {
      throw LahgException('a service of type $T is already provided');
    }
    provided.add(_Service<T>(create, dispose));
  }

  @override
  void onRequest(RequestHook hook) {
    _checkOpen();
    requestHooks.add(hook);
  }

  @override
  void onResponse(RequestHook hook) {
    _checkOpen();
    responseHooks.add(hook);
  }

  @override
  void onError(LahgErrorHandler handler) {
    _checkOpen();
    errorHandlers.add(handler);
  }
}

/// One service registered with [Lahg.provide].
abstract class _Provided {
  Type get type;
  Future<void> start(Lahg app);
  Future<void> stop();
}

class _Service<T extends Object> implements _Provided {
  _Service(this._create, this._dispose);

  final FutureOr<T> Function(Lahg app) _create;
  final FutureOr<void> Function(T service)? _dispose;
  T? value;

  @override
  Type get type => T;

  @override
  Future<void> start(Lahg app) async => value = await _create(app);

  @override
  Future<void> stop() async {
    final service = value;
    value = null;
    if (service != null) await _dispose?.call(service);
  }
}
