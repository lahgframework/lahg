// Test harness for lahg_server: document rendering, automatic routing and
// HTTP behaviour (no external dependencies).
//
// Categories: document rendering, auto-routing, server errors, regression.
// Engine-only tests (JSX parser/interpreter, CSS) live in lahg_render.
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

  _section('Hardening');
  await _hardening();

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
    html.contains('<section class="card"><h2>Kartu</h2><p>Isi kartu</p></section>'),
    true,
  );

  _expect(
    'list rendering inside components',
    html.contains('<li class="item">1. Satu</li>'),
    true,
  );

  _expect(
    'imported stylesheet is injected into head',
    html.contains('<style>') && html.indexOf('<style>') < html.indexOf('</head>'),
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
    html.contains('<title>Lahg Demo</title>') && html.trim().endsWith('</html>'),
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
  _expect(
    'unknown route resolves to null',
    lahg.resolvePage('/missing'),
    null,
  );
  _expect(
    'path traversal cannot escape the root',
    lahg.resolvePage('/../../pubspec.yaml'),
    null,
  );
  _expect(
    '404.html is not a public route',
    lahg.resolvePage('/404'),
    null,
  );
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
  _expect(
    'GET /about has Content-Type text/html',
    about.type,
    'text/html',
  );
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
    login.body.startsWith('<!DOCTYPE html>') && login.body.trim().endsWith('</html>'),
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
  _expect('GET /app.jsx responds 404 (source leak closed)', jsxSource.status, HttpStatus.notFound);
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
  _expect(
    'GET /styles.css has Content-Type text/css',
    asset.type,
    'text/css',
  );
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
  File('${broken.path}/bad.jsx').writeAsStringSync('function B() { throw "gagal"; }\nexport default B;');
  File('${broken.path}/index.html')
      .writeAsStringSync('<html><body><div module="bad.jsx"></div></body></html>');
  final brokenResponse = await _fetch(Lahg(root: broken.path, exposeErrors: true), '/');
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
Future<({int status, String? type, String body, Map<String, String> headers})> _fetch(
  Lahg lahg,
  String path, {
  String method = 'GET',
  String query = '',
  bool followRedirects = true,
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
    lahg.resolvePage('/tentang')?.replaceAll('\\', '/').endsWith('views/tentang.lah'),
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
  lahg.post('/api/sapa', handler: (request, params) =>
      JsonResult({'halo': 'dunia'}));
  lahg.get('/api/hello/:name',
      handler: (request, params) => TextResult('Halo ${params['name']}'));
  lahg.redirect('/lama', to: '/tentang');
  lahg.redirect('/pindah/:id', to: '/tulisan/:id');
  lahg.group('/admin', (admin) {
    admin.get('/dashboard', file: 'views/dashboard.lah');
  });
  lahg.get('/produk/baru', file: 'views/tentang.lah');
  lahg.get('/produk/:slug', file: 'views/dashboard.lah');
  lahg.any('/unduh/*sisa',
      handler: (request, params) => TextResult('sisa=${params['sisa']}'));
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
  _expect('*rest captures the remainder', wildcard.body, 'sisa=gambar/logo.png');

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
    lahg.declaredRoutes.map((route) => route.pattern).contains('/tulisan/:slug'),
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
    true
  );
  _expect('provider receives the page path', seenPage, 'page.lah');
  _expect('provider receives the route params', seenParam, 'route-7');
  _expect(
    'route params win over provider values (reserved)',
    html.contains('<p id="route">route-7</p>'),
    true
  );
  _expect(
    'query wins over provider values (reserved)',
    html.contains('<p id="search">x</p>'),
    true
  );

  final app = LahgServer(
    root: dir.path,
    data: (page, params, query) => {'items': <Object?>['gamma']},
  );
  final serverHtml = app.lahg.renderPage('page.lah', {}, {});
  _expect(
    'LahgServer passes data: through to the Lahg instance',
    serverHtml.contains('<li>gamma</li>'),
    true
  );

  final plain = Lahg(root: dir.path).renderPage('page.lah', {}, {});
  _expect(
    'without a provider the page still renders (empty items)',
    plain.contains('<ul></ul>'),
    true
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
    (error) =>
        error is LahgException && '$error'.contains('renderPageAsync'),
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
  _expect('200 carries X-Lahg-Version', ok.headers['version'], lahgServerVersion);

  final routed = await _fetch(lahg, '/halo');
  _expect(
    'a code-first PageRoute renders through the async host',
    routed.body.contains('<li>dua</li>'),
    true,
  );
  _expect('the routed response is versioned too', routed.headers['version'], lahgServerVersion);

  final missing = await _fetch(lahg, '/tidak-ada');
  _expect('404 carries X-Lahg-Version', missing.headers['version'], lahgServerVersion);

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
    interactive.indexOf(clientRuntimeTag) <
        interactive.indexOf('</head>') &&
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
  _expect('the runtime script body is the artifact', served.body,
      '/* lahg runtime */');
  _expect('the runtime script carries nosniff', served.headers['nosniff'],
      'nosniff');

  final head = await _fetch(on, clientRuntimeUrl, method: 'HEAD');
  _expect('HEAD on the runtime answers 200', head.status, 200);

  final unbuilt = await _fetch(
    Lahg(root: fixtures, clientRuntime: missing),
    clientRuntimeUrl,
  );
  _expect('an unbuilt runtime answers 404', unbuilt.status, 404);
  _expect('the 404 says it is not built', unbuilt.body.contains('not built'),
      true);
  _expect('the 404 names the build command',
      unbuilt.body.contains('build.dart'), true);

  final none = await _fetch(Lahg(root: fixtures), clientRuntimeUrl);
  _expect('without a configured runtime the URL is a plain 404', none.status,
      404);

  // The URL is infrastructure: a path bending through it must never resolve
  // as a page — `_`-prefixed segments stay private.
  final asPage = await _fetch(on, '/_lahg/runtime.js/../interactive');
  _expect('the runtime path cannot be bent into a page route', asPage.status,
      404);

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
  File('${nested.path}/outer.jsx').writeAsStringSync('export default <section>OUTER</section>;');
  File('${nested.path}/inner.jsx').writeAsStringSync('export default <section>INNER</section>;');
  File('${nested.path}/nested.html').writeAsStringSync('''
<html><body>
<div module="outer.jsx"><div module="inner.jsx"></div></div>
</body></html>
''');
  final nestedHtml = Lahg(root: nested.path).render('nested.html');
  _expect(
    'nested module placeholders do not corrupt the document',
    nestedHtml.contains('<section>OUTER</section>') && nestedHtml.contains('</html>'),
    true,
  );

  // Self-closing module placeholder ------------------------------------------
  final selfClose = _tempDir();
  File('${selfClose.path}/one.jsx').writeAsStringSync('export default <b>ONE</b>;');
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
  File('${noHead.path}/n.html')
      .writeAsStringSync('<html><body><div module="n.jsx"></div></body></html>');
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
  File('${bare.path}/b.html').writeAsStringSync('<html><body><p>bare</p></body></html>');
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
  File('${unclosed.path}/u2.html').writeAsStringSync('<html><body><div module="x.jsx">');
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
  _expect(
    'error response is a 500 with the message',
    errorResponse,
    (status: 500, body: 'Lahg error: kaboom'),
  );
}

// ---------------------------------------------------------------------------
// Hardening: security headers on every response
// ---------------------------------------------------------------------------

Future<void> _hardening() async {
  final lahg = Lahg(root: _fixtures);

  final ok = await _fetch(lahg, '/');
  _expect('200 carries X-Content-Type-Options: nosniff', ok.headers['nosniff'], 'nosniff');
  _expect('200 carries X-Frame-Options: SAMEORIGIN', ok.headers['frame'], 'SAMEORIGIN');
  _expect(
    '200 carries Referrer-Policy',
    ok.headers['referrer'],
    'strict-origin-when-cross-origin',
  );

  final missing = await _fetch(lahg, '/missing');
  _expect('404 carries the security headers', missing.headers['nosniff'], 'nosniff');

  final asset = await _fetch(lahg, '/styles.css');
  _expect('asset responses carry the security headers', asset.headers['frame'], 'SAMEORIGIN');

  final post = await _fetch(lahg, '/', method: 'POST');
  _expect('405 carries the security headers', post.headers['nosniff'], 'nosniff');
}

/// Serves a tiny app with a broken module and returns the HTTP result.
Future<({int status, String body})> _serveAndFetch(
  String moduleName,
  String source,
  String path, {
  bool exposeErrors = false,
}) async {
  final dir = _tempDir();
  File('${dir.path}${Platform.pathSeparator}$moduleName').writeAsStringSync(source);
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
    Lahg(root: _fixtures)
        .render()
        .contains('.lahg${contentHash('color: blue; font-weight: bold;')} {color: blue;'),
    true,
  );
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
