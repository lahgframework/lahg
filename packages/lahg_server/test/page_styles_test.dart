/// How the styles of a page reach browsers in a production build.
library;

import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:lahg_server/lahg_server.dart';
import 'package:test/test.dart';

import 'http_support.dart';

const _site = 'body{color:red}';
const _more = 'h1{color:blue}';

/// What browsers say when somebody types an address, and follows a link.
const _typed = {'sec-fetch-mode': 'navigate', 'sec-fetch-site': 'none'};
const _linked = {'sec-fetch-mode': 'navigate', 'sec-fetch-site': 'same-origin'};

const _embedded =
    '<style>\n/* styles/site.css */\n$_site\n/* styles/small.css */\n'
    'p{margin:0}\n/* styles/more.css */\n$_more\n</style>';

void main() {
  const page =
      "import '../styles/site.css';\nimport '../styles/small.css';\n"
      "import '../styles/more.css';\n"
      'export default ({ late }) => <main>Hello {late}</main>;';

  /// A build with the page `index.lah`, and [files] as its stylesheets.
  Future<(TestServer, BuildAssets)> run({
    Map<String, String> files = const {
      'styles/site.css': _site,
      'styles/more.css': _more,
    },
    Map<String, String> sources = const {},
    PageDataProvider? data,
    void Function(Lahg lahg)? routes,
  }) async {
    final output = appWith({
      'app/views/index.lah': page,
      'app/styles/site.css': _site,
      'app/styles/small.css': 'p{margin:0}',
      'app/styles/more.css': _more,
      for (final MapEntry(:key, :value) in sources.entries) 'app/$key': value,
      for (final MapEntry(:key, :value) in files.entries) key: value,
    });
    final assets = BuildAssets({
      for (final MapEntry(:key, :value) in files.entries)
        '${BuildAssets.stylesPath}$key': BuildAsset(
          url: AssetManifest.hashedPath(
            '/_lahg/${key.split('/').last}',
            '${sha256.convert(value.codeUnits)}'.substring(0, 10),
          ),
          file: key,
          bytes: value.length,
          gzipBytes: 1,
          sha256: '${sha256.convert(value.codeUnits)}',
        ),
    }, directory: output.path);
    final lahg = Lahg(
      root: '${output.path}/app',
      views: 'views',
      watchFiles: false,
      assets: assets,
      data: data,
    );
    routes?.call(lahg);
    final http = await HttpServer.bind('127.0.0.1', 0);
    addTearDown(() => http.close(force: true));
    http.listen(lahg.serve);
    return (TestServer.forClient(http.port), assets);
  }

  String link(BuildAssets assets, String file) =>
      '<link rel="stylesheet" href="${assets.files['${BuildAssets.stylesPath}$file']!.url}">';

  test('the first page has them, the next ones link them', () async {
    final (server, assets) = await run();
    final first = (await server.get('/', _typed)).body;
    expect(first, contains(_embedded));
    for (final MapEntry(:value) in assets.files.entries) {
      expect(
        first,
        contains('<link rel="prefetch" href="${value.url}" as="style">'),
      );
    }

    // In the order of the imports, which decides between equal rules.
    final next = (await server.get('/', _linked)).body;
    expect(
      next,
      contains(
        '${link(assets, 'styles/site.css')}\n'
        '<style>\n/* styles/small.css */\np{margin:0}\n</style>\n'
        '${link(assets, 'styles/more.css')}\n',
      ),
    );
    expect(next, isNot(contains(_site)));
    expect(next, isNot(contains('prefetch')));

    final file = await server.get(
      assets.files['${BuildAssets.stylesPath}styles/site.css']!.url,
    );
    expect((file.status, file.body, file.mime), (200, _site, 'text/css'));
    expect(file['cache-control'], 'public, max-age=31536000, immutable');
  });

  test('who does not say where they come from get complete pages', () async {
    final (server, _) = await run();
    for (final headers in [
      const <String, String>{},
      // A script loads the page to take something out of it.
      const {'sec-fetch-mode': 'cors', 'sec-fetch-site': 'same-origin'},
    ]) {
      final body = (await server.get('/', headers)).body;
      expect(body, contains(_embedded));
      expect(body, isNot(contains('<link')));
    }
    final other = {..._linked, 'sec-fetch-site': 'cross-site'};
    expect((await server.get('/', other)).body, contains(_embedded));
  });

  test('either form is current when the page did not change', () async {
    final (server, _) = await run(
      data: (_, _, query) => {'late': query['q'] ?? ''},
    );
    final tags = {
      for (final headers in [_typed, _linked, const <String, String>{}])
        (await server.get('/', headers))['etag'],
    };
    expect(tags.single, startsWith('W/"'));
    final had = {'if-none-match': tags.single!};
    expect((await server.get('/', {..._typed, ...had})).status, 304);
    expect((await server.get('/', {..._linked, ...had})).status, 304);
    expect((await server.get('/?q=x', {..._linked, ...had})).status, 200);
  });

  test('pages that shared caches keep are complete', () async {
    final (server, _) = await run(
      routes: (lahg) => lahg
        ..get(
          '/public',
          file: 'views/index.lah',
          middleware: [
            cache(const CachePolicy.public(maxAge: Duration(minutes: 5))),
          ],
        )
        ..get(
          '/own',
          file: 'views/index.lah',
          middleware: [
            cache(const CachePolicy.private(maxAge: Duration(minutes: 5))),
          ],
        ),
    );
    expect((await server.get('/public', _linked)).body, contains(_embedded));
    expect(
      (await server.get('/own', _linked)).body,
      isNot(contains(_embedded)),
    );
  });

  test('a content policy that forbids files is respected', () async {
    for (final (policy, allowed) in [
      (hydrationSafeCsp, true),
      ("default-src 'self'; style-src 'unsafe-inline'", false),
      ("default-src 'none'; style-src-elem 'self' 'unsafe-inline'", true),
      ("default-src 'none'", false),
      ("script-src 'self'", true),
    ]) {
      final (server, _) = await run(
        routes: (lahg) =>
            lahg.use(securityHeaders(contentSecurityPolicy: policy)),
      );
      final body = (await server.get('/', _linked)).body;
      expect(body.contains('rel="stylesheet"'), allowed, reason: policy);
      expect(
        (await server.get('/', _typed)).body.contains('prefetch'),
        allowed,
        reason: policy,
      );
    }
  });

  test('a page that is open during an update finds the new ones', () async {
    final (server, _) = await run();
    final old = await server.get('/_lahg/site.0123456789.css');
    expect((old.status, old.body), (200, _site));
    expect(old['cache-control'], 'no-cache');
    expect((await server.get('/_lahg/other.0123456789.css')).status, 404);
    expect((await server.get('/_lahg/site.css')).status, 404);

    // Which one is meant cannot be told.
    final (two, _) = await run(
      files: {'styles/site.css': _site, 'parts/site.css': _more},
    );
    expect((await two.get('/_lahg/site.0123456789.css')).status, 404);
  });

  test('they are there where a page may be shown', () async {
    final (server, assets) = await run(
      routes: (lahg) => lahg.use((request, next) async {
        if (request.context.path != '/') throw ApiException.unauthenticated();
        await next();
      }),
    );
    expect((await server.get('/', _linked)).status, 200);
    for (final asset in assets.files.values) {
      expect((await server.get(asset.url)).status, 200);
    }
    expect((await server.get('/_lahg/runtime.js')).status, 401);
    expect(
      (await server.send('POST', assets.files.values.first.url)).status,
      401,
    );
  });

  test('rules that are not those of the file stay in the page', () async {
    final (server, assets) = await run(
      files: {'styles/site.css': 'body{color:green}', 'styles/more.css': _more},
    );
    final body = (await server.get('/', _linked)).body;
    expect(body, contains('<style>\n/* styles/site.css */\n$_site'));
    expect(body, contains(link(assets, 'styles/more.css')));
  });

  test('a rule that only counts at the start keeps its place', () async {
    final (server, _) = await run(
      sources: {'styles/small.css': '@import "/x.css";'},
    );
    final body = (await server.get('/', _linked)).body;
    expect(body, isNot(contains('<link')));
    expect('<style>'.allMatches(body), hasLength(1));
  });

  test('a page that waits for data links them in its first piece', () async {
    final (server, assets) = await run(
      data: (_, _, _) => {
        'late': Deferred(
          Future.delayed(const Duration(milliseconds: 30), () => 'you'),
        ),
      },
    );
    final body = (await server.get('/', _linked)).body;
    expect(body, contains('Hello you'));
    expect(
      body.indexOf(link(assets, 'styles/site.css')),
      inExclusiveRange(0, body.indexOf('</head>')),
    );
    expect((await server.get('/', _typed)).body, contains(_embedded));
  });
}
