/// Serving the static files of a production build.
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:lahg_server/lahg_server.dart';
import 'package:test/test.dart';

import 'http_support.dart';

const _year = 'max-age=31536000, immutable';

void main() {
  late Directory output;

  /// A build whose files are [public] (URL to content) and [scripts].
  BuildAssets build(
    Map<String, String> views,
    Map<String, String> public, {
    Map<String, String> scripts = const {},
    Set<String> plain = const {},
  }) {
    output = appWith({
      for (final MapEntry(:key, :value) in views.entries)
        'app/views/$key': value,
      for (final MapEntry(:key, :value) in public.entries)
        'app/public$key': value,
      for (final MapEntry(:key, :value) in scripts.entries) key: value,
    });
    BuildAsset asset(String url, String file, String content) {
      final digest = '${sha256.convert(utf8.encode(content))}';
      return BuildAsset(
        url: plain.contains(url)
            ? url
            : AssetManifest.hashedPath(url, digest.substring(0, 10)),
        file: file,
        bytes: content.length,
        gzipBytes: 1,
        sha256: digest,
      );
    }

    final assets = BuildAssets({
      for (final MapEntry(:key, :value) in public.entries)
        key: asset(key, 'app/public$key', value),
      for (final MapEntry(:key, :value) in scripts.entries)
        '/_lahg/${key == 'lahg.js' ? 'runtime.js' : key}': asset(
          '/_lahg/${key == 'lahg.js' ? 'runtime.js' : key}',
          key,
          value,
        ),
    });
    File('${output.path}/assets.json').writeAsStringSync(jsonEncode(assets));
    return BuildAssets.read(File('${output.path}/assets.json'));
  }

  Future<TestServer> run(
    BuildAssets assets, {
    void Function(Lahg lahg)? routes,
  }) async {
    final lahg = Lahg(
      root: '${output.path}/app',
      views: 'views',
      publicDir: 'public',
      clientRuntime: '${output.path}/lahg.js',
      watchFiles: false,
      assets: assets,
    );
    routes?.call(lahg);
    final http = await HttpServer.bind('127.0.0.1', 0);
    addTearDown(() => http.close(force: true));
    http.listen(lahg.serve);
    // Only used as a client.
    return TestServer.forClient(http.port);
  }

  test('pages use the hashed address, which never expires', () async {
    final assets = build(
      {
        'index.lah':
            'function P() { return <div><img src="/logo.svg" /><a href="/logo.svg">{asset("/logo.svg")}</a></div>; }\n'
            'export default P;',
        'whole.lah': 'export default () => <html><head><link rel="stylesheet" href="/site.css" /></head><body></body></html>;',
      },
      {'/logo.svg': '<svg/>', '/site.css': 'a{}', '/plain name.txt': 'x'},
      plain: {'/plain name.txt'},
    );
    final server = await run(assets);
    final logo = assets.files['/logo.svg']!.url;
    expect(logo, matches(r'^/logo\.[0-9a-f]{10}\.svg$'));
    final html = (await server.get('/')).body;
    expect(html, contains('<img src="$logo"'));
    expect(html, contains('<a href="/logo.svg">$logo</a>'));
    expect(
      (await server.get('/whole')).body,
      contains('href="${assets.files['/site.css']!.url}"'),
    );

    final hashed = await server.get(logo);
    expect((hashed.status, hashed.body), (200, '<svg/>'));
    expect(hashed['cache-control'], 'public, $_year');
    expect(
      hashed['etag'],
      '"${assets.files['/logo.svg']!.sha256.substring(0, 32)}"',
    );
    expect(
      (await server.get(logo, {'if-none-match': hashed['etag']!})).status,
      304,
    );
    // The original address keeps working and keeps being checked.
    final plain = await server.get('/logo.svg');
    expect((plain.body, plain['cache-control']), ('<svg/>', 'no-cache'));
    expect((await server.get('/plain%20name.txt')).body, 'x');
    // The address of another version is nothing.
    expect((await server.get('/logo.0123456789.svg')).status, 404);
    expect((await server.send('POST', logo)).status, 405);
  });

  test('a rule about a file also covers its hashed address', () async {
    final assets = build({}, {'/report.txt': 'secret', '/open.txt': 'open'});
    final sessions = SessionManager(store: MemorySessionStore(), secure: false);
    final server = await run(
      assets,
      routes: (lahg) => lahg
        ..useSessions(sessions)
        ..get(
          '/in',
          handler: (request, _) async {
            await request.context.session.set('in', true);
            return const TextResult('in');
          },
        )
        ..use((request, next) async {
          if (request.context.path == '/report.txt' &&
              !request.context.session.exists) {
            throw ApiException.unauthenticated();
          }
          await next();
        }),
    );
    final report = assets.files['/report.txt']!.url;
    expect((await server.get(report)).status, 401);
    final cookie = (await server.get('/in'))['set-cookie']!.split(';').first;
    final allowed = await server.get(report, {'cookie': cookie});
    expect((allowed.status, allowed.body), (200, 'secret'));
    // Kept by this browser, by nobody else.
    expect(allowed['cache-control'], 'private, $_year');
    expect(
      (await server.get(assets.files['/open.txt']!.url))['cache-control'],
      'public, $_year',
    );
  });

  test('scripts are served and announced by their address', () async {
    const counter =
        'function P() { const [n, setN] = useState(0); return <button onClick={() => setN(n + 1)}>{n}</button>; }\nexport default P;';
    final assets = build(
      {
        'index.lah': counter,
        'form.lah': 'function F() { return <form data-lahg-post="/x"></form>; }\nexport default F;',
        'plain.lah': page('x'),
      },
      {},
      scripts: {'lahg.js': 'main()', 'islands.js': 'islands()'},
    );
    final server = await run(assets);
    final runtime = assets.files['/_lahg/runtime.js']!.url;
    final islands = assets.files['/_lahg/islands.js']!.url;
    final script = '<script defer src="$runtime"></script>';
    final preload = '<link rel="preload" as="script" href="$islands">';
    expect(
      (await server.get('/')).body,
      allOf(contains(script), contains(preload)),
    );
    expect(
      (await server.get('/form')).body,
      allOf(contains(script), isNot(contains(preload))),
    );
    expect((await server.get('/plain')).body, isNot(contains('_lahg/')));
    for (final (url, body) in [(runtime, 'main()'), (islands, 'islands()')]) {
      final reply = await server.get(url);
      expect((reply.status, reply.body), (200, body));
      expect(reply['cache-control'], 'public, $_year');
      expect(reply.mime, 'text/javascript');
    }
    final plain = await server.get('/_lahg/runtime.js');
    expect((plain.body, plain['cache-control']), ('main()', 'no-cache'));
    expect((await server.get('/_lahg/nothing.js')).status, 404);
  });

  test('a broken list is refused', () {
    final folder = appWith({
      'a.json': '{',
      'b.json': '{"format": 2, "files": {}}',
      'c.json': '{"format": 1, "files": {"/a": {"url": "/a"}}}',
    });
    for (final name in ['a.json', 'b.json', 'c.json', 'missing.json']) {
      expect(
        () => BuildAssets.read(File('${folder.path}/$name')),
        throwsA(isA<ConfigurationError>()),
        reason: name,
      );
    }
  });
}
