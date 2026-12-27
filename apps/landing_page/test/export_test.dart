import 'dart:convert';
import 'dart:io';

import 'package:landing_page/content.dart';
import 'package:test/test.dart';

import '../tool/export_site.dart';

Answer page(String body, {int status = 200, String? policy}) => Answer(
  status,
  utf8.encode('<head>\n<meta charset="UTF-8">\n</head>$body'),
  html: true,
  policy: policy,
);

Map<String, String> export(Map<String, Answer> answers, [String base = '']) =>
    staticFiles(
      answers,
      base,
    ).map((path, bytes) => MapEntry(path, utf8.decode(bytes)));

void main() {
  group('addresses', () {
    String move(String html) => rewriteAddresses(html, (path) => '/lahg$path');

    test('move in attributes and styles', () {
      expect(
        move(
          '<a class="x" href="/docs?q=a&amp;b=c#d">/docs</a>'
          '<style>a { src: url("/a.woff2") url("data:x") }</style>'
          '<script defer src="/r.js"></script>',
        ),
        '<a class="x" href="/lahg/docs?q=a&amp;b=c#d">/docs</a>'
        '<style>a { src: url("/lahg/a.woff2") url("data:x") }</style>'
        '<script defer src="/lahg/r.js"></script>',
      );
    });

    test('stay when they are not of this site, or not an address', () {
      const html =
          '<a href="https://a.b/c">x</a><a href="//a.b/c">x</a>'
          '<a href="#top">x</a><!-- <a href="/c"> -->'
          '<code>&lt;a href="/about"></code>'
          '<script>const a = \'<a href="/c">\';</script>';
      expect(move(html), html);
    });

    test('move in the state of islands', () {
      final moved = move(
        '<div data-lahg-state="{&quot;a&quot;:[{&quot;href&quot;:&quot;/b&quot;,'
        '&quot;text&quot;:&quot;/b &lt;i&gt; &amp;amp;&quot;}]}"></div>'
        '<script type="application/json" id="x">'
        r'{"a":[{"href":"/b","text":"\u003c/script>"}]}</script>',
      );
      expect(
        moved,
        '<div data-lahg-state="{&quot;a&quot;:[{&quot;href&quot;:&quot;/lahg/b&quot;,'
        '&quot;text&quot;:&quot;/b &lt;i&gt; &amp;amp;&quot;}]}"></div>'
        '<script type="application/json" id="x">'
        r'{"a":[{"href":"/lahg/b","text":"\u003c/script>"}]}</script>',
      );
    });
  });

  group('files', () {
    test('a page with pages below it becomes a folder', () {
      final files = export({
        '/404': page('', status: 404),
        '/': page('<a href="/docs#x">'),
        '/docs': page('<a href="/docs/a">'),
        '/docs/a': page('<a href="/"><form action="/docs" method="get">'),
        '/a.svg': Answer(200, utf8.encode('<a href="/">')),
      }, '/lahg');
      expect(files.keys, {
        '404.html',
        'index.html',
        'docs/index.html',
        'docs/a.html',
        'a.svg',
      });
      expect(files['index.html'], contains('href="/lahg/docs/#x"'));
      expect(files['docs/index.html'], contains('href="/lahg/docs/a"'));
      expect(files['docs/a.html'], contains('href="/lahg/"'));
      expect(files['docs/a.html'], contains('action="/lahg/docs/"'));
      expect(files['a.svg'], '<a href="/">');
    });

    test('pages carry their security policy', () {
      final files = export({
        '/': page('', policy: "default-src 'self'; frame-ancestors 'self'"),
      });
      expect(
        files['index.html'],
        contains(
          '<meta charset="UTF-8">\n<meta http-equiv="Content-Security-Policy" '
          'content="default-src \'self\'">',
        ),
      );
    });

    test('a page that needs a server is refused', () {
      for (final body in [
        '<form data-lahg-rpc="greet">',
        '<button data-lahg-post="/x">',
        '<form action="/" method="post">',
      ]) {
        expect(
          () => export({'/': page(body)}),
          throwsFormatException,
          reason: body,
        );
      }
      expect(export({'/': page('<code>method="post"</code>')}), hasLength(1));
    });

    test('refuses a base that is not a path', () {
      for (final base in ['lahg', '/lahg/', 'https://a.b', '/a b']) {
        expect(
          exportSite(Directory('unused'), base: base),
          throwsFormatException,
          reason: base,
        );
      }
    });
  });

  test('exports the website, and every address in it is a file', () async {
    final out = Directory.systemTemp.createTempSync('lahg_site');
    addTearDown(() => out.deleteSync(recursive: true));
    await exportSite(out, base: '/lahg');

    final pages = [
      for (final section in Content.load().navigation)
        for (final page in section['pages']! as List<Object?>)
          (page! as Map<String, Object?>)['slug'],
    ];
    for (final path in [
      'index',
      '404',
      'docs/index',
      for (final slug in pages) 'docs/$slug',
    ]) {
      final html = File('${out.path}/$path.html').readAsStringSync();
      expect(html, contains('http-equiv="Content-Security-Policy"'));
      rewriteAddresses(html, (address) {
        expect(address, startsWith('/lahg/'), reason: path);
        final file = Uri.parse(address).path.substring('/lahg/'.length);
        expect(
          [
            file.isEmpty || file.endsWith('/') ? '${file}index.html' : file,
            '$file.html',
          ].any((name) => File('${out.path}/$name').existsSync()),
          isTrue,
          reason: '$path: $address',
        );
        return address;
      });
    }
  }, timeout: const Timeout(Duration(minutes: 5)));
}
