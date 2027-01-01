import 'dart:io';

import 'package:lahg_cli/src/exit_codes.dart';
import 'package:lahg_cli/src/project/html_page.dart';
import 'package:lahg_compiler/lahg_compiler.dart';
import 'package:test/test.dart';

import 'support.dart';

const _pubspec = 'name: app\ndependencies:\n  lahg_server: any\n';

void main() {
  late Directory folder;
  setUp(() => folder = temporaryFolder());

  String read(String path) => File('${folder.path}/$path').readAsStringSync();
  bool exists(String path) => File('${folder.path}/$path').existsSync();

  test('an application of .jsx and .html becomes one of .lah', () async {
    writeFiles(folder, {
      'pubspec.yaml': _pubspec,
      'views/index.html':
          '<!DOCTYPE html>\n<html lang="id">\n<head>\n'
          '  <title>Demo</title>\n</head>\n<body class="app">\n'
          '  <div id="root" module="../components/app.jsx"></div>\n'
          '  <a href="/about.html">About</a>\n</body>\n</html>\n',
      'views/about.html': '<p>About</p>',
      'views/404.html': '<h1>Nothing here</h1>',
      'views/shop.html': '<title>Shop</title><div module="shop.jsx"></div>',
      'views/shop.jsx': 'export default () => <p>shop</p>;\n',
      'views/card.lah':
          "import { Card } from '../components/card.jsx';\n\n"
          'export default () => <Card />;\n',
      'components/app.jsx':
          "import './app.css';\nimport { Card } from \"./card.jsx\";\n\n"
          'export default () => <Card />;\n',
      'components/app.css': 'p {}',
      'components/card.jsx': 'export function Card() { return <b>card</b>; }\n',
      'tool/report.html': '<p>of a tool</p>',
      'lib/app.dart':
          "final a = Route('/x', file: 'views/about.html');\n"
          "final b = render('components/app.jsx');\n"
          "final d = render('views/shop.jsx');\n"
          "final c = 'https://example.com/other.html';\n",
    });
    final before = read('lib/app.dart');

    var (code, output) = await lahg(folder, ['migrate', '--check']);
    expect(code, ExitCode.failure, reason: output);
    expect(output, contains('views/index.html -> views/index.lah'));
    expect(output, contains('9 files to change, 1 places to look at'));
    expect(read('lib/app.dart'), before);
    expect(exists('views/index.lah'), isFalse);

    (code, output) = await lahg(folder, ['migrate']);
    expect(code, ExitCode.failure, reason: output);
    expect(output, contains('views/index.lah:11: it names about.html'));
    expect(read('views/index.lah'), '''
import App from '../components/app.lah';

function Index() {
  return (
    <html lang="id">
      <head>
        <title>Demo</title>
      </head>
      <body className="app">
        <div id="root"><App /></div>
        <a href="/about.html">About</a>
      </body>
    </html>
  );
}

export default Index;
''');
    expect(read('views/404.lah'), contains('function Page404() {'));
    // Files that had no address have none.
    expect(output, contains('views/shop.jsx -> views/_shop.lah'));
    expect(read('views/shop.lah'), contains("import Shop from './_shop.lah'"));
    expect(read('views/card.lah'), contains("'../components/card.lah'"));
    expect(read('components/app.lah'), contains('"./card.lah"'));
    expect(
      read('lib/app.dart'),
      "final a = Route('/x', file: 'views/about.lah');\n"
      "final b = render('components/app.lah');\n"
      "final d = render('views/_shop.lah');\n"
      "final c = 'https://example.com/other.html';\n",
    );
    for (final gone in [
      'views/index.html',
      'views/about.html',
      'components/app.jsx',
      'components/card.jsx',
    ]) {
      expect(exists(gone), isFalse, reason: gone);
    }
    expect(exists('tool/report.html'), isTrue);

    writeFiles(folder, {
      'views/index.lah': read('views/index.lah')
          .replaceFirst('/about.html', '/about'),
    });
    (code, output) = await lahg(folder, ['migrate', '--check']);
    expect(code, ExitCode.success, reason: output);
    expect(output, contains('nothing to do'));
    (code, output) = await lahg(folder, ['analyze', '--strict']);
    expect(code, ExitCode.success, reason: output);
    expect((await lahg(folder, ['format', '--check'])).$1, ExitCode.success);
  });

  test('says what a script does, and what does the same in LAH', () async {
    const script = '''
/* setInterval(a, 1);
   fetch('/b') */
window.addEventListener('scroll', move); // localStorage
const url = 'https://x.example/'; setTimeout(go, 10);
document.addEventListener("click", pick);
button.addEventListener('mouseenter', show);
setTimeout(go, 20);
if (matchMedia('(prefers-reduced-motion: reduce)').matches) stop();
new IntersectionObserver(seen).observe(box);
fetch('/api');
const fetched = prefetch(1);
''';
    writeFiles(folder, {
      'pubspec.yaml': _pubspec,
      'views/home.lah': 'export default () => <p>a</p>;\n',
      'public/a.js': script,
      'public/empty.js': '',
    });
    final (code, output) = await lahg(folder, ['migrate', '--check']);
    expect(code, ExitCode.failure);
    final hints = [
      for (final line in output.split('\n'))
        if (RegExp(r'public/a\.js:\d').hasMatch(line))
          line.substring(line.indexOf('a.js:') + 5).trim(),
    ];
    expect(hints, [
      "3: the event scroll of the page -> cycle.on('scroll', …)",
      '4: setTimeout -> cycle.after(1000, …) (also in line 7)',
      '5: the event click of the page -> onClick={…} on the element, or '
          "cycle.on('click', …)",
      '6: the event mouseenter of an element -> onMouseEnter={…}',
      '8: matchMedia -> cycle.window.prefersReducedMotion',
      startsWith('9: IntersectionObserver -> onEnterView and onLeaveView'),
      '10: fetch -> cycle.query to show something, cycle.action to change '
          'something',
    ]);
    expect(output, isNot(matches(r'empty\.js:\d')));
    expect(read('public/a.js'), script);
  });

  test('what it cannot change stays as it is, and is listed', () async {
    final files = {
      'pubspec.yaml': _pubspec,
      'views/index.html': '<button onclick="go()">go</button>',
      'views/script.html': '<p>a</p><script>go()</script>',
      'views/missing.html': '<div module="nowhere.jsx"></div>',
      'views/both.html': '<p>old</p>',
      'views/both.lah': 'export default () => <p>new</p>;\n',
      'components/old.jsx': 'export default () => <p>old</p>;\n',
      'components/old.lah':
          'export default () => <main><script>go()</script>'
          '<script src="https://maps.example/a.js"></script></main>;\n',
      'public/app.js': 'go();',
      'public/a.html': '<p>a</p>',
    };
    writeFiles(folder, files);
    final (code, output) = await lahg(folder, ['migrate']);
    expect(code, ExitCode.failure);
    for (final line in [
      'views/index.html: write it as a .lah page; it has a script of its own',
      'views/script.html: write it as a .lah page; it has a script of its own',
      'views/missing.html: write it as a .lah page; module not found',
      'views/both.html: both.lah exists as well and is the one that is shown',
      'components/old.jsx: old.lah exists as well',
      'components/old.lah:1: an application has no JavaScript of its own',
      'public/app.js: an application has no JavaScript of its own',
      'public/a.html: it is never sent',
      '0 files changed, 8 places to look at',
    ]) {
      expect(output, contains(line));
    }
    for (final MapEntry(key: path, value: text) in files.entries) {
      expect(read(path), text, reason: path);
    }
    expect(exists('views/index.lah'), isFalse);
  });

  test('a page that stays has its components', () async {
    writeFiles(folder, {
      'pubspec.yaml': _pubspec,
      'views/index.html': '<div module="index.jsx"></div><script>go()</script>',
      'views/index.jsx': 'export default () => <p>a</p>;\n',
    });
    expect((await lahg(folder, ['migrate'])).$1, ExitCode.failure);
    expect(
      read('views/index.html'),
      '<div module="_index.lah"></div><script>go()</script>',
    );
    expect(exists('views/_index.lah'), isTrue);
    // The page is still to be written.
    final (code, output) = await lahg(folder, ['analyze']);
    expect(code, ExitCode.compilation);
    expect(output, contains('pages are .lah files, not .html'));
  });

  group('an .html page', () {
    /// What is in the body of the page made of [html].
    String shown(String html) {
      final page = pageOfHtml(html, path: 'views/a.html');
      final result = LahgRuntime(root: folder)
          .renderModuleSourceResult('${folder.path}/a.lah', page);
      expect(result.warnings, isEmpty);
      return RegExp(
        r'<body>(.*)</body>',
        dotAll: true,
      ).firstMatch(result.html)![1]!;
    }

    for (final (what, html, expected) in [
      (
        'space that shows',
        '<p>\n  one <b>two</b>\n  <i>three</i>,\n  four\n</p>',
        '<p>one <b>two</b> <i>three</i>, four</p>',
      ),
      (
        'signs of the language',
        '<p title="a &quot;b&quot; {c}">{a} &lt;b&gt; &amp; "c" &copy;</p>',
        '<p title="a &quot;b&quot; {c}">{a} &lt;b&gt; &amp; &quot;c&quot; ©</p>',
      ),
      ('preformatted text', '<pre>a\n  \\b\n</pre>', '<pre>a\n  \\b\n</pre>'),
      (
        'what may be left out',
        '<ul><li>a<li>b</ul><br><input disabled>',
        '<ul><li>a</li><li>b</li></ul><br><input disabled="">',
      ),
      (
        'styles and data',
        '<p>a</p><style>\na > b { color: red }\n</style>'
            '<script type="application/ld+json">{"a": "`\${b}"}</script>',
        '<p>a</p><style>\na > b { color: red }\n</style>'
            '<script type="application/ld+json">{"a": "`\${b}"}</script>',
      ),
      (
        'drawings and comments',
        '<!-- a */ b --><svg viewBox="0 0 1 1"><path d="M0"/></svg>',
        '<svg viewBox="0 0 1 1"><path d="M0"></path></svg>',
      ),
      (
        'the script of LAHG is left out',
        '<p>a</p><script defer src="/_lahg/runtime.js"></script>',
        '<p>a</p>',
      ),
      (
        'a form',
        '<form method="post"><label for="n">Name</label> '
            '<input id="n" name="n"><select><option>a<option selected>b'
            '</select><textarea>x\n y</textarea></form>',
        '<form method="post"><label for="n">Name</label> '
            '<input id="n" name="n"><select><option>a</option>'
            '<option selected="">b</option></select>'
            '<textarea>x\n y</textarea></form>',
      ),
    ]) {
      test(what, () => expect(shown(html), expected));
    }
  });
}
