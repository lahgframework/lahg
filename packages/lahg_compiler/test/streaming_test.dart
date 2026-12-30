// Tests for rendering a document in pieces.
// Run with: dart run test/streaming_test.dart

import 'dart:async';
import 'dart:io';

import 'package:lahg_compiler/lahg_compiler.dart';

int _failures = 0;
int _checks = 0;

Future<void> main() async {
  stdout.writeln('== streaming');
  final folder = Directory.systemTemp.createTempSync('lahg_stream_');
  try {
    await _pieces(folder);
    await _failure(folder);
    await _islands(folder);
    await _inner(folder);
    await _values(folder);
    await _document(folder);
  } finally {
    folder.deleteSync(recursive: true);
  }
  stdout.writeln('');
  stdout.writeln('$_checks checks, $_failures failed');
  if (_failures > 0) exitCode = 1;
}

void _equal(String what, Object? actual, Object? expected) {
  _checks++;
  if ('$actual' == '$expected') return;
  _failures++;
  stdout.writeln('FAIL $what\n  expected: $expected\n  actual:   $actual');
}

Future<String> _error(Future<Object?> Function() run) async {
  try {
    await run();
  } catch (error) {
    return error is LahgException ? error.message : '$error';
  }
  return 'nothing';
}

typedef _Streamed = ({
  List<String> pieces,
  List<bool> last,
  RenderResult? whole,
  List<String> warnings,
});

/// Renders [source] as a page. [before] is called ahead of each piece's
/// arrival with its number, to complete what the render waits for next.
Future<_Streamed> _stream(
  Directory folder,
  String source,
  Map<Object?, Object?> props, {
  void Function(int piece)? before,
}) async {
  final file = File('${folder.path}/page.lah')..writeAsStringSync(source);
  final pieces = <String>[];
  final ends = <bool>[];
  final warnings = <String>[];
  final compiler = PageCompiler(
    runtime: LahgRuntime(root: folder),
    onWarning: warnings.add,
  );
  final whole = await compiler.renderStreamed(
    file,
    props: props,
    write: (html, {required last}) async {
      pieces.add(html);
      ends.add(last);
      before?.call(pieces.length);
    },
  );
  return (pieces: pieces, last: ends, whole: whole, warnings: warnings);
}

Future<String> _whole(Directory folder, Map<Object?, Object?> props) async =>
    (await PageCompiler(
      runtime: LahgRuntime(root: folder),
    ).renderResultAsync(File('${folder.path}/page.lah'), props: props)).html;

/// A page that returns `<html>` is the document, in one piece and in several.
Future<void> _document(Directory folder) async {
  const page = r"""
    import { Layout } from './layout.lah';
    function Page({ later }) {
      return (
        <Layout theme="a > b">
          <meta name="author" content="me" />
          <h1>Hi</h1>
          <Await value={later}>{(text) => <p>{text}</p>}</Await>
        </Layout>
      );
    }
    export default Page;
  """;
  File('${folder.path}/layout.lah').writeAsStringSync(r"""
    export function Layout({ theme, children }) {
      return (
        <html lang="id" data-theme={theme}>
          <head>
            <title>Halo</title>
            <base href="/x/" />
            <script type="application/ld+json" dangerouslySetInnerHTML={{ __html: '{"a":1}' }} />
          </head>
          <body className="app">
            <main>{children}</main>
          </body>
        </html>
      );
    }
  """);
  const head =
      '<!DOCTYPE html>\n<html lang="id" data-theme="a &gt; b">\n<head>\n'
      '<meta charset="UTF-8">\n'
      '<meta name="viewport" content="width=device-width, initial-scale=1.0">\n'
      '<title>Halo</title>\n'
      '<base href="/x/"><script type="application/ld+json">{"a":1}</script>\n'
      '<meta name="author" content="me">\n</head>\n<body class="app">\n'
      '<main><h1>Hi</h1>';
  final later = Completer<String>();
  final streamed = await _stream(
    folder,
    page,
    {'later': Deferred(later.future)},
    before: (piece) {
      if (!later.isCompleted) later.complete('now');
    },
  );
  _equal('its first piece', streamed.pieces.first, head);
  _equal(
    'its last piece',
    streamed.pieces.last,
    '<p>now</p></main>\n</body>\n</html>\n',
  );
  _equal(
    'in one piece',
    await _whole(folder, {'later': 'now'}),
    '$head<p>now</p></main>\n</body>\n</html>\n',
  );

  Future<String> whole(String source) async {
    File('${folder.path}/page.lah')
        .writeAsStringSync('export default () => $source;');
    return _whole(folder, const {});
  }

  _equal(
    'a language of its own or the usual one',
    (await whole('<html className="x"><p>a</p></html>')).contains(
      '<html lang="en" class="x">',
    ),
    true,
  );
  _equal(
    'without a head and a body',
    (await whole('<html lang="de"><title>T</title><p>a</p></html>')).endsWith(
      '<title>T</title>\n</head>\n<body>\n<p>a</p>\n</body>\n</html>\n',
    ),
    true,
  );
  _equal(
    'an element that only starts like it',
    (await whole('<html-view>a</html-view>')).contains(
      '<body>\n<html-view>a</html-view>\n</body>',
    ),
    true,
  );
}

Future<void> _pieces(Directory folder) async {
  const page = r"""
    function Post({ title, comments, related }) {
      return <main>
        <title>{title}</title>
        <link rel="canonical" href="/post" />
        <h1>{title}</h1>
        <Await value={comments}>
          {(list) => <ul>{list.map((c) => <li>{c}</li>)}</ul>}
        </Await>
        <aside>{related}</aside>
        <footer>end</footer>
      </main>;
    }
    export default Post;
  """;
  final comments = Completer<List<String>>();
  final related = Completer<String>();
  final streamed = await _stream(
    folder,
    page,
    {
      'title': 'A & B',
      'comments': Deferred(comments.future),
      'related': Deferred(related.future),
    },
    // The next value only exists once the piece before it was handed over.
    before: (piece) => switch (piece) {
      1 => comments.complete(['one', '<two>']),
      2 => related.complete('more'),
      _ => null,
    },
  );
  _equal('three pieces', streamed.pieces.length, 3);
  _equal('the last is marked', streamed.last, [false, false, true]);
  _equal('nothing is returned as well', streamed.whole, null);
  _equal(
    'the first holds the head and what needs no waiting',
    [
      '<title>A &amp; B</title>',
      'rel="canonical"',
      '</head>',
      '<h1>A &amp; B</h1>',
    ].every(streamed.pieces.first.contains),
    true,
  );
  _equal(
    'the second holds the first value',
    streamed.pieces[1],
    '<ul><li>one</li><li>&lt;two&gt;</li></ul><aside>',
  );
  _equal('no warnings', streamed.warnings, <String>[]);
  final plain = {
    'title': 'A & B',
    'comments': Future.value(['one', '<two>']),
    'related': 'more',
  };
  _equal(
    'the pieces are the document',
    streamed.pieces.join(),
    await _whole(folder, plain),
  );
  _equal(
    'a deferred value is awaited by the other renders',
    await _whole(folder, {
      ...plain,
      'comments': Deferred(Future.value(['one', '<two>'])),
    }),
    await _whole(folder, plain),
  );

  final ready = await _stream(folder, page, {
    'title': 'x',
    'comments': const ['a'],
    'related': 'y',
  });
  _equal('nothing to wait for, no pieces', ready.pieces, <String>[]);
  _equal(
    'but the whole document',
    ready.whole?.html,
    await _whole(folder, {
      'title': 'x',
      'comments': const ['a'],
      'related': 'y',
    }),
  );

  // What a component adds to the head or the styles after the first piece.
  final late = await _stream(
    folder,
    r"""
    function Late() { return <b className={css`color: red;`}><title>late</title>x</b>; }
    function P({ v }) { return <div><Await value={v}>{() => <Late />}</Await></div>; }
    export default P;
  """,
    {'v': Deferred(Future.value(1))},
  );
  _equal('a late title is reported', late.warnings.length, 1);
  _equal(
    'late styles follow at the end',
    RegExp(r'<style>\s*\.lahg\w+ \{color: red;\}').hasMatch(late.pieces.last),
    true,
  );
  // A title that is itself waited for is completed before it is sent.
  final title = await _stream(
    folder,
    r"""
    function P({ v }) { return <div><title>{v}</title><p>{v}</p></div>; }
    export default P;
  """,
    {'v': Deferred(Future.value('T'))},
  );
  _equal(
    'a title is never cut',
    title.pieces.join().contains('<title>T</title>'),
    true,
  );
}

Future<void> _failure(Directory folder) async {
  const page = r"""
    function P({ v }) { return <div>a<Await value={v} error={<i>none</i>}>{(x) => x}</Await>b</div>; }
    export default P;
  """;
  final caught = await _stream(folder, page, {
    'v': Deferred(Future<Object?>.error(StateError('secret'))),
  });
  _equal(
    'a failure shows the error content',
    caught.pieces.join().contains('<div>a<i>none</i>b</div>'),
    true,
  );
  _equal(
    'and never its message',
    caught.pieces.join().contains('secret'),
    false,
  );
  _equal('which is reported', caught.warnings.single.contains('secret'), true);

  final pieces = <String>[];
  File('${folder.path}/page.lah')
      .writeAsStringSync(page.replaceFirst(' error={<i>none</i>}', ''));
  _equal(
    'without error content the render fails',
    await _error(
      () => PageCompiler(runtime: LahgRuntime(root: folder)).renderStreamed(
        File('${folder.path}/page.lah'),
        props: {'v': Deferred(Future<Object?>.error(StateError('secret')))},
        write: (html, {required last}) async => pieces.add(html),
      ),
    ),
    'Bad state: secret',
  );
  _equal(
    'and the document has no end',
    pieces.join().contains('</html>'),
    false,
  );
}

/// A component with state inside of another one leaves in pieces as well, before
/// it is known what it uses of that one.
Future<void> _inner(Directory folder) async {
  final gate = Completer<Object?>();
  final streamed = await _stream(
    folder,
    r"""
    function Page({ v, n }) {
      const [own, setOwn] = useState(1);
      return <main onClick={() => setOwn(2)}><h1>{own}</h1><Await value={v}>{(x) => <p>{x} {n}</p>}</Await></main>;
    }
    function P({ v }) {
      const [n, setN] = useState(7);
      return <div><button onClick={() => setN(8)}>{n}</button><Page v={v} n={n} /></div>;
    }
    export default P;
  """,
    {'v': Deferred(gate.future)},
    before: (piece) {
      if (piece == 1) gate.complete('late');
    },
  );
  _equal(
    'the first piece has what is there',
    [
      streamed.pieces.first.contains('<h1 data-lahg-bind="own">1</h1>'),
      streamed.pieces.first.contains('late'),
    ],
    [true, false],
  );
  _equal(
    'the last one says what the inner component uses',
    streamed.pieces.last.contains(
      r'data-lahg-late="{&quot;island-2&quot;:{&quot;n$&quot;:&quot;n&quot;}}"',
    ),
    true,
  );
  _equal(
    'and nothing is left over',
    streamed.pieces.join().contains('\u0000'),
    false,
  );
  _equal('no warnings', streamed.warnings, const <String>[]);
}

Future<void> _islands(Directory folder) async {
  final streamed = await _stream(
    folder,
    r"""
    function Counter({ start }) {
      const [n, setN] = useState(start);
      return <button onClick={() => setN(n + 1)}>{n}</button>;
    }
    function P({ v }) {
      return <div><Counter start={1} /><Await value={v}>{(x) => <Counter start={x} />}</Await></div>;
    }
    export default P;
  """,
    {'v': Deferred(Future.value(5))},
  );
  final whole = await _whole(folder, {'v': 5});
  _equal('islands are the same as unstreamed', streamed.pieces.join(), whole);
  _equal(
    'the payload has both and comes last',
    streamed.pieces.last.contains('__lahg_hydration__') &&
        streamed.pieces.last.contains('island-2') &&
        !streamed.pieces.first.contains('__lahg_hydration__'),
    true,
  );
  // An island that wraps its content is only complete at its end.
  final wrapped = await _stream(
    folder,
    r"""
    function Box({ v }) {
      const [n] = useState(1);
      return <><b>{n}</b><Await value={v}>{(x) => <i>{x}</i>}</Await></>;
    }
    function P({ v }) { return <div><p>top</p><Box v={v} /></div>; }
    export default P;
  """,
    {'v': Deferred(Future.value(5))},
  );
  _equal(
    'a wrapped island is not cut',
    wrapped.whole?.html ?? wrapped.pieces.join(),
    await _whole(folder, {'v': 5}),
  );
}

Future<void> _values(Directory folder) async {
  _equal(
    'using a deferred value directly says what to do',
    (await _error(
      () => _stream(
        folder,
        r"""
        function P({ v }) { return <div>{v.map((x) => x)}</div>; }
        export default P;
      """,
        {
          'v': Deferred(Future.value([1])),
        },
      ),
    )).contains('<Await value='),
    true,
  );
  _equal(
    'Await needs a function',
    (await _error(
      () => _stream(
        folder,
        r"""
        function P({ v }) { return <Await value={v}><p>x</p></Await>; }
        export default P;
      """,
        {'v': 1},
      ),
    )).contains('one function'),
    true,
  );
  final own = await _stream(folder, r"""
    function Await({ children }) { return <u>{children}</u>; }
    function P() { return <Await>x</Await>; }
    export default P;
  """, {});
  _equal(
    'a component of that name wins',
    own.whole?.html.contains('<u>x</u>'),
    true,
  );
}
