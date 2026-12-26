import 'package:lahg_server/lahg_server.dart';

/// What this application asks of its own code, and a file for robots.
class HouseRules extends LahgPlugin with CompilerPlugin, BuildPlugin {
  @override
  PluginInfo get info => const PluginInfo(
    id: 'library.house-rules',
    version: '1.0.0',
    description: 'Buttons come from lahg_ui; robots stay out of accounts.',
  );

  @override
  Iterable<Diagnostic> check(ParsedModule module) {
    if (module.path.startsWith('package:')) return const [];
    final buttons = _Buttons();
    module.statements.forEach(buttons.statement);
    return [
      for (final button in buttons.found)
        Diagnostic(
          code: 'LIBRARY1',
          message: 'use Button of lahg_ui instead of <button>',
          severity: DiagnosticSeverity.error,
          span: button.span,
        ),
    ];
  }

  @override
  void finishFiles(StaticFiles files, BuildContext build) =>
      files.writeText('/robots.txt', 'User-agent: *\nDisallow: /books\n');
}

class _Buttons extends AstRewriter {
  final List<JsxElementNode> found = [];

  @override
  JsxNode jsx(JsxNode node) {
    if (node is JsxElementNode && node.name == 'button') found.add(node);
    return super.jsx(node);
  }
}
