// Tests for compiler plugins: what each hook can change, where errors are
// reported, and what is refused.
// Run with: dart run test/plugins_test.dart

import 'dart:io';

import 'package:lahg_compiler/lahg_compiler.dart';
import 'package:lahg_core/lahg_core.dart';

int _failures = 0;
int _checks = 0;

Future<void> main() async {
  stdout.writeln('== compiler plugins');
  _editing();
  await _source();
  await _positions();
  await _tree();
  await _diagnostics();
  await _stylesheets();
  await _documents();
  await _order();
  await _failuresOfPlugins();
  await _facade();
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

Object? _errorOf(Object? Function() run) {
  try {
    run();
    return 'no error';
  } on Object catch (error) {
    return error;
  }
}

class _Plugin extends LahgPlugin with CompilerPlugin {
  _Plugin({
    this.id = 'test',
    this.source,
    this.module,
    this.problems,
    this.css,
    this.document,
  });

  final String id;
  final void Function(SourceEditor source)? source;
  final List<Statement> Function(ParsedModule module)? module;
  final Iterable<Diagnostic> Function(ParsedModule module)? problems;
  final String Function(String css, String path)? css;
  final String Function(String html, String path)? document;

  @override
  PluginInfo get info =>
      PluginInfo(id: id, version: '1.0.0', description: 'A test.');

  @override
  void transformSource(SourceEditor source) => this.source?.call(source);

  @override
  List<Statement> transformModule(ParsedModule module) =>
      this.module?.call(module) ?? module.statements;

  @override
  Iterable<Diagnostic> check(ParsedModule module) =>
      problems?.call(module) ?? const [];

  @override
  String transformStylesheet(String css, String path) =>
      this.css?.call(css, path) ?? css;

  @override
  bool get transformsDocuments => document != null;

  @override
  String transformDocument(String html, String path) => document!(html, path);
}

/// Runs [body] with a runtime over [files] that has [plugins].
Future<void> _with(
  List<LahgPlugin> plugins,
  Map<String, String> files,
  void Function(LahgRuntime runtime) body, {
  bool isProduction = false,
}) async {
  final root = Directory.systemTemp.createTempSync('lahg_plugins_');
  final registry = PluginRegistry(isProduction: isProduction);
  plugins.forEach(registry.register);
  try {
    files.forEach(
      (name, text) => File('${root.path}/$name')
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(text),
    );
    await registry.initialize();
    body(LahgRuntime(root: root, plugins: PluginPipeline(registry)));
  } finally {
    await registry.dispose();
    root.deleteSync(recursive: true);
  }
}

String _page(String body, [String before = '']) =>
    '${before}function Page() {\n  return $body;\n}\nexport default Page;\n';

void _editing() {
  final editor = SourceEditor('one\ntwo three\nfour', path: 'x');
  editor
    ..replace(8, 13, '3')
    ..insert(4, 'A\nB\n')
    ..insert(4, 'C')
    ..replaceAll('four', (m) => 'FOUR!');
  final (text, mapping) = editor.apply();
  _equal('all changes at once', text, 'one\nA\nB\nCtwo 3\nFOUR!');
  _equal('text before', '${mapping.locate(1)}', '1:2');
  _equal('inserted text', '${mapping.locate(text.indexOf('B'))}', '2:1');
  _equal('copied text', '${mapping.locate(text.indexOf('wo'))}', '2:2');
  _equal('replaced text', '${mapping.locate(text.indexOf('3'))}', '2:5');
  _equal('text after', '${mapping.locate(text.indexOf('OUR'))}', '3:1');

  final second = SourceEditor(text, path: 'x')..insert(0, '\n\n');
  final (again, own) = second.apply();
  _equal(
    'through two rounds',
    '${own.after(mapping).locate(again.indexOf('wo 3'))}',
    '2:2',
  );
  _equal(
    'changes that overlap',
    _errorOf(
      (SourceEditor('abcd', path: 'x')
            ..replace(0, 3, '')
            ..replace(2, 4, ''))
          .apply,
    ),
    'Bad state: two changes concern the same text at offset 2',
  );
  _equal(
    'changes outside of the text',
    _errorOf(() => editor.replace(0, 99, '')) is RangeError,
    true,
  );
}

final _icons = _Plugin(
  source: (source) => source.replaceAll(
    RegExp(r'@icon\((\w+)\)'),
    (match) => '<i className="icon-${match[1]}"></i>',
  ),
);

Future<void> _source() async {
  final paths = <String>[];
  await _with(
    [_icons, _Plugin(id: 'paths', source: (source) => paths.add(source.path))],
    {
      'views/a.lah': _page(
        '<p>@icon(home)<Part/></p>',
        "import Part from './part.lah';\n",
      ),
      'views/part.lah':
          'function Part() { return <b>@icon(x)</b>; }\nexport default Part;',
    },
    (runtime) => _equal(
      'new syntax, also in imports',
      runtime.renderModule('views/a.lah'),
      '<p><i class="icon-home"></i><b><i class="icon-x"></i></b></p>',
    ),
  );
  _equal('paths are relative', paths.toSet(), {
    'views/a.lah',
    'views/part.lah',
  });
}

Future<void> _positions() async {
  // Everything after the replacement moves; reports must not.
  await _with(
    [_icons],
    {
      'undefined.lah': _page('<p>@icon(home) {missing}</p>'),
      'syntax.lah': _page('<p>@icon(home) {1 +}</p>'),
      'template.lah': _page(r'<p>@icon(home) {`a ${1 +} b`}</p>'),
    },
    (runtime) {
      String at(String file) {
        final error = _errorOf(() => runtime.renderModule(file));
        final diagnostic = diagnosticOf(error!);
        return '${diagnostic?.line}:${diagnostic?.column}';
      }

      _equal('position of a failing expression', at('undefined.lah'), '2:26');
      _equal('position of a syntax error', at('syntax.lah'), '2:29');
      _equal('position inside a template', at('template.lah'), '2:34');
    },
  );
}

/// Adds `loading="lazy"` to images without it.
class _LazyImages extends AstRewriter {
  @override
  JsxNode jsx(JsxNode node) {
    final result = super.jsx(node);
    if (result is! JsxElementNode || result.name != 'img') return result;
    return JsxElementNode(
      name: result.name,
      attributes: [
        ...result.attributes,
        const JsxNameAttribute('loading', LiteralExpression('lazy')),
      ],
      children: result.children,
      selfClosing: result.selfClosing,
      nameSpan: result.nameSpan,
      span: result.span,
    );
  }
}

Future<void> _tree() async {
  await _with(
    [_Plugin(module: (m) => _LazyImages().statements(m.statements))],
    {
      'a.lah': _page('<p><img src="/a.png"/>{[1].map(() => <img/>)}</p>'),
      'b.lah': _page('<p>{missing}</p>'),
    },
    (runtime) {
      _equal(
        'elements everywhere',
        runtime.renderModule('a.lah'),
        '<p><img src="/a.png" loading="lazy"><img loading="lazy"></p>',
      );
      final error = _errorOf(() => runtime.renderModule('b.lah'));
      _equal('positions stay', diagnosticOf(error!)?.line, 2);
    },
  );

  await _with(
    [
      _Plugin(
        module: (m) => m.statements.whereType<FunctionDeclaration>().toList(),
      ),
    ],
    {'a.lah': _page('<p/>')},
    (runtime) {
      final error = _errorOf(() => runtime.renderModule('a.lah'));
      _equal(
        'exports must stay',
        (error as PluginException).message,
        'plugin "test": transformModule(a.lah) removed the default export, '
            'which other modules may import',
      );
    },
  );
}

/// Reports `<img>` without `alt`.
Iterable<Diagnostic> _altText(
  ParsedModule module, [
  DiagnosticSeverity severity = DiagnosticSeverity.warning,
]) sync* {
  final open = <Object>[...module.statements];
  while (open.isNotEmpty) {
    final node = open.removeLast();
    open.addAll(childrenOf(node));
    if (node is! JsxElementNode || node.name != 'img') continue;
    if (node.attributes.whereType<JsxNameAttribute>().any(
      (a) => a.name == 'alt',
    )) {
      continue;
    }
    yield Diagnostic(
      code: 'ALT1',
      message: 'an image needs a text',
      severity: severity,
      span: node.span,
    );
  }
}

Future<void> _diagnostics() async {
  final page = {'a.lah': _page('<p><img src="/a.png"/></p>')};
  final warnings = <Diagnostic>[];
  await _with([_Plugin(problems: _altText)], page, (runtime) {
    runtime.plugins!.onWarning = warnings.add;
    runtime
      ..renderModule('a.lah')
      ..renderModule('a.lah');
  });
  _equal('a warning, once per version', warnings.length, 1);
  final Diagnostic(:code, :line, :column, :file) = warnings.single;
  _equal('with its place', '$code $line:$column', 'ALT1 2:13');
  _equal('and file', file!.endsWith('/a.lah'), true);

  await _with(
    [_Plugin(problems: (m) => _altText(m, DiagnosticSeverity.error))],
    page,
    (runtime) {
      for (var i = 0; i < 2; i++) {
        final error = _errorOf(() => runtime.renderModule('a.lah'));
        final diagnostic = diagnosticOf(error!);
        _equal('an error keeps its code', diagnostic?.code, 'ALT1');
        _equal('and its place', diagnostic?.line, 2);
      }
    },
  );
}

Future<void> _stylesheets() async {
  final files = {
    'a.lah': _page('<p/>', "import './a.css';\n"),
    'a.css': r'a { color: $brand; content: "}" }',
  };
  await _with(
    [
      _Plugin(
        css: (css, path) =>
            '/* $path */ ${css.replaceAll(r'$brand', '#123456')}',
      ),
    ],
    files,
    (runtime) => _equal(
      'a stylesheet',
      runtime.renderModuleResult('a.lah').css.contains('color: #123456'),
      true,
    ),
  );
  await _with([_Plugin(css: (css, path) => '$css }')], files, (runtime) {
    final error = _errorOf(() => runtime.renderModuleResult('a.lah'));
    _equal(
      'broken CSS is refused',
      (error as PluginException).message,
      'plugin "test": transformStylesheet(a.css) returned CSS whose braces do '
          'not match',
    );
  });
}

Future<void> _documents() async {
  final island = {
    'a.lah':
        'function Page() { const [n, setN] = useState(0);\n'
        'return <button onClick={() => setN(n + 1)}>{n}</button>; }\n'
        'export default Page;',
  };
  String render(LahgRuntime runtime) =>
      PageCompiler(runtime: runtime)
          .renderResult(File('${runtime.root.path}/a.lah'))
          .html;

  await _with(
    [
      _Plugin(
        document: (html, path) =>
            html.replaceFirst('</body>', '<!-- $path --></body>'),
      ),
    ],
    island,
    (runtime) {
      final html = render(runtime);
      _equal('a finished page', html.contains('<!-- a.lah --></body>'), true);
      _equal(
        'the same way each time',
        render(runtime) == html && html.contains('__lahg_hydration__'),
        true,
      );
    },
  );
  await _with(
    [
      _Plugin(
        document: (html, path) =>
            html.replaceAll(RegExp('data-lahg-on="'), 'x="'),
      ),
    ],
    island,
    (runtime) => _equal(
      'what hydration needs must stay',
      _errorOf(() => render(runtime))
          .toString()
          .contains('transformDocument(a.lah) removed "data-lahg-"'),
      true,
    ),
  );
}

Future<void> _order() async {
  _Plugin adding(String id) => _Plugin(
    id: id,
    source: (source) => source.replaceAll('[]', (_) => '[]$id'),
  );
  await _with([adding('a'), adding('b')], {'p.lah': _page('<p>[]</p>')}, (
    runtime,
  ) {
    _equal(
      'one after the other, as registered',
      runtime.renderModule('p.lah'),
      '<p>[]ba</p>',
    );
  });
}

Future<void> _failuresOfPlugins() async {
  final page = {'a.lah': _page('<p>x</p>')};
  await _with([_Plugin(source: (_) => throw StateError('oops'))], page, (
    runtime,
  ) {
    final error = _errorOf(() => runtime.renderModule('a.lah'));
    _equal(
      'a failing hook names its plugin',
      (error as PluginException).message,
      'plugin "test" failed in transformSource(a.lah): Bad state: oops',
    );
  });
  await _with(
    [_Plugin(source: (s) => s.replaceAll('<p>', (_) => '<p'))],
    page,
    (runtime) {
      final error = _errorOf(() => runtime.renderModule('a.lah'));
      _equal(
        'text that no longer parses',
        (error as PluginException).message.startsWith(
          'the text of a.lah is no longer valid after transformSource',
        ),
        true,
      );
    },
  );
  var count = 0;
  final random = _Plugin(
    source: (s) => s.replaceAll('x', (_) => 'x${count++}'),
  );
  await _with([random], page, (runtime) {
    _equal(
      'a result that changes is found out',
      '${_errorOf(() => runtime.renderModule('a.lah'))}'.contains(
        'two different results for the same text',
      ),
      true,
    );
  });
  _equal(
    'plugins that were not started',
    '${_errorOf(() => LahgRuntime(root: '.', plugins: PluginPipeline(PluginRegistry()..register(_icons))).renderModuleSourceResult('${Directory.current.path}/a.lah', _page('<p/>')))}'
        .contains('is registered, not active'),
    true,
  );
}

Future<void> _facade() async {
  final compiler = LahgCompiler(
    plugins: PluginRegistry()
      ..register(_icons)
      ..register(_Plugin(id: 'alt', problems: _altText)),
  );
  await compiler.initialize();
  final result = compiler.compileDocument(
    _page('<p>@icon(a)<img/></p>'),
    filename: 'page.lah',
  );
  _equal('compiles', result.html.contains('<i class="icon-a"></i>'), true);
  _equal(
    'and reports',
    [for (final d in result.warnings) '${d.code} ${d.file}'],
    ['ALT1 page.lah'],
  );
  _equal(
    'once',
    compiler.compileDocument(_page('<p/>'), filename: 'b.lah').warnings,
    [],
  );
  await compiler.dispose();
}
