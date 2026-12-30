// What a page does with values it did not expect: markup in data, hostile
// attribute names, endless recursion, broken source.
// Run with: dart run test/security_test.dart

import 'dart:io';
import 'dart:math';

import 'package:lahg_compiler/lahg_compiler.dart';

int _failures = 0;
int _checks = 0;

const _markup = '"><script>alert(1)</script>\'&';

void main() {
  _section('Data in markup');
  _escaping();
  _document();
  _rowKeys();
  _section('Attributes from data');
  _attributes();
  _section('Embedded state');
  _state();
  _section('Recursion and size');
  _limits();
  _section('Source text');
  _source();
  _section('Broken source');
  _fuzz();

  stdout.writeln('\n$_checks checks, $_failures failed');
  if (_failures > 0) exitCode = 1;
}

void _escaping() {
  const places = {
    'a text': '<p>{x}</p>',
    'an attribute': '<p title={x}>a</p>',
    'a class': '<p class={[x]}>a</p>',
    'a style': '<p style={{color: x}}>a</p>',
    'a title': '<title>{x}</title>',
    'a textarea': '<textarea value={x}/>',
    'a script': '<script>{x}</script>',
    'a stylesheet': '<style>{x}</style>',
    'srcdoc': '<iframe srcDoc={x}/>',
    'a component':
        '(() => { const C = (p) => <b>{p.v}</b>; '
        'return <C v={x}/>; })()',
  };
  places.forEach((name, source) {
    final result = _compile(source, {'x': _markup});
    _expect('$name is rendered', result.success, true);
    _expect(
      '$name cannot start a script',
      RegExp('<script>alert|onerror').hasMatch(result.html),
      false,
    );
  });
}

/// The key of a row that is no single element stands in a comment.
void _rowKeys() {
  for (final key in [
    '--><script>alert(1)</script>',
    '--!><script>',
    '>',
    '-',
  ]) {
    final result = LahgCompiler().compileDocument(
      '''
function P({ rows }) {
  const [items, setItems] = useState(rows);
  return <ul onClick={() => setItems([])}>
    {items.map((item) => item.on && <li key={item.id}>1</li>)}
  </ul>;
}
export default P;''',
      props: {
        'rows': [
          {'id': key, 'on': true},
        ],
      },
    );
    _expect('the key $key is rendered', result.success, true);
    _expect(
      'the key $key stays inside',
      result.html.contains('<script>'),
      false,
    );
    _expect(
      'the key $key is one comment',
      RegExp('<!--lahg:row:[^<>]*-->').allMatches(result.html).length,
      2,
    );
  }
}

/// Styles and titles leave the place where they were written for the head of
/// the document.
void _document() {
  const attacks = [
    '</style><script>alert(1)</script>',
    '</STYLE ><script>alert(1)</script>',
    '}</style><script>alert(1)</script>{',
    '</title><script>alert(1)</script>',
  ];
  const pages = {
    'a class from css``':
        r'const c = css`color: ${v};`; return <p className={c}>a</p>;',
    'a title': 'return <><title>{v}</title><p>a</p></>;',
    'a meta': 'return <><meta name="description" content={v}/><p>a</p></>;',
  };
  for (final MapEntry(key: name, value: body) in pages.entries) {
    for (final attack in attacks) {
      final result = LahgCompiler().compileDocument(
        'function P({v}) { $body } export default P;',
        props: {'v': attack},
      );
      _expect('$name with $attack is rendered', result.success, true);
      _expect(
        '$name with $attack stays inside',
        result.html
            .replaceAll(
              RegExp('<style>.*?</style', caseSensitive: false, dotAll: true),
              '',
            )
            .contains('<script>alert'),
        false,
      );
    }
  }
  for (final attack in attacks.take(3)) {
    final css = CssRegistry()..register('color: $attack');
    for (final (name, html) in [
      ('a registry', css.styleTag()),
      (
        'an HTML skeleton',
        HtmlDocument('<html><head></head><body></body></html>')
            .render(renderModule: (_) => '', css: css.render),
      ),
    ]) {
      _expect(
        '$name with $attack has one end',
        '</style'.allMatches(html.toLowerCase()).length,
        1,
      );
    }
  }
}

void _attributes() {
  final names = _compile('<p {...m}>a</p>', {
    'm': {
      'title': 'fine',
      '><script>alert(1)</script><p a': '1',
      'x onclick': 'alert(1)',
      '': '1',
      'a=b': '1',
    },
  });
  _expect('impossible names are left out', names.html, '<p title="fine">a</p>');
  _expect('... with a warning', names.warnings.isEmpty, false);

  _expect(
    'a spread text does not become a handler',
    _compile('<img {...m}/>', {
      'm': {'src': '/a.png', 'onerror': 'alert(1)', 'onLoad': 'alert(1)'},
    }).html,
    '<img src="/a.png">',
  );
  _expect(
    'a handler text written in the page stays',
    _compile('<b onclick="go()">a</b>').html,
    '<b onclick="go()">a</b>',
  );

  for (final url in ['javascript:alert(1)', ' JAVA\nscript:alert(1)']) {
    for (final source in [
      '<a href={u}>a</a>',
      '<form action={u}/>',
      '<button formAction={u}>a</button>',
      '<iframe src={u}/>',
      '<a {...{href: u}}>a</a>',
      '<a href="javascript:1" {...{href: u}}>a</a>',
    ]) {
      final result = _compile(source, {'u': url});
      _expect(
        '$source is made harmless',
        result.html.contains('"unsafe:'),
        true,
      );
      _expect('... with a warning', result.warnings.length, 1);
    }
  }
  _expect(
    'one written in the page stays',
    _compile('<a href="javascript:void(0)">a</a>').html,
    '<a href="javascript:void(0)">a</a>',
  );
  _expect(
    'words for attributes that have them',
    _compile(
      '<p aria-expanded={false} aria-busy={true} draggable={false} '
      'hidden={false} inert={true}>a</p>',
    ).html,
    '<p aria-expanded="false" aria-busy="true" draggable="false" inert="">'
        'a</p>',
  );
}

void _state() {
  const page =
      'function P(props) { const [v, set] = useState(props.v); '
      'return <p onClick={() => set("")}>{v}</p>; } export default P;';
  final result = LahgCompiler().compileDocument(
    page,
    props: {'v': '</script><script>alert(1)</script><!--\u2028'},
  );
  _expect('the page is rendered', result.success, true);
  _expect(
    'state cannot end its script',
    result.html.contains('<script>alert') || result.html.contains('<!--'),
    false,
  );

  final failed = LahgCompiler().compileDocument(
    'function P(props, cycle) { const q = cycle.query(() => load(), []); '
    'return <p>{q.status}</p>; } export default P;',
    globals: {
      'load': (List<Object?> _) => throw StateError('password=hunter2'),
    },
  );
  _expect('a failed query is rendered', failed.success, true);
  _expect(
    'without what the server says about it',
    failed.html.contains('hunter2'),
    false,
  );
  _expect(
    'which the developer gets',
    failed.warnings.any((w) => w.message.contains('hunter2')),
    true,
  );
}

void _limits() {
  _error(
    'a function without end',
    '(() => { const f = () => f(); return f(); })()',
    'too much recursion',
  );
  _error(
    'a component without end',
    '(() => { function C() { return <C/>; } return <C/>; })()',
    'too much recursion',
  );
  _error('nested tags', '<b>' * 5000 + '</b>' * 5000, 'nested too deeply');
  _error(
    'nested parentheses',
    '<p>{${'(' * 5000}1${')' * 5000}}</p>',
    'nested too deeply',
  );
  _error(
    'a module of them',
    'const a = ${'[' * 5000}${']' * 5000};\nexport default () => <p/>;',
    'nested too deeply',
    module: true,
  );
  _error('a huge text', '<p>{"x".repeat(1e10)}</p>', 'characters');
  _error('a loop', '(() => { while (true) {} })()', 'iterations');
  _error(
    'an index far away',
    '(() => { const a = []; a[300000000] = 1; return <p/>; })()',
    'far beyond the end',
  );
  for (final index in ['-1', '"-1"', '0.5', '1 / 0', '0 / 0', '"x"']) {
    _error(
      'writing to [$index]',
      '(() => { const a = [1, 2]; a[$index] = 1; return <p/>; })()',
      'invalid list index',
    );
    _error(
      'counting at [$index]',
      '(() => { const a = [1, 2]; a[$index]++; return <p/>; })()',
      'invalid list index',
    );
  }
  _expect(
    'a value of another type is an error',
    _compile('(() => { list[0] = "a"; return <p/>; })()', {
      'list': <int>[1],
    }).errors.map((error) => error.message).join().contains('another type'),
    true,
  );
  for (final change in ['list[0] = 1', 'list[0]++', 'map.a = 1', 'map.a++']) {
    final result = _compile('(() => { $change; return <p/>; })()', {
      'list': const <Object?>[1],
      'map': const <String, Object?>{'a': 1},
    });
    _expect(
      '$change of the server is an error',
      result.errors
          .map((error) => error.message)
          .join()
          .contains('cannot change this value'),
      true,
    );
  }
}

void _source() {
  _html(r"<p>{'\u0041\x42\u{1F600}\t.'}</p>", '<p>AB😀\t.</p>');
  _html(r'<p>{`a${true ? `b${1}` : ""}c`}</p>', '<p>ab1c</p>');
  _html(r'<p>{`\${x} \` ${"}"}`}</p>', r'<p>${x} ` }</p>');
  _html(
    '<p>{1e3}|{1.5e-3}|{0xff}|{0b11}|{0o17}|{1_000}|{.5}</p>',
    '<p>1000|0.0015|255|3|15|1000|0.5</p>',
  );
  _error('two points', '<p>{1.2.3}</p>', 'expected "}"');
  _error('letters in a number', '<p>{12abc}</p>', 'invalid number');
  _error('an open comment', '<p>{1 /* }</p>', 'unterminated comment');
  _error('new', '(() => { throw new Error("x"); })()', 'not supported');
  _html(
    '<p>&copy;&nbsp;&#65;&#x42; &lt;b&gt; &amp;amp; &bogus; a & b</p>',
    '<p>©\u00a0AB &lt;b&gt; &amp;amp; &amp;bogus; a &amp; b</p>',
  );
  _html(
    '<p>me@example.com #1 <img src="/a"/> @home a\\b ~ `x`</p>',
    '<p>me@example.com #1 <img src="/a"> @home a\\b ~ `x`</p>',
  );
  _error('@ in code', '<p>{@home}</p>', 'unexpected character "@"');
  _html(
    r'<input pattern="\d{3}" title="a &amp; b"/>',
    r'<input pattern="\d{3}" title="a &amp; b">',
  );
  _html('<p data-2x="1">a</p>', '<p data-2x="1">a</p>');
  _expect(
    'closing tags have their own code',
    LahgCompiler().compile('<p>a</b>').errors.single.code,
    LahgErrorCodes.unexpectedClosingTag,
  );
  _expect(
    'and so has a token too many',
    LahgCompiler().compile('<p>{)}</p>').errors.single.code,
    LahgErrorCodes.unexpectedToken,
  );
}

/// Damaged pages give an error with a place, whatever the damage.
void _fuzz() {
  final files = [
    for (final folder in ['../lahg_ui/lib', '../../examples'])
      for (final file in Directory(folder).listSync(recursive: true))
        if (file is File &&
            file.path.endsWith('.lah') &&
            !file.path.contains('.dart_tool') &&
            !file.path.contains('build'))
          file,
  ]..sort((a, b) => a.path.compareTo(b.path));
  _expect('there are pages to damage', files.length > 20, true);

  const pieces = [
    '{',
    '}',
    '<',
    '>',
    '`',
    r'${',
    '"',
    "'",
    '/*',
    '(',
    ')',
    r'\',
    '&#',
    '=>',
    '...',
    '0x',
    '1e',
    '.',
    '\u0000',
    '😀',
    '\n',
    '</',
    '?.',
  ];
  final random = Random(20250901);
  final unexpected = <String>{};
  var damaged = 0;
  for (final file in files) {
    final source = file.readAsStringSync();
    for (var i = 0; i < 40; i++) {
      final at = random.nextInt(source.length + 1);
      final to = min(source.length, at + random.nextInt(12));
      final text = switch (i % 4) {
        0 => source.substring(0, at),
        1 => source.replaceRange(at, to, ''),
        2 => source.replaceRange(at, at, pieces[random.nextInt(pieces.length)]),
        _ => source.replaceRange(at, to, pieces[random.nextInt(pieces.length)]),
      };
      damaged++;
      try {
        DeadCodeElimination.run(
          const ConstantFolding().statements(
            Parser(text, file: 'x.lah').parseProgram(),
          ),
        );
      } on ParseException catch (error) {
        if (error.line < 1 || error.column < 1) unexpected.add('$error');
      } on LexerException catch (error) {
        if (error.line < 1 || error.column < 1) unexpected.add('$error');
      } catch (error) {
        unexpected.add('${error.runtimeType} in ${file.path}: $error');
      }
    }
  }
  _expect('$damaged damaged pages', unexpected.take(5).toList(), <String>[]);
}

CompilationResult _compile(
  String source, [
  Map<String, Object?> globals = const {},
]) => LahgCompiler().compile(source, globals: globals);

void _html(String source, String expected) =>
    _expect(source, _compile(source).html, expected);

void _error(String name, String source, String message, {bool module = false}) {
  final result = module
      ? LahgCompiler().compileDocument(source)
      : LahgCompiler().compile(source);
  _expect(
    '$name is an error',
    result.errors
        .map((e) => e.message)
        .where((m) => m.contains(message))
        .length,
    1,
  );
}

void _section(String name) => stdout.writeln('\n-- $name');

void _expect(String name, Object? actual, Object? expected) {
  _checks++;
  if ('$actual' == '$expected') {
    stdout.writeln('PASS $name');
    return;
  }
  _failures++;
  stdout.writeln('FAIL $name\n  expected: $expected\n  actual:   $actual');
}
