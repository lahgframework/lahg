import 'package:lahg_compiler/lahg_compiler.dart';
import 'package:lahg_core/lahg_core.dart';

/// Adds `@icon(name)` to the language, and insists on `alt` for images.
class Icons extends LahgPlugin with CompilerPlugin {
  @override
  PluginInfo get info => const PluginInfo(
    id: 'example.icons',
    version: '1.0.0',
    description: 'Icons by name, and no image without a text.',
  );

  static const _shapes = {'star': 'M8 1l2 5h5l-4 3 2 6-5-4-5 4 2-6-4-3h5z'};

  @override
  void transformSource(SourceEditor source) => source.replaceAll(
    RegExp(r'@icon\((\w+)\)'),
    (match) {
      final shape = _shapes[match[1]];
      if (shape == null) throw ArgumentError('there is no icon "${match[1]}"');
      return '<svg viewBox="0 0 16 16" width="16" aria-hidden="true">'
          '<path d="$shape" /></svg>';
    },
  );

  @override
  Iterable<Diagnostic> check(ParsedModule module) {
    final images = _Images();
    module.statements.forEach(images.statement);
    return [
      for (final image in images.withoutText)
        Diagnostic(
          code: 'ICONS1',
          message: '<img> needs an alt text; alt="" if it is decoration',
          severity: DiagnosticSeverity.error,
          span: image.span,
        ),
    ];
  }
}

/// Visits every element. A rewriter that changes nothing is a visitor.
class _Images extends AstRewriter {
  final List<JsxElementNode> withoutText = [];

  @override
  JsxNode jsx(JsxNode node) {
    if (node is JsxElementNode &&
        node.name == 'img' &&
        !node.attributes.any(
          (attribute) => switch (attribute) {
            JsxNameAttribute(:final name) => name == 'alt',
            JsxSpreadAttributeNode() => true, // may contain one
          },
        )) {
      withoutText.add(node);
    }
    return super.jsx(node);
  }
}

Future<void> main() async {
  final compiler = LahgCompiler(plugins: PluginRegistry()..register(Icons()));
  await compiler.initialize();
  for (final markup in [
    '<p>@icon(star) Best of all</p>',
    '<img src="/cat.jpg" />',
  ]) {
    final page = compiler.compileDocument('''
function Example() {
  return $markup;
}
export default Example;
''', filename: 'example.lah');
    print(page.success ? page.html : page.errors.single);
  }
  await compiler.dispose();
}
