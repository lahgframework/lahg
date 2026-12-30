// Test harness for lahg_server: document rendering, automatic routing and
// HTTP behaviour (no external dependencies).
//
// Categories: document rendering, auto-routing, package imports, server
// errors, regression.
// Engine-only tests (JSX parser/interpreter, CSS) live in lahg_compiler.
// Run with: dart run test/test.dart
// Integration: dart run test/integration.dart

import 'dart:convert';
import 'dart:io';

import 'package:lahg_server/lahg_server.dart';

int _failures = 0;
int _checks = 0;
late final String _fixtures;

Future<void> main() async {
  _fixtures = Directory('test/fixtures').path;

  _section('Document rendering');
  _document();

  _section('Auto-routing');
  await _routing();

  _section('OOP routing (code-first, declared, views)');
  await _oopRouting();

  _section('Scan cache (pageFiles, resolution, invalidation)');
  await _scanCache();

  _section('Page data provider');
  await _pageData();

  _section('Async rendering and version traceability');
  await _asyncRendering();

  _section('Client runtime');
  await _clientRuntime();

  _section('Document edge cases');
  _documentEdgeCases();

  _section('Server errors');
  await _serverErrors();

  _section('Middleware pipeline and typed errors');
  await _middleware();

  _section('Request helpers and method override');
  await _requestHelpers();

  _section('RPC (registry, two transport doors)');
  await _rpc();

  _section('Hardening');
  await _hardening();

  _section('Package imports (integration)');
  await _packageImports();

  _section('Regression');
  _regression();

  stdout.writeln('');
  stdout.writeln('$_checks checks, $_failures failed');
  if (_failures > 0) {
    exitCode = 1;
  }
}

// ---------------------------------------------------------------------------
// Document rendering: the HTML skeleton is filled with rendered JSX modules
// ---------------------------------------------------------------------------

void _document() {
  final lahg = Lahg(root: _fixtures);
  final html = lahg.render();

  _expect(
    'module content is rendered into the skeleton',
    html.contains('<h1 class="title">Halo World</h1>'),
    true,
  );

  _expect(
    'component imported from another file',
    html.contains(
      '<section class="card"><h2>Kartu</h2><p>Isi kartu</p></section>',
    ),
    true,
  );

  _expect(
    'list rendering inside components',
    html.contains('<li class="item">1. Satu</li>'),
    true,
  );

  _expect(
    'imported stylesheet is injected into head',
    html.contains('<style>') &&
        html.indexOf('<style>') < html.indexOf('</head>'),
    true,
  );

  _expect(
    'imported stylesheet contains file rules',
    html.contains('.title {\n  color: crimson;\n}'),
    true,
  );

  _expect(
    'CSS-in-JS rule is injected',
    html.contains(
      '.lahg${contentHash('color: blue; font-weight: bold;')} '
      '{color: blue; font-weight: bold;}',
    ),
    true,
  );

  _expect(
    'skeleton structure is preserved',
    html.contains('<title>Lahg Demo</title>') &&
        html.trim().endsWith('</html>'),
    true,
  );

  _expect(
    'event handlers are dropped (server-side only)',
    html.contains('onclick'),
    false,
  );
}

// ---------------------------------------------------------------------------
// Auto-routing: pages under root become routes without manual registration
// ---------------------------------------------------------------------------

Future<void> _routing() async {
  final lahg = Lahg(root: _fixtures);

  // URL resolution -----------------------------------------------------------
  _expect(
    'route / resolves to index.html',
    lahg.resolvePage('/')?.split('/').last,
    'index.html',
  );
  _expect(
    'route /about resolves to about.html (pretty URL)',
    lahg.resolvePage('/about')?.split('/').last,
    'about.html',
  );
  _expect(
    'route /about.html resolves directly',
    lahg.resolvePage('/about.html')?.split('/').last,
    'about.html',
  );
  _expect(
    'route /contact resolves to contact/index.html',
    lahg.resolvePage('/contact')?.endsWith('contact/index.html'),
    true,
  );
  _expect(
    'route /contact/ with trailing slash resolves',
    lahg.resolvePage('/contact/')?.endsWith('contact/index.html'),
    true,
  );
  _expect('unknown route resolves to null', lahg.resolvePage('/missing'), null);
  _expect(
    'path traversal cannot escape the root',
    lahg.resolvePage('/../../pubspec.yaml'),
    null,
  );
  _expect('404.html is not a public route', lahg.resolvePage('/404'), null);
  _expect(
    'route /login resolves to login.lah (page module)',
    lahg.resolvePage('/login')?.split('/').last,
    'login.lah',
  );
  _expect(
    'route /login.lah resolves directly',
    lahg.resolvePage('/login.lah')?.split('/').last,
    'login.lah',
  );
  _expect(
    'route /dual prefers dual.lah over dual.html',
    lahg.resolvePage('/dual')?.split('/').last,
    'dual.lah',
  );
  _expect(
    'pages lists every route automatically (html and lah)',
    lahg.pages.join(', '),
    '/, /about, /contact, /dual, /login',
  );

  // Assets --------------------------------------------------------------------
  _expect(
    'css asset resolves',
    lahg.resolveAsset('/styles.css')?.endsWith('styles.css'),
    true,
  );
  _expect(
    'html files are pages, not assets',
    lahg.resolveAsset('/about.html'),
    null,
  );
  _expect(
    'lah files are pages, not assets',
    lahg.resolveAsset('/login.lah'),
    null,
  );
  _expect(
    'jsx source is never served as an asset',
    lahg.resolveAsset('/app.jsx'),
    null,
  );
  _expect(
    'assets outside the root never resolve',
    lahg.resolveAsset('/../../pubspec.yaml'),
    null,
  );

  // Private paths: `_` segments and `data/` directories never serve --------
  final priv = _tempDir();
  File('${priv.path}/publik.txt').writeAsStringSync('terbuka');
  File('${priv.path}/data.json').writeAsStringSync('{"terbuka": true}');
  Directory('${priv.path}/data').createSync();
  File('${priv.path}/data/rahasia.db').writeAsStringSync('rahasia');
  Directory('${priv.path}/_internal').createSync();
  File('${priv.path}/_internal/rahasia.txt').writeAsStringSync('rahasia');
  final privateLahg = Lahg(root: priv.path);

  _expect(
    'a regular file still resolves as an asset',
    privateLahg.resolveAsset('/publik.txt') != null,
    true,
  );
  _expect(
    'a file whose name merely starts with "data" still resolves',
    privateLahg.resolveAsset('/data.json') != null,
    true,
  );
  _expect(
    'files under a data/ directory never resolve as assets',
    privateLahg.resolveAsset('/data/rahasia.db'),
    null,
  );
  _expect(
    'files under a _ segment never resolve as assets',
    privateLahg.resolveAsset('/_internal/rahasia.txt'),
    null,
  );

  final privateLeak = await _fetch(privateLahg, '/data/rahasia.db');
  _expect(
    'GET /data/rahasia.db answers 404 over HTTP',
    privateLeak.status,
    HttpStatus.notFound,
  );
  // Files the static server must never hand out, whatever the spelling.
  File('${priv.path}/main.dart').writeAsStringSync('rahasia');
  File('${priv.path}/.env').writeAsStringSync('rahasia');
  File('${priv.path}/sumber.lah').writeAsStringSync('rahasia');
  for (final path in [
    '/main.dart',
    '/.env',
    '/Data/rahasia.db',
    '/data./rahasia.db',
    '/sumber.lah.',
    '/sumber.lah ',
    '/sumber.lah::\$DATA',
  ]) {
    _expect(
      'resolveAsset("$path") is null',
      privateLahg.resolveAsset(path),
      null,
    );
  }
  Directory('${priv.path}/public').createSync();
  File('${priv.path}/public/logo.svg').writeAsStringSync('<svg/>');
  final publicLahg = Lahg(root: priv.path, publicDir: 'public');
  _expect(
    'publicDir serves its own files without the prefix',
    publicLahg.resolveAsset('/logo.svg')?.endsWith('public/logo.svg'),
    true,
  );
  for (final path in ['/publik.txt', '/../publik.txt', '/%2e%2e/publik.txt']) {
    _expect(
      'publicDir hides "$path" outside it',
      publicLahg.resolveAsset(path),
      null,
    );
  }

  final configured = LahgServer(
    root: priv.path,
    port: 4321,
    config: const ServerConfig(host: '0.0.0.0', port: 9, exposeErrors: true),
  );
  _expect(
    'LahgServer applies config; explicit arguments win',
    (configured.host, configured.port, configured.lahg.exposeErrors),
    ('0.0.0.0', 4321, true),
  );

  final underscoreLeak = await _fetch(privateLahg, '/_internal/rahasia.txt');
  _expect(
    'GET /_internal/rahasia.txt answers 404 over HTTP',
    underscoreLeak.status,
    HttpStatus.notFound,
  );
  final publicAsset = await _fetch(privateLahg, '/publik.txt');
  _expect(
    'GET /publik.txt still answers 200',
    publicAsset.status,
    HttpStatus.ok,
  );
  priv.deleteSync(recursive: true);

  // Serving ---------------------------------------------------------------------
  final home = await _fetch(lahg, '/');
  _expect('GET / renders index.html', home.status, HttpStatus.ok);
  _expect(
    'GET / contains the rendered JSX',
    home.body.contains('<h1 class="title">Halo World</h1>'),
    true,
  );

  final about = await _fetch(lahg, '/about');
  _expect('GET /about responds 200', about.status, HttpStatus.ok);
  _expect('GET /about has Content-Type text/html', about.type, 'text/html');
  _expect(
    'GET /about renders its own JSX module',
    about.body.contains('<h1 class="title">Tentang</h1>'),
    true,
  );

  final contact = await _fetch(lahg, '/contact');
  _expect(
    'GET /contact serves contact/index.html',
    contact.body.contains('contact/index.html'),
    true,
  );

  final login = await _fetch(lahg, '/login');
  _expect('GET /login responds 200 (.lah page)', login.status, HttpStatus.ok);
  _expect(
    'GET /login assembles a full document from the page module',
    login.body.startsWith('<!DOCTYPE html>') &&
        login.body.trim().endsWith('</html>'),
    true,
  );
  _expect(
    'GET /login renders the .lah component',
    login.body.contains('Halaman dari berkas .lah'),
    true,
  );
  _expect(
    'GET /login hoists the component <title> into <head>',
    login.body.contains('<title>Login — Lahg</title>') &&
        login.body.indexOf('<title>') < login.body.indexOf('</head>'),
    true,
  );

  final dual = await _fetch(lahg, '/dual');
  _expect(
    'GET /dual serves dual.lah (wins over dual.html)',
    dual.body.contains('Versi .lah'),
    true,
  );

  final lahSource = await _fetch(lahg, '/login.lah');
  _expect(
    'GET /login.lah never leaks the source file',
    lahSource.body.contains('export default Login'),
    false,
  );

  final jsxSource = await _fetch(lahg, '/app.jsx');
  _expect(
    'GET /app.jsx responds 404 (source leak closed)',
    jsxSource.status,
    HttpStatus.notFound,
  );
  _expect(
    'GET /app.jsx does not leak jsx source',
    jsxSource.body.contains('export'),
    false,
  );

  final missing = await _fetch(lahg, '/missing');
  _expect('GET /missing responds 404', missing.status, HttpStatus.notFound);
  _expect(
    'GET /missing renders the custom 404.html page',
    missing.body.contains('Halaman tidak ditemukan'),
    true,
  );

  final notFoundRoute = await _fetch(lahg, '/404');
  _expect(
    'GET /404 still answers 404 (error page only)',
    notFoundRoute.status,
    HttpStatus.notFound,
  );

  final asset = await _fetch(lahg, '/styles.css');
  _expect('GET /styles.css responds 200', asset.status, HttpStatus.ok);
  _expect('GET /styles.css has Content-Type text/css', asset.type, 'text/css');
  _expect(
    'GET /styles.css serves the file body',
    asset.body.contains('.title'),
    true,
  );

  final post = await _fetch(lahg, '/', method: 'POST');
  _expect('POST / responds 405', post.status, HttpStatus.methodNotAllowed);

  final head = await _fetch(lahg, '/', method: 'HEAD');
  _expect('HEAD / responds 200', head.status, HttpStatus.ok);
  _expect('HEAD / has an empty body', head.body, '');

  // serve() turns render errors into 500 ---------------------------------------
  final broken = _tempDir();
  File('${broken.path}/bad.jsx')
      .writeAsStringSync('function B() { throw "gagal"; }\nexport default B;');
  File(
    '${broken.path}/index.html',
  ).writeAsStringSync('<html><body><div module="bad.jsx"></div></body></html>');
  final brokenResponse = await _fetch(
    Lahg(root: broken.path, exposeErrors: true),
    '/',
  );
  _expect(
    'serve() answers 500 with the render error (exposeErrors: true)',
    (brokenResponse.status, brokenResponse.type, brokenResponse.body),
    (500, 'text/plain', 'Lahg error: gagal'),
  );

  final production = await _fetch(Lahg(root: broken.path), '/');
  _expect(
    'serve() hides the render error by default (production)',
    (production.status, production.body),
    (500, 'Internal Server Error'),
  );
}

/// Starts an in-process server for [lahg] and performs one request.
Future<({int status, String? type, String body, Map<String, String> headers})>
_fetch(
  Lahg lahg,
  String path, {
  String method = 'GET',
  String query = '',
  bool followRedirects = true,
  Map<String, String> headers = const {},
  String? payload,
}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen(lahg.serve);
  try {
    final client = HttpClient();
    try {
      final request = await client.openUrl(
        method,
        Uri(
          scheme: 'http',
          host: '127.0.0.1',
          port: server.port,
          path: path,
          query: query.isEmpty ? null : query,
        ),
      );
      request.followRedirects = followRedirects;
      headers.forEach(request.headers.set);
      if (payload != null) request.write(payload);
      final response = await request.close();
      final body = await utf8.decoder.bind(response).join();
      return (
        status: response.statusCode,
        type: response.headers.contentType?.mimeType,
        body: body,
        headers: {
          'nosniff': response.headers.value('X-Content-Type-Options') ?? '',
          'frame': response.headers.value('X-Frame-Options') ?? '',
          'referrer': response.headers.value('Referrer-Policy') ?? '',
          'version': response.headers.value('X-Lahg-Version') ?? '',
          'allow': response.headers.value(HttpHeaders.allowHeader) ?? '',
          'location': response.headers.value(HttpHeaders.locationHeader) ?? '',
          'acao':
              response.headers.value(
                HttpHeaders.accessControlAllowOriginHeader,
              ) ??
              '',
          'vary': response.headers.value(HttpHeaders.varyHeader) ?? '',
          'acam':
              response.headers.value(
                HttpHeaders.accessControlAllowMethodsHeader,
              ) ??
              '',
        },
      );
    } finally {
      client.close(force: true);
    }
  } finally {
    await server.close(force: true);
  }
}

// ---------------------------------------------------------------------------
// OOP routing: code-first routes, `export const route` declarations and the
// views/ layout — resolved in that order, then the file-based fallback
// ---------------------------------------------------------------------------

Future<void> _oopRouting() async {
  final app = _tempDir();
  final sep = Platform.pathSeparator;
  void write(String relative, String content) {
    final file = File('${app.path}$sep${relative.replaceAll('/', sep)}');
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(content);
  }

  // Layout: pages live in views/, the rest of the tree never becomes a route.
  write('secret.html', '<html><body><p>ROOT SECRET</p></body></html>');
  write('views/index.html', '<html><body><p>INDEX VIEWS</p></body></html>');
  write('views/tentang.lah', '''
function Tentang() {
  return <div><p>HALAMAN TENTANG</p></div>;
}
export default Tentang;
''');
  write('views/produk/index.lah', '''
function Produk() {
  return <div><p>PRODUK INDEX</p></div>;
}
export default Produk;
''');
  write('views/_draft.lah', '''
function Draft() {
  return <div><p>DRAFT PRIVAT</p></div>;
}
export default Draft;
''');
  write('views/dashboard.lah', '''
function Dashboard() {
  return <div><p>DASHBOARD</p></div>;
}
export default Dashboard;
''');
  write('views/rahasia.lah', '''
function Rahasia() {
  return <div><p>RAHASIA</p></div>;
}
export default Rahasia;
''');
  write('views/tulisan/post.lah', '''
function Post({ params }) {
  return <div><p>TULISAN:{params.slug}</p></div>;
}
export default Post;
export const route = '/tulisan/:slug';
''');
  write('views/berita.lah', '''
function Berita() {
  return <div><p>BERITA</p></div>;
}
export default Berita;
export const route = '/news';
''');
  write('views/sama.lah', '''
function Sama() {
  return <div><p>DARI FILE SAMA</p></div>;
}
export default Sama;
export const route = '/sama';
''');
  write('views/indeks.lah', '''
function Indeks({ params }) {
  return <div><p>ID:{params.id}</p></div>;
}
export default Indeks;
export const routes = [{route: '/indeks'}, {route: '/indeks/:id'}];
''');
  write('views/cari.lah', '''
function Cari({ query }) {
  return <div><p>CARI:{query.q}</p></div>;
}
export default Cari;
export const route = '/cari';
''');

  final lahg = Lahg(root: app.path, views: 'views', exposeErrors: true);

  // -- views/ layout --------------------------------------------------------
  _expect(
    'views: /tentang resolves inside views/',
    lahg
        .resolvePage('/tentang')
        ?.replaceAll('\\', '/')
        .endsWith('views/tentang.lah'),
    true,
  );
  _expect(
    'views: / maps to views/index.html',
    lahg.resolvePage('/')?.replaceAll('\\', '/').endsWith('views/index.html'),
    true,
  );
  _expect(
    'views: files outside views/ never resolve',
    lahg.resolvePage('/secret'),
    null,
  );
  _expect(
    "pages: '_' segments are private",
    lahg.pages.contains('/_draft'),
    false,
  );
  _expect(
    'pages: /secret (outside views) is not listed',
    lahg.pages.contains('/secret'),
    false,
  );
  _expect(
    'pages: nested index.lah maps to its folder route',
    lahg.pages.contains('/produk'),
    true,
  );

  final draft = await _fetch(lahg, '/_draft');
  _expect('GET /_draft answers 404', draft.status, HttpStatus.notFound);

  final secret = await _fetch(lahg, '/secret.html');
  _expect(
    'a root .html outside views/ is never served',
    secret.status,
    HttpStatus.notFound,
  );

  // -- code-first routes ----------------------------------------------------
  lahg.get('/halo', file: 'views/tentang.lah');
  lahg.post(
    '/api/sapa',
    handler: (request, params) => JsonResult({'halo': 'dunia'}),
  );
  lahg.get(
    '/api/hello/:name',
    handler: (request, params) => TextResult('Halo ${params['name']}'),
  );
  lahg.redirect('/lama', to: '/tentang');
  lahg.redirect('/pindah/:id', to: '/tulisan/:id');
  lahg.group('/admin', (admin) {
    admin.get('/dashboard', file: 'views/dashboard.lah');
    // Nested groups stack their prefixes: /admin + /api + /status.
    admin.group('/api', (api) {
      api.get('/status', handler: (request, params) => TextResult('API OK'));
    });
  });
  lahg.get('/produk/baru', file: 'views/tentang.lah');
  lahg.get('/produk/:slug', file: 'views/dashboard.lah');
  lahg.any(
    '/unduh/*sisa',
    handler: (request, params) => TextResult('sisa=${params['sisa']}'),
  );
  lahg.get('/sama', file: 'views/rahasia.lah'); // beats the declared route

  final halo = await _fetch(lahg, '/halo');
  _expect(
    'code-first page route renders its file',
    (halo.status, halo.body.contains('HALAMAN TENTANG')),
    (200, true),
  );

  final echo = await _fetch(lahg, '/api/sapa', method: 'POST');
  _expect(
    'POST handler answers JSON',
    (echo.status, echo.type, echo.body),
    (200, 'application/json', '{"halo":"dunia"}'),
  );

  final wrongMethod = await _fetch(lahg, '/api/sapa');
  _expect(
    'GET on a POST route answers 405',
    wrongMethod.status,
    HttpStatus.methodNotAllowed,
  );
  _expect('405 lists the allowed method', wrongMethod.headers['allow'], 'POST');

  final hello = await _fetch(lahg, '/api/hello/Budi');
  _expect('handler receives :params', hello.body, 'Halo Budi');

  final lama = await _fetch(lahg, '/lama', followRedirects: false);
  _expect('redirect answers 302', lama.status, HttpStatus.found);
  _expect('redirect sets Location', lama.headers['location'], '/tentang');

  final pindah = await _fetch(lahg, '/pindah/7', followRedirects: false);
  _expect(
    'redirect fills :param from the match',
    pindah.headers['location'],
    '/tulisan/7',
  );

  final dashboard = await _fetch(lahg, '/admin/dashboard');
  _expect(
    'group prefixes its routes',
    (dashboard.status, dashboard.body.contains('DASHBOARD')),
    (200, true),
  );

  final nested = await _fetch(lahg, '/admin/api/status');
  _expect(
    'nested group prefixes stack (/admin + /api)',
    (nested.status, nested.body),
    (200, 'API OK'),
  );

  final innerOnly = await _fetch(lahg, '/api/status');
  _expect(
    'a nested group never leaks its inner prefix alone',
    innerOnly.status,
    HttpStatus.notFound,
  );

  _expectThrows(
    'registering the same pattern and method twice raises LahgException',
    () {
      final clash = Lahg(root: _fixtures);
      clash.get('/bentrok', file: 'views/login.lah');
      clash.get('/bentrok', file: 'views/login.lah');
      return clash;
    },
    (error) => error is LahgException,
  );

  _expect('the same pattern with different methods is legal', () {
    final twoMethods = Lahg(root: _fixtures);
    twoMethods.get('/dua-metode', file: 'views/login.lah');
    twoMethods.post(
      '/dua-metode',
      handler: (request, params) => TextResult('ok'),
    );
    return twoMethods.routes.patterns.contains('/dua-metode');
  }(), true);

  final statis = await _fetch(lahg, '/produk/baru');
  _expect(
    'static segment beats :param',
    statis.body.contains('HALAMAN TENTANG'),
    true,
  );

  final param = await _fetch(lahg, '/produk/abc');
  _expect(
    ':param route matches when the static one does not',
    param.body.contains('DASHBOARD'),
    true,
  );

  final wildcard = await _fetch(lahg, '/unduh/gambar/logo.png');
  _expect(
    '*rest captures the remainder',
    wildcard.body,
    'sisa=gambar/logo.png',
  );

  final headHalo = await _fetch(lahg, '/halo', method: 'HEAD');
  _expect(
    'HEAD on a page route answers 200 with no body',
    (headHalo.status, headHalo.body),
    (200, ''),
  );

  final postToPage = await _fetch(lahg, '/tentang', method: 'POST');
  _expect(
    'POST to a file page answers 405 + Allow: GET, HEAD',
    (postToPage.status, postToPage.headers['allow']),
    (405, 'GET, HEAD'),
  );

  _expect(
    'code-first patterns show up in routes.patterns',
    lahg.routes.patterns.contains('/halo') &&
        lahg.routes.patterns.contains('/admin/dashboard'),
    true,
  );

  // -- declared routes ------------------------------------------------------
  final fileRoute = await _fetch(lahg, '/tentang');
  _expect(
    'file-based fallback still serves plain pages',
    (fileRoute.status, fileRoute.body.contains('HALAMAN TENTANG')),
    (200, true),
  );

  final tulisan = await _fetch(lahg, '/tulisan/cerita');
  _expect(
    'export const route maps a dynamic URL to the file',
    (tulisan.status, tulisan.body.contains('TULISAN:cerita')),
    (200, true),
  );

  final news = await _fetch(lahg, '/news');
  _expect(
    'export const route gives a file a stable URL',
    (news.status, news.body.contains('BERITA')),
    (200, true),
  );

  final sama = await _fetch(lahg, '/sama');
  _expect(
    'code-first beats a declared route with the same pattern',
    sama.body.contains('RAHASIA'),
    true,
  );
  _expect(
    'declared routes are visible via declaredRoutes',
    lahg.declaredRoutes
        .map((route) => route.pattern)
        .contains('/tulisan/:slug'),
    true,
  );

  final indeks = await _fetch(lahg, '/indeks/5');
  _expect(
    'export const routes = [...] declares several patterns',
    (indeks.status, indeks.body.contains('ID:5')),
    (200, true),
  );

  final cari = await _fetch(lahg, '/cari', query: 'q=kopi');
  _expect(
    'query string reaches the page as a query prop',
    cari.body.contains('CARI:kopi'),
    true,
  );

  // -- mtime invalidation ---------------------------------------------------
  final live = _tempDir();
  void writeLive(String relative, String content) {
    final file = File('${live.path}$sep${relative.replaceAll('/', sep)}');
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(content);
  }

  const awalSource = '''
function Awal() {
  return <div><p>ISI AWAL</p></div>;
}
export default Awal;
export const route = '/awal';
''';
  writeLive('views/awal.lah', awalSource);
  final liveLahg = Lahg(root: live.path, views: 'views');

  final before = await _fetch(liveLahg, '/awal');
  _expect('declared route works before the edit', before.status, HttpStatus.ok);

  await Future<void>.delayed(const Duration(milliseconds: 30));
  writeLive(
    'views/awal.lah',
    awalSource
        .replaceAll('/awal', '/akhir')
        .replaceAll('ISI AWAL', 'ISI AKHIR'),
  );

  final after = await _fetch(liveLahg, '/akhir');
  _expect(
    'editing the file re-scans export const route (mtime cache)',
    (after.status, after.body.contains('ISI AKHIR')),
    (200, true),
  );
  _expect(
    'the old declared route is dropped after the edit',
    liveLahg.declaredRoutes.map((route) => route.pattern).contains('/awal'),
    false,
  );

  // -- duplicate declarations ------------------------------------------------
  final dup = _tempDir();
  void writeDup(String relative, String content) {
    final file = File('${dup.path}$sep${relative.replaceAll('/', sep)}');
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(content);
  }

  const dupe = '''
function Dupe() {
  return <div><p>DUPE</p></div>;
}
export default Dupe;
export const route = '/sama-sama';
''';
  writeDup('views/a.lah', dupe);
  writeDup('views/b.lah', dupe);
  final dupLahg = Lahg(root: dup.path, views: 'views');
  _expectThrows(
    'duplicate declared route raises LahgException',
    () => dupLahg.declaredRoutes,
    (error) => error is LahgException,
  );

  // -- LahgServer wiring -----------------------------------------------------
  final wired = LahgServer(
    root: app.path,
    views: 'views',
    routes: (server) => server.get('/halo2', file: 'views/tentang.lah'),
  );
  _expect('LahgServer passes views: through', wired.lahg.views, 'views');
  _expect(
    'LahgServer routes: callback registers code-first routes',
    wired.lahg.routes.patterns.contains('/halo2'),
    true,
  );

  app.deleteSync(recursive: true);
  live.deleteSync(recursive: true);
  dup.deleteSync(recursive: true);
}

// ---------------------------------------------------------------------------
// Scan cache: one walk of root, answered from memory until it goes stale
// ---------------------------------------------------------------------------

Future<void> _scanCache() async {
  final app = _tempDir();
  final sep = Platform.pathSeparator;
  void write(String relative, String content) {
    final file = File('${app.path}$sep${relative.replaceAll('/', sep)}');
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(content);
  }

  write('views/index.html', '<html><body><p>AWAL</p></body></html>');
  final lahg = Lahg(root: app.path, views: 'views');

  final first = await _fetch(lahg, '/');
  _expect('baseline page renders from the cache', first.status, HttpStatus.ok);

  // A file that appears after the scan resolves on its very first request:
  // resolution stats when the cached set does not know the path.
  write('views/baru.lah', '''
function Baru() {
  return <div><p>HALAMAN BARU</p></div>;
}
export default Baru;
''');
  final baru = await _fetch(lahg, '/baru');
  _expect(
    'a new page file resolves before the next scan',
    (baru.status, baru.body.contains('HALAMAN BARU')),
    (200, true),
  );

  // A file whose declared route differs from its path can only be found by
  // re-walking: invalidate() makes the next request pick it up at once.
  write('views/istimewa.lah', '''
function Istimewa() {
  return <div><p>ISTIMEWA</p></div>;
}
export default Istimewa;
export const route = '/khusus';
''');
  lahg.invalidate();
  final khusus = await _fetch(lahg, '/khusus');
  _expect(
    'invalidate() picks up a new declared route immediately',
    (khusus.status, khusus.body.contains('ISTIMEWA')),
    (200, true),
  );

  // Without invalidate() the TTL is the backstop: a new declared route
  // appears on its own once the scan has expired.
  write('views/tenggat.lah', '''
function Tenggat() {
  return <div><p>TENGGAT</p></div>;
}
export default Tenggat;
export const route = '/tenggat-url';
''');
  await Future<void>.delayed(const Duration(milliseconds: 650));
  final tenggat = await _fetch(lahg, '/tenggat-url');
  _expect(
    'the scan TTL picks up a new declared route without invalidate()',
    (tenggat.status, tenggat.body.contains('TENGGAT')),
    (200, true),
  );

  // A file deleted under the cache answers 404 — the stale entry is caught
  // where the page is read and the scan is dropped, never a 500.
  final beforeDelete = await _fetch(lahg, '/baru');
  _expect('page exists before deletion', beforeDelete.status, HttpStatus.ok);

  File('${app.path}$sep${'views/baru.lah'.replaceAll('/', sep)}').deleteSync();

  final afterDelete = await _fetch(lahg, '/baru');
  _expect(
    'a deleted page answers 404, not 500',
    afterDelete.status,
    HttpStatus.notFound,
  );

  lahg.invalidate();
  _expect(
    'invalidate() refreshes the page listing',
    lahg.pages.contains('/baru'),
    false,
  );

  final asset = await _fetch(lahg, '/styles.css');
  _expect(
    'a missing asset still answers 404',
    asset.status,
    HttpStatus.notFound,
  );

  app.deleteSync(recursive: true);
}

// ---------------------------------------------------------------------------
// Page data provider (Dart state -> .lah props)
// ---------------------------------------------------------------------------

Future<void> _pageData() async {
  final dir = _tempDir();
  File('${dir.path}/page.lah').writeAsStringSync('''
function Page({ items, params, query }) {
  return (
    <div>
      <ul>{(items || []).map((item) => <li>{item}</li>)}</ul>
      <p id="route">{params.id}</p>
      <p id="search">{query.q}</p>
    </div>
  );
}

export default Page;
''');

  String? seenPage;
  String? seenParam;
  final lahg = Lahg(
    root: dir.path,
    data: (page, params, query) {
      seenPage = page;
      seenParam = params['id'];
      return {
        'items': <Object?>['alpha', 'beta'],
        // A provider must never be able to shadow the request data:
        'params': {'id': 'from-provider'},
        'query': {'q': 'from-provider'},
      };
    },
  );

  final html = lahg.renderPage('page.lah', {'id': 'route-7'}, {'q': 'x'});
  _expect(
    'data provider props reach the page',
    html.contains('<li>alpha</li>') && html.contains('<li>beta</li>'),
    true,
  );
  _expect('provider receives the page path', seenPage, 'page.lah');
  _expect('provider receives the route params', seenParam, 'route-7');
  _expect(
    'route params win over provider values (reserved)',
    html.contains('<p id="route">route-7</p>'),
    true,
  );
  _expect(
    'query wins over provider values (reserved)',
    html.contains('<p id="search">x</p>'),
    true,
  );

  final app = LahgServer(
    root: dir.path,
    data: (page, params, query) => {
      'items': <Object?>['gamma'],
    },
  );
  final serverHtml = app.lahg.renderPage('page.lah', {}, {});
  _expect(
    'LahgServer passes data: through to the Lahg instance',
    serverHtml.contains('<li>gamma</li>'),
    true,
  );

  final plain = Lahg(root: dir.path).renderPage('page.lah', {}, {});
  _expect(
    'without a provider the page still renders (empty items)',
    plain.contains('<ul></ul>'),
    true,
  );

  dir.deleteSync(recursive: true);
}

// ---------------------------------------------------------------------------
// Async rendering: Future-returning data providers, renderPageAsync, the
// AsyncRouteHost interface and the X-Lahg-Version response header
// ---------------------------------------------------------------------------

Future<void> _asyncRendering() async {
  final dir = _tempDir();
  File('${dir.path}/page.lah').writeAsStringSync('''
function Page({ items }) {
  return <ul>{(items || []).map((item) => <li>{item}</li>)}</ul>;
}

export default Page;
''');
  File('${dir.path}/async.html').writeAsStringSync(
    '<html><head></head><body><div module="static.jsx"></div></body></html>',
  );
  File('${dir.path}/static.jsx').writeAsStringSync(
    "function App() { return <p>statik</p>; }\nexport default App;",
  );

  final lahg = Lahg(
    root: dir.path,
    data: (page, params, query) async {
      // The provider may take as long as it likes, and the values it
      // returns may themselves be Futures.
      await Future<void>.delayed(Duration.zero);
      return {
        'items': Future<List<Object?>>.value(<Object?>['satu', 'dua']),
      };
    },
  );

  final RouteHost host = lahg;
  _expect('Lahg implements AsyncRouteHost', host is AsyncRouteHost, true);

  _expectThrows(
    'the synchronous renderPage refuses a Future-returning provider',
    () => lahg.renderPage('page.lah', const {}, const {}),
    (error) => error is LahgException && '$error'.contains('renderPageAsync'),
  );

  final html = await lahg.renderPageAsync('page.lah', const {}, const {});
  _expect(
    'renderPageAsync awaits the data provider',
    html.contains('<li>satu</li>') && html.contains('<li>dua</li>'),
    true,
  );

  final skeleton = await lahg.renderPageAsync('async.html', const {}, const {});
  _expect(
    'renderPageAsync renders HTML skeletons too',
    skeleton.contains('<p>statik</p>'),
    true,
  );

  // A code-first PageRoute resolves through the async host.
  lahg.get('/halo', file: 'page.lah');

  final ok = await _fetch(lahg, '/page');
  _expect('async page answers 200', ok.status, HttpStatus.ok);
  _expect(
    'the served body awaited the provider',
    ok.body.contains('<li>satu</li>'),
    true,
  );
  _expect(
    '200 carries X-Lahg-Version',
    ok.headers['version'],
    lahgServerVersion,
  );

  final routed = await _fetch(lahg, '/halo');
  _expect(
    'a code-first PageRoute renders through the async host',
    routed.body.contains('<li>dua</li>'),
    true,
  );
  _expect(
    'the routed response is versioned too',
    routed.headers['version'],
    lahgServerVersion,
  );

  final missing = await _fetch(lahg, '/tidak-ada');
  _expect(
    '404 carries X-Lahg-Version',
    missing.headers['version'],
    lahgServerVersion,
  );

  try {
    dir.deleteSync(recursive: true);
  } catch (_) {
    // best effort
  }
}

// ---------------------------------------------------------------------------
// Client runtime: selective script injection and the /_lahg/runtime.js asset
// ---------------------------------------------------------------------------

Future<void> _clientRuntime() async {
  final fixtures = Directory('test/fixtures_client').path;
  final temp = _tempDir();
  final script = File('${temp.path}/lahg.js')
    ..writeAsStringSync('/* lahg runtime */');
  final missing = '${temp.path}/absent.js';

  final on = Lahg(root: fixtures, clientRuntime: script.path);

  // Injection --------------------------------------------------------------
  final interactive = on.renderPage('interactive.lah', const {}, const {});
  _expect(
    'an interactive .lah page gets the runtime tag',
    interactive.contains(clientRuntimeTag),
    true,
  );
  _expect(
    'the tag lands before </head> (defer keeps it out of rendering)',
    interactive.indexOf(clientRuntimeTag) < interactive.indexOf('</head>') &&
        interactive.indexOf(clientRuntimeTag) >= 0,
    true,
  );

  final plain = on.renderPage('plain.lah', const {}, const {});
  _expect(
    'a page without data-lahg- markers stays script-free',
    plain.contains(clientRuntimeTag),
    false,
  );

  final skeleton = on.renderPage('marked.html', const {}, const {});
  _expect(
    'an HTML skeleton with markers gets the tag too',
    skeleton.contains(clientRuntimeTag),
    true,
  );

  final selfContained = on.renderPage('selfcontained.html', const {}, const {});
  _expect(
    'a page that already ships the tag keeps exactly one',
    selfContained.split(clientRuntimeTag).length - 1,
    1,
  );

  final off = Lahg(root: fixtures);
  final unconfigured = off.renderPage('interactive.lah', const {}, const {});
  _expect(
    'without a configured runtime nothing is injected',
    unconfigured.contains(clientRuntimeTag),
    false,
  );

  // Serving ----------------------------------------------------------------
  final served = await _fetch(on, clientRuntimeUrl);
  _expect('the runtime script answers 200', served.status, 200);
  _expect('the runtime script is JavaScript', served.type, 'text/javascript');
  _expect(
    'the runtime script body is the artifact',
    served.body,
    '/* lahg runtime */',
  );
  _expect(
    'the runtime script carries nosniff',
    served.headers['nosniff'],
    'nosniff',
  );

  final head = await _fetch(on, clientRuntimeUrl, method: 'HEAD');
  _expect('HEAD on the runtime answers 200', head.status, 200);

  final unbuilt = await _fetch(
    Lahg(root: fixtures, clientRuntime: missing),
    clientRuntimeUrl,
  );
  _expect('an unbuilt runtime answers 404', unbuilt.status, 404);
  _expect(
    'the 404 says it is not built',
    unbuilt.body.contains('not built'),
    true,
  );
  _expect(
    'the 404 names the build command',
    unbuilt.body.contains('build.dart'),
    true,
  );

  final none = await _fetch(Lahg(root: fixtures), clientRuntimeUrl);
  _expect(
    'without a configured runtime the URL is a plain 404',
    none.status,
    404,
  );

  // The URL is infrastructure: a path bending through it must never resolve
  // as a page — `_`-prefixed segments stay private.
  final asPage = await _fetch(on, '/_lahg/runtime.js/../interactive');
  _expect(
    'the runtime path cannot be bent into a page route',
    asPage.status,
    404,
  );

  temp.deleteSync(recursive: true);
}

// ---------------------------------------------------------------------------
// Document edge cases
// ---------------------------------------------------------------------------

void _documentEdgeCases() {
  // Multiple sibling modules ------------------------------------------------
  final multi = _tempDir();
  File('${multi.path}/a.jsx').writeAsStringSync('export default <i>AAA</i>;');
  File('${multi.path}/b.jsx').writeAsStringSync('export default <b>BBB</b>;');
  File('${multi.path}/multi.html').writeAsStringSync('''
<html><body>
<div module="a.jsx"></div>
<div module="b.jsx"></div>
</body></html>
''');
  final multiHtml = Lahg(root: multi.path).render('multi.html');
  _expect(
    'multiple sibling modules all render',
    multiHtml.contains('<i>AAA</i>') && multiHtml.contains('<b>BBB</b>'),
    true,
  );

  // Nested modules: outer wins ----------------------------------------------
  final nested = _tempDir();
  File('${nested.path}/outer.jsx')
      .writeAsStringSync('export default <section>OUTER</section>;');
  File('${nested.path}/inner.jsx')
      .writeAsStringSync('export default <section>INNER</section>;');
  File('${nested.path}/nested.html').writeAsStringSync('''
<html><body>
<div module="outer.jsx"><div module="inner.jsx"></div></div>
</body></html>
''');
  final nestedHtml = Lahg(root: nested.path).render('nested.html');
  _expect(
    'nested module placeholders do not corrupt the document',
    nestedHtml.contains('<section>OUTER</section>') &&
        nestedHtml.contains('</html>'),
    true,
  );

  // Self-closing module placeholder ------------------------------------------
  final selfClose = _tempDir();
  File('${selfClose.path}/one.jsx')
      .writeAsStringSync('export default <b>ONE</b>;');
  File('${selfClose.path}/sc.html')
      .writeAsStringSync('<html><body><div module="one.jsx" /></body></html>');
  _expect(
    'self-closing module placeholder becomes a full element',
    Lahg(root: selfClose.path).render('sc.html'),
    '<html><body><div module="one.jsx"><b>ONE</b></div></body></html>',
  );

  // Script with `<` inside the skeleton ---------------------------------------
  final scripty = _tempDir();
  File('${scripty.path}/m.jsx').writeAsStringSync('export default <b>M</b>;');
  File('${scripty.path}/s.html').writeAsStringSync('''
<html><head><script>if (1 < 2) { console.log("a < b"); }</script></head>
<body><div module="m.jsx"></div></body></html>
''');
  final scriptHtml = Lahg(root: scripty.path).render('s.html');
  _expect(
    'script content with `<` is left untouched',
    scriptHtml.contains('if (1 < 2)') && scriptHtml.contains('<b>M</b>'),
    true,
  );

  // Comment containing a module attribute -------------------------------------
  final commented = _tempDir();
  File('${commented.path}/c.jsx').writeAsStringSync('export default <b>C</b>;');
  File('${commented.path}/c.html').writeAsStringSync(
    '<html><body><!-- <div module="c.jsx"></div> --><p>keep</p></body></html>',
  );
  _expect(
    'module attributes inside comments are ignored',
    Lahg(root: commented.path).render('c.html').contains('<b>C</b>'),
    false,
  );

  // No <head>: style goes after <body> ----------------------------------------
  final noHead = _tempDir();
  File('${noHead.path}/n.jsx').writeAsStringSync('''
import './n.css';
export default <p>n</p>;
''');
  File('${noHead.path}/n.css').writeAsStringSync('p { color: red; }');
  File(
    '${noHead.path}/n.html',
  ).writeAsStringSync('<html><body><div module="n.jsx"></div></body></html>');
  final noHeadHtml = Lahg(root: noHead.path).render('n.html');
  _expect(
    'style is injected when there is no <head>',
    noHeadHtml.contains('<style>') &&
        noHeadHtml.indexOf('<style>') > noHeadHtml.indexOf('<body>'),
    true,
  );

  // Uppercase closing head -----------------------------------------------------
  final upper = _tempDir();
  File('${upper.path}/u.css').writeAsStringSync('p { margin: 0; }');
  File('${upper.path}/u.jsx').writeAsStringSync('''
import './u.css';
export default <p>u</p>;
''');
  File('${upper.path}/u.html').writeAsStringSync('''
<HTML><HEAD><TITLE>U</TITLE></HEAD>
<BODY><DIV module="u.jsx"></DIV></BODY></HTML>
''');
  final upperHtml = Lahg(root: upper.path).render('u.html');
  _expect(
    'uppercase tags are handled (</HEAD>, <DIV>)',
    upperHtml.contains('</HEAD>') &&
        upperHtml.contains('<style>') &&
        upperHtml.contains('<p>u</p>'),
    true,
  );

  // No CSS at all: no <style> ----------------------------------------------------
  final bare = _tempDir();
  File('${bare.path}/b.html')
      .writeAsStringSync('<html><body><p>bare</p></body></html>');
  _expect(
    'no CSS means no <style> tag',
    Lahg(root: bare.path).render('b.html').contains('<style>'),
    false,
  );

  // Rendering twice (module cache + css dedup) -----------------------------------
  final twice = Lahg(root: _fixtures);
  final first = twice.render();
  final second = twice.render();
  _expect(
    'rendering twice is stable',
    first == second && '<style>'.allMatches(second).length == 1,
    true,
  );

  // Module placeholder left alone when the closing tag is missing ----------------
  final unclosed = _tempDir();
  File('${unclosed.path}/x.jsx').writeAsStringSync('export default <b>X</b>;');
  File('${unclosed.path}/u2.html')
      .writeAsStringSync('<html><body><div module="x.jsx">');
  _expect(
    'unclosed module element is left untouched instead of crashing',
    Lahg(root: unclosed.path).render('u2.html').contains('<b>X</b>'),
    false,
  );
}

// ---------------------------------------------------------------------------
// Server errors: render failures become 500 responses
// ---------------------------------------------------------------------------

Future<void> _serverErrors() async {
  _expectThrows(
    'missing HTML file raises LahgException',
    () => Lahg(root: Directory.current).render('does-not-exist.html'),
    (error) => error is LahgException,
  );

  _expectThrows(
    'missing JSX module raises LahgException',
    () => Lahg(root: Directory.current).render(),
    // entry index.html does not exist in the package root
    (error) => error is LahgException,
  );

  final errorResponse = await _serveAndFetch(
    'broken.jsx',
    'function A() { throw "kaboom"; }\nexport default A;',
    '/',
    exposeErrors: true,
  );
  _expect('error response is a 500 with the message', errorResponse, (
    status: 500,
    body: 'Lahg error: kaboom',
  ));
}

// ---------------------------------------------------------------------------
// Middleware pipeline: onion ordering, short-circuit, helpers, typed errors
// ---------------------------------------------------------------------------

Future<void> _middleware() async {
  final app = _tempDir();
  final sep = Platform.pathSeparator;
  void write(String relative, String content) {
    final file = File('${app.path}$sep${relative.replaceAll('/', sep)}');
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(content);
  }

  write('views/index.html', '<html><body><p>INDEX</p></body></html>');
  write('views/404.html', '<html><body><p>HILANG</p></body></html>');

  // -- ordering: first registered wraps the rest ----------------------------
  final lahg = Lahg(root: app.path, views: 'views');
  final order = <String>[];
  lahg.use((request, next) async {
    order.add('a-before');
    await next();
    order.add('a-after');
  });
  lahg.use((request, next) async {
    order.add('b-before');
    await next();
    order.add('b-after');
  });
  lahg.get('/api/halo', handler: (request, params) => TextResult('halo'));

  final halo = await _fetch(lahg, '/api/halo');
  _expect('middleware reaches routing', halo.body, 'halo');
  _expect(
    'middleware wraps in registration order (onion)',
    order.toString(),
    ['a-before', 'b-before', 'b-after', 'a-after'].toString(),
  );

  // -- short-circuit: no next() means no routing ---------------------------
  final guard = Lahg(root: app.path, views: 'views');
  guard.use((request, next) async {
    if (request.uri.path.startsWith('/api')) {
      request.response
        ..statusCode = HttpStatus.unauthorized
        ..write('go away');
      return;
    }
    await next();
  });
  guard.get(
    '/api/rahasia',
    handler: (request, params) => TextResult('rahasia'),
  );
  guard.get('/publik', handler: (request, params) => TextResult('publik'));

  final blocked = await _fetch(guard, '/api/rahasia');
  _expect(
    'a middleware that skips next() blocks routing',
    (blocked.status, blocked.body),
    (401, 'go away'),
  );
  final open = await _fetch(guard, '/publik');
  _expect(
    'a middleware that calls next() lets routing answer',
    (open.status, open.body),
    (200, 'publik'),
  );

  // -- exceptions inside the pipeline are mapped ---------------------------
  final failing = Lahg(root: app.path, views: 'views');
  failing.use((request, next) async => throw StateError('middleware kacau'));
  failing.get('/x', handler: (request, params) => TextResult('x'));

  final middlewareBoom = await _fetch(failing, '/x');
  _expect(
    'a middleware exception answers 500, never hangs',
    middlewareBoom.status,
    HttpStatus.internalServerError,
  );

  // -- ApiException: own status + JSON envelope ----------------------------
  final api = Lahg(root: app.path, views: 'views');
  api.get(
    '/api/bentrok',
    handler: (request, params) {
      throw ApiException(
        status: HttpStatus.conflict,
        code: 'sudah_ada',
        message: 'todo itu sudah ada',
        details: {'judul': 'duplikat'},
      );
    },
  );
  api.get(
    '/api/hilang',
    handler: (request, params) {
      throw NotFoundException('todo tidak ditemukan');
    },
  );

  final bentrok = await _fetch(api, '/api/bentrok');
  final envelope =
      (jsonDecode(bentrok.body) as Map<String, Object?>)['error']
          as Map<String, Object?>;
  _expect(
    'ApiException answers its own status',
    bentrok.status,
    HttpStatus.conflict,
  );
  _expect(
    'ApiException answers application/json',
    bentrok.type,
    'application/json',
  );
  _expect(
    'the envelope carries code, message and details',
    envelope.toString(),
    {
      'code': 'sudah_ada',
      'message': 'todo itu sudah ada',
      'details': {'judul': 'duplikat'},
    }.toString(),
  );

  final hilang = await _fetch(api, '/api/hilang');
  _expect(
    'NotFoundException from a handler answers the app 404 page',
    (hilang.status, hilang.body.contains('HILANG')),
    (HttpStatus.notFound, true),
  );

  // -- logRequests() -------------------------------------------------------
  final lines = <String>[];
  final logged = Lahg(root: app.path, views: 'views');
  logged.use(logRequests(log: lines.add));
  logged.get('/tercatat', handler: (request, params) => TextResult('ok'));

  await _fetch(logged, '/tercatat');
  _expect(
    'logRequests() writes METHOD path status time',
    lines.length == 1 &&
        lines.single.startsWith('GET /tercatat 200 ') &&
        lines.single.endsWith('ms'),
    true,
  );

  // -- cors(): preflight answered without reaching routing -----------------
  final cross = Lahg(root: app.path, views: 'views');
  cross.use(cors(origins: ['https://app.example']));
  cross.get('/api/data', handler: (request, params) => TextResult('data'));

  final preflight = await _fetch(
    cross,
    '/api/data',
    method: 'OPTIONS',
    headers: {
      'origin': 'https://app.example',
      'access-control-request-method': 'GET',
    },
  );
  _expect(
    'a preflight OPTIONS answers 204 without a route',
    preflight.status,
    HttpStatus.noContent,
  );
  _expect(
    'the preflight allows the requested origin',
    preflight.headers['acao'],
    'https://app.example',
  );
  _expect(
    'the preflight varies on Origin',
    preflight.headers['vary'],
    'Origin',
  );

  final actual = await _fetch(
    cross,
    '/api/data',
    headers: {'origin': 'https://app.example'},
  );
  _expect(
    'a real request passes through with CORS headers',
    (actual.status, actual.body, actual.headers['acao']),
    (200, 'data', 'https://app.example'),
  );

  final stranger = await _fetch(
    cross,
    '/api/data',
    headers: {'origin': 'https://evil.example'},
  );
  _expect(
    'a disallowed origin gets no CORS headers',
    (stranger.status, stranger.headers['acao']),
    (200, ''),
  );

  final wildcard = Lahg(root: app.path, views: 'views');
  wildcard.use(cors());
  wildcard.get('/api/data', handler: (request, params) => TextResult('data'));
  final anyOrigin = await _fetch(
    wildcard,
    '/api/data',
    headers: {'origin': 'https://anything'},
  );
  _expect(
    'cors() without origins allows any origin and skips Vary',
    (anyOrigin.headers['acao'], anyOrigin.headers['vary']),
    ('*', ''),
  );

  // -- LahgServer lifecycle ------------------------------------------------
  final server = LahgServer(root: app.path, port: 0, views: 'views');
  _expect('a fresh LahgServer is not running', server.isRunning, false);
  await server.start();
  _expect('start() marks the server running', server.isRunning, true);
  await server.stop();
  _expect('stop() marks the server stopped', server.isRunning, false);
  await server.stop(); // idempotent

  app.deleteSync(recursive: true);
}

// ---------------------------------------------------------------------------
// Request helpers: shared body cache, typed parsing, method override
// ---------------------------------------------------------------------------

Future<void> _requestHelpers() async {
  final app = _tempDir();

  final lahg = Lahg(root: app.path);

  // -- one read, shared ----------------------------------------------------
  lahg.post(
    '/echo',
    handler: (request, params) async {
      final first = await request.text();
      final second = await request.text();
      final fields = await request.form();
      return TextResult(
        'same=${identical(first, second) || first == second} '
        'judul=${fields['judul']}',
      );
    },
  );

  final echo = await _fetch(
    lahg,
    '/echo',
    method: 'POST',
    headers: {'content-type': 'application/x-www-form-urlencoded'},
    payload: 'judul=belajar&jumlah=3',
  );
  _expect(
    'form() parses urlencoded fields',
    echo.body,
    'same=true judul=belajar',
  );

  // -- typed parsing -------------------------------------------------------
  lahg.post(
    '/json',
    handler: (request, params) async {
      final body = await request.json() as Map<String, Object?>;
      return TextResult('nama=${body['nama']}');
    },
  );

  final jsonOk = await _fetch(
    lahg,
    '/json',
    method: 'POST',
    headers: {'content-type': 'application/json'},
    payload: '{"nama": "lahg"}',
  );
  _expect(
    'json() decodes the body',
    (jsonOk.status, jsonOk.body),
    (200, 'nama=lahg'),
  );

  final jsonBad = await _fetch(
    lahg,
    '/json',
    method: 'POST',
    headers: {'content-type': 'application/json'},
    payload: '{nama: rusak',
  );
  final badEnvelope =
      (jsonDecode(jsonBad.body) as Map<String, Object?>)['error']
          as Map<String, Object?>;
  _expect(
    'json() answers 400 invalid_json on a malformed body',
    (jsonBad.status, jsonBad.type, badEnvelope['code']),
    (400, 'application/json', 'invalid_json'),
  );

  lahg.post(
    '/form-json',
    handler: (request, params) async {
      await request.form();
      return TextResult('tidak tercapai');
    },
  );
  final wrongType = await _fetch(
    lahg,
    '/form-json',
    method: 'POST',
    headers: {'content-type': 'application/json'},
    payload: '{"a": 1}',
  );
  _expect(
    'form() on a JSON body answers 415, not an empty map',
    (wrongType.status, (jsonDecode(wrongType.body)['error'] as Map)['code']),
    (415, 'unsupported_media_type'),
  );

  // -- size cap ------------------------------------------------------------
  lahg.post(
    '/besar',
    handler: (request, params) async {
      final body = await request.text(maxBytes: 16);
      return TextResult('panjang=${body.length}');
    },
  );
  final tooBig = await _fetch(
    lahg,
    '/besar',
    method: 'POST',
    headers: {'content-type': 'text/plain'},
    payload: 'x' * 64,
  );
  final bigEnvelope =
      (jsonDecode(tooBig.body) as Map<String, Object?>)['error']
          as Map<String, Object?>;
  _expect(
    'a body over maxBytes answers 413 payload_too_large',
    (tooBig.status, bigEnvelope['code']),
    (413, 'payload_too_large'),
  );

  // -- effective method & runtime marker -----------------------------------
  lahg.get(
    '/metode',
    handler: (request, params) =>
        TextResult('${request.effectiveMethod}|${request.isRuntimeRequest}'),
  );

  final plain = await _fetch(lahg, '/metode');
  _expect(
    'effectiveMethod defaults to the real method',
    plain.body,
    'GET|false',
  );
  final marked = await _fetch(lahg, '/metode', headers: {'X-Lahg': '1'});
  _expect('isRuntimeRequest sees the X-Lahg header', marked.body, 'GET|true');

  // -- method override -----------------------------------------------------
  final over = Lahg(root: app.path, methodOverride: true);
  over.post(
    '/todos/:id',
    handler: (request, params) => TextResult(request.effectiveMethod),
    methods: const {'POST', 'DELETE', 'PUT'},
  );
  over.post(
    '/hanya-post',
    handler: (request, params) => TextResult('post'),
    methods: const {'POST'},
  );

  final spoofed = await _fetch(
    over,
    '/todos/7',
    method: 'POST',
    headers: {'content-type': 'application/x-www-form-urlencoded'},
    payload: '_method=delete',
  );
  _expect(
    'methodOverride reads _method before routing',
    (spoofed.status, spoofed.body),
    (200, 'DELETE'),
  );

  final spoofedGet = await _fetch(
    over,
    '/todos/7',
    method: 'POST',
    headers: {'content-type': 'application/x-www-form-urlencoded'},
    payload: '_method=PUT',
  );
  _expect(
    'a method the form cannot send is reachable through _method',
    (spoofedGet.status, spoofedGet.body),
    (200, 'PUT'),
  );

  final spoofedMiss = await _fetch(
    over,
    '/todos/7',
    method: 'POST',
    headers: {'content-type': 'application/x-www-form-urlencoded'},
    payload: '_method=PATCH',
  );
  _expect(
    'a method no route accepts answers 405 with the real allowed set',
    (spoofedMiss.status, spoofedMiss.headers['allow']),
    (405, 'DELETE, POST, PUT'),
  );

  final realDelete = await _fetch(over, '/todos/7', method: 'DELETE');
  _expect(
    'a real DELETE still works',
    (realDelete.status, realDelete.body),
    (200, 'DELETE'),
  );

  final noOverride = await _fetch(
    over,
    '/hanya-post',
    method: 'POST',
    headers: {'content-type': 'application/x-www-form-urlencoded'},
    payload: 'judul=bebas',
  );
  _expect('a POST without _method is untouched', noOverride.body, 'post');

  final bogus = await _fetch(
    over,
    '/todos/7',
    method: 'POST',
    headers: {'content-type': 'application/x-www-form-urlencoded'},
    payload: '_method=TRACE',
  );
  _expect(
    'an unsupported _method is ignored, not honoured',
    (bogus.status, bogus.body),
    (200, 'POST'),
  );

  // Off by default: the same request routes as POST.
  final off = Lahg(root: app.path);
  off.post(
    '/todos/:id',
    handler: (request, params) => TextResult(request.effectiveMethod),
    methods: const {'POST', 'DELETE'},
  );
  final untouched = await _fetch(
    off,
    '/todos/7',
    method: 'POST',
    headers: {'content-type': 'application/x-www-form-urlencoded'},
    payload: '_method=delete',
  );
  _expect(
    'methodOverride is off unless requested',
    (untouched.status, untouched.body),
    (200, 'POST'),
  );

  // The override reads through the body cache: a handler still sees the
  // fields after routing has already looked at them.
  final cached = Lahg(root: app.path, methodOverride: true);
  cached.post(
    '/cached',
    handler: (request, params) async {
      final fields = await request.form();
      return TextResult('${request.effectiveMethod}:${fields['_method']}');
    },
    methods: const {'POST', 'DELETE'},
  );
  final afterOverride = await _fetch(
    cached,
    '/cached',
    method: 'POST',
    headers: {'content-type': 'application/x-www-form-urlencoded'},
    payload: '_method=delete',
  );
  _expect(
    'the handler reads the same body the override already consumed',
    (afterOverride.status, afterOverride.body),
    (200, 'DELETE:delete'),
  );

  app.deleteSync(recursive: true);
}

// ---------------------------------------------------------------------------
// RPC: registry + the per-name and dispatcher transport doors
// ---------------------------------------------------------------------------

Future<void> _rpc() async {
  final app = _tempDir();
  final lahg = Lahg(root: app.path);

  lahg.rpc(
    'todos.toggle',
    (call) async => <String, Object?>{
      'id': call.args['id'],
      'selesai': true,
      'path': call.request.uri.path,
      'argCount': call.args.length,
    },
  );
  lahg.rpc('kosong', (call) => <String, Object?>{});
  lahg.rpc(
    'gagal',
    (call) => throw ApiException(
      status: HttpStatus.conflict,
      code: 'sudah_ada',
      message: 'todo itu sudah ada',
    ),
  );

  // -- per-name door -------------------------------------------------------
  final ok = await _fetch(
    lahg,
    '/_lahg/rpc/todos.toggle',
    method: 'POST',
    headers: {'content-type': 'application/json'},
    payload: '{"args":{"id":"7"}}',
  );
  final okState = jsonDecode(ok.body)['state'] as Map;
  _expect(
    'the per-name door answers {"state": ...} with the handler result',
    (ok.status, ok.type, okState['id'], okState['selesai'], okState['path']),
    (200, 'application/json', '7', true, '/_lahg/rpc/todos.toggle'),
  );

  final noArgs = await _fetch(
    lahg,
    '/_lahg/rpc/kosong',
    method: 'POST',
    headers: {'content-type': 'application/json'},
    payload: '{}',
  );
  _expect(
    'a body without "args" runs the handler with an empty map',
    (noArgs.status, noArgs.body),
    (200, '{"state":{}}'),
  );

  final wrongMethod = await _fetch(lahg, '/_lahg/rpc/todos.toggle');
  _expect(
    'GET an action answers 405 with Allow: POST',
    (wrongMethod.status, wrongMethod.headers['allow']),
    (405, 'POST'),
  );

  final stray = await _fetch(
    lahg,
    '/_lahg/rpc/tidak.ada',
    method: 'POST',
    headers: {'content-type': 'application/json'},
    payload: '{"args":{}}',
  );
  _expect(
    'an unregistered action answers 404 unknown_action as JSON',
    (stray.status, stray.type, _errorCode(stray.body)),
    (404, 'application/json', 'unknown_action'),
  );

  final failed = await _fetch(
    lahg,
    '/_lahg/rpc/gagal',
    method: 'POST',
    headers: {'content-type': 'application/json'},
    payload: '{"args":{}}',
  );
  _expect(
    'a failing handler keeps its typed status and JSON envelope',
    (failed.status, _errorCode(failed.body), _errorMessage(failed.body)),
    (409, 'sudah_ada', 'todo itu sudah ada'),
  );

  final badArgs = await _fetch(
    lahg,
    '/_lahg/rpc/kosong',
    method: 'POST',
    headers: {'content-type': 'application/json'},
    payload: '{"args":5}',
  );
  _expect(
    '"args" that are not an object answer 400 invalid_args',
    (badArgs.status, _errorCode(badArgs.body)),
    (400, 'invalid_args'),
  );

  for (final type in [
    'text/plain',
    'application/x-www-form-urlencoded',
    null,
  ]) {
    for (final door in ['/_lahg/rpc/kosong', '/_lahg/rpc']) {
      final crossSite = await _fetch(
        lahg,
        door,
        method: 'POST',
        headers: {'content-type': ?type},
        payload: '{"name":"kosong","args":{}}',
      );
      _expect('$door refuses content type $type', crossSite.status, 415);
    }
  }

  final badJson = await _fetch(
    lahg,
    '/_lahg/rpc/kosong',
    method: 'POST',
    headers: {'content-type': 'application/json'},
    payload: '{oops',
  );
  _expect(
    'a malformed body answers 400 invalid_json',
    (badJson.status, _errorCode(badJson.body)),
    (400, 'invalid_json'),
  );

  // -- dispatcher door -----------------------------------------------------
  final disp = await _fetch(
    lahg,
    '/_lahg/rpc',
    method: 'POST',
    headers: {'content-type': 'application/json'},
    payload: '{"name":"todos.toggle","args":{"id":"9"}}',
  );
  final dispState = jsonDecode(disp.body)['state'] as Map;
  _expect(
    'the dispatcher routes by "name"',
    (disp.status, dispState['id'], dispState['argCount']),
    (200, '9', 1),
  );

  final dispMissing = await _fetch(
    lahg,
    '/_lahg/rpc',
    method: 'POST',
    headers: {'content-type': 'application/json'},
    payload: '{"args":{}}',
  );
  _expect(
    'the dispatcher without a "name" answers 400 missing_action',
    (dispMissing.status, _errorCode(dispMissing.body)),
    (400, 'missing_action'),
  );

  final dispUnknown = await _fetch(
    lahg,
    '/_lahg/rpc',
    method: 'POST',
    headers: {'content-type': 'application/json'},
    payload: '{"name":"booo","args":{}}',
  );
  _expect(
    'the dispatcher forwards an unknown name as 404 unknown_action',
    (dispUnknown.status, _errorCode(dispUnknown.body)),
    (404, 'unknown_action'),
  );

  final dispGet = await _fetch(lahg, '/_lahg/rpc');
  _expect(
    'GET the dispatcher answers 405 with Allow: POST',
    (dispGet.status, dispGet.headers['allow']),
    (405, 'POST'),
  );

  // -- registration validation ---------------------------------------------
  _expectThrows(
    'a duplicate action name throws at registration',
    () => lahg.rpc('todos.toggle', (call) => <String, Object?>{}),
    (error) => error is LahgException,
  );
  _expectThrows(
    'an action name that is not a URL segment throws',
    () => lahg.rpc('a/b', (call) => <String, Object?>{}),
    (error) => error is LahgException,
  );

  app.deleteSync(recursive: true);
}

/// `error.code` of a JSON error envelope.
String? _errorCode(String body) =>
    (jsonDecode(body)['error'] as Map)['code'] as String?;

/// `error.message` of a JSON error envelope.
String? _errorMessage(String body) =>
    (jsonDecode(body)['error'] as Map)['message'] as String?;

// ---------------------------------------------------------------------------
// Hardening: security headers on every response
// ---------------------------------------------------------------------------

Future<void> _hardening() async {
  final lahg = Lahg(root: _fixtures);

  final ok = await _fetch(lahg, '/');
  _expect(
    '200 carries X-Content-Type-Options: nosniff',
    ok.headers['nosniff'],
    'nosniff',
  );
  _expect(
    '200 carries X-Frame-Options: SAMEORIGIN',
    ok.headers['frame'],
    'SAMEORIGIN',
  );
  _expect(
    '200 carries Referrer-Policy',
    ok.headers['referrer'],
    'strict-origin-when-cross-origin',
  );

  final missing = await _fetch(lahg, '/missing');
  _expect(
    '404 carries the security headers',
    missing.headers['nosniff'],
    'nosniff',
  );

  final asset = await _fetch(lahg, '/styles.css');
  _expect(
    'asset responses carry the security headers',
    asset.headers['frame'],
    'SAMEORIGIN',
  );

  final post = await _fetch(lahg, '/', method: 'POST');
  _expect(
    '405 carries the security headers',
    post.headers['nosniff'],
    'nosniff',
  );
}

/// Serves a tiny app with a broken module and returns the HTTP result.
Future<({int status, String body})> _serveAndFetch(
  String moduleName,
  String source,
  String path, {
  bool exposeErrors = false,
}) async {
  final dir = _tempDir();
  File('${dir.path}${Platform.pathSeparator}$moduleName')
      .writeAsStringSync(source);
  File('${dir.path}${Platform.pathSeparator}index.html').writeAsStringSync(
    '<html><body><div module="$moduleName"></div></body></html>',
  );
  final lahg = Lahg(root: dir.path, exposeErrors: exposeErrors);
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen(lahg.respond);

  try {
    final client = HttpClient();
    try {
      final request = await client.getUrl(
        Uri(
          scheme: 'http',
          host: InternetAddress.loopbackIPv4.address,
          port: server.port,
          path: path,
        ),
      );
      final response = await request.close();
      final body = await utf8.decoder.bind(response).join();
      return (status: response.statusCode, body: body);
    } finally {
      client.close(force: true);
    }
  } finally {
    await server.close(force: true);
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {
      // best effort
    }
  }
}

// ---------------------------------------------------------------------------
// Regression: bugs found and fixed while building the package
// ---------------------------------------------------------------------------

void _regression() {
  // CSS collected while rendering must be injected (lazy css callback).
  _expect(
    'CSS-in-JS used inside a module appears in the same render',
    Lahg(root: _fixtures).render().contains(
      '.lahg${contentHash('color: blue; font-weight: bold;')} {color: blue;',
    ),
    true,
  );
}

// ---------------------------------------------------------------------------
// Package imports (integration): a served page imports a package by name
// ---------------------------------------------------------------------------

Future<void> _packageImports() async {
  final dir = _tempDir();
  final sep = Platform.pathSeparator;
  void write(String relative, String source) {
    final file = File('${dir.path}$sep${relative.replaceAll('/', sep)}');
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(source);
  }

  // The package sits *outside* the app root — `pub get` would put it in the
  // pub cache; here it is a sibling directory of the app.
  write(
    'pkg/lib/tanda.lah',
    'export default () => <b class="tanda">dari paket</b>;',
  );
  write('pkg/lib/tanda.css', '.tanda { color: teal; }');
  write('app/.dart_tool/package_config.json', '''
{
  "configVersion": 2,
  "packages": [
    { "name": "demo_ui", "rootUri": "../../pkg", "packageUri": "lib/", "languageVersion": "3.14" }
  ],
  "generator": "lahg_test"
}
''');
  write('app/views/index.lah', '''
import Tanda from 'package:demo_ui/tanda.lah';
import 'package:demo_ui/tanda.css';

function Index() {
  return (
    <main>
      <title>Paket</title>
      <h1>Halaman</h1>
      <Tanda />
    </main>
  );
}

export default Index;
''');

  final lahg = Lahg(root: '${dir.path}${sep}app', views: 'views');

  final home = await _fetch(lahg, '/');
  _expect(
    'a page that imports a package answers 200',
    home.status,
    HttpStatus.ok,
  );
  _expect(
    'the served body carries the package component',
    home.body.contains('<b class="tanda">dari paket</b>'),
    true,
  );
  _expect(
    'the package stylesheet is injected into the document',
    home.body.contains('.tanda { color: teal; }'),
    true,
  );
  _expect(
    'the stylesheet is keyed by its package name',
    home.body.contains('/* package:demo_ui/tanda.css */'),
    true,
  );
  _expect(
    'the page is still assembled into a full document',
    home.body.contains('<title>Paket</title>') &&
        home.body.trim().endsWith('</html>'),
    true,
  );

  // The package lives outside the root, so nothing about it is reachable:
  // its source is not an asset, not a route, and neither is the file that
  // maps package names to directories.
  _expect(
    'a package file outside the root never resolves as an asset',
    lahg.resolveAsset('/../pkg/lib/tanda.lah'),
    null,
  );
  _expect(
    'a package source is never a page',
    lahg.resolvePage('/tanda.lah'),
    null,
  );
  _expect(
    'the package config is not served as an asset',
    lahg.resolveAsset('/.dart_tool/package_config.json'),
    null,
  );
  _expect('only the app page becomes a route', lahg.pages.join(', '), '/');

  dir.deleteSync(recursive: true);
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

Directory _tempDir() => Directory.systemTemp.createTempSync('lahg_test');

void _expect(String name, Object? actual, Object? expected) {
  _checks++;
  final passed = actual == expected;
  if (!passed) {
    _failures++;
  }
  stdout.writeln(
    '${passed ? 'PASS' : 'FAIL'} $name'
    '${passed ? '' : '\n     actual:   $actual\n     expected: $expected'}',
  );
}

void _expectThrows(
  String name,
  Object? Function() body,
  bool Function(Object error) matches,
) {
  _checks++;
  String detail;
  bool passed;
  try {
    final value = body();
    passed = false;
    detail = 'no exception, returned: $value';
  } catch (error) {
    if (matches(error)) {
      passed = true;
      detail = '';
    } else {
      passed = false;
      detail = 'wrong error type: ${error.runtimeType}: $error';
    }
  }
  if (!passed) {
    _failures++;
  }
  stdout.writeln(
    '${passed ? 'PASS' : 'FAIL'} $name'
    '${passed ? '' : '\n     $detail'}',
  );
}

void _section(String name) {
  stdout.writeln('');
  stdout.writeln('== $name');
}
