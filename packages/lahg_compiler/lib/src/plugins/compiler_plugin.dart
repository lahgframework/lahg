/// Extending how `.lah` modules are compiled.
library;

import 'package:lahg_core/lahg_core.dart';

import '../diagnostics/diagnostic.dart';
import '../jsx/ast.dart';
import '../jsx/lexer.dart' show LexerException;
import '../jsx/parser.dart' show ParseException, Parser;
import '../optimizer/rewriter.dart' show AstRewriter;
import 'source_editor.dart';

/// A module between parsing and evaluation.
class ParsedModule {
  const ParsedModule(this.path, this.statements);

  /// The module, relative to the application (`views/index.lah`) or its
  /// package (`package:ui/button.lah`).
  final String path;

  final List<Statement> statements;
}

/// A plugin that takes part in compiling modules.
///
/// The hooks run in this order, once per module and version of its file:
///
/// 1. [transformSource] changes the text before the parser reads it;
/// 2. [transformModule] changes the syntax tree;
/// 3. [check] reports problems of the result.
///
/// [transformStylesheet] runs for each stylesheet a module imports,
/// [transformDocument] for each finished page.
///
/// Every hook must return the same result for the same input, whatever ran
/// before: results are kept, and a production build computes some of them
/// beforehand. During development text transformations run twice to find out.
/// With several plugins, each gets what the one before returned.
mixin CompilerPlugin on LahgPlugin {
  @override
  Set<ExtensionPoint> get extensionPoints => {
    ...super.extensionPoints,
    ExtensionPoint.compiler,
  };

  /// Changes the text of a module.
  void transformSource(SourceEditor source) {}

  /// Returns the statements to use instead of those of [module], or the same
  /// list when there is nothing to change. [AstRewriter] helps with that.
  ///
  /// What the module exports must stay there: others import it by name. Nodes
  /// that replace others should take over their `span`.
  List<Statement> transformModule(ParsedModule module) => module.statements;

  /// Problems of [module]. Give each a `span`, so it can be shown in place.
  ///
  /// An error keeps the module from being used; a warning is reported.
  Iterable<Diagnostic> check(ParsedModule module) => const [];

  /// Returns the text to use instead of [css], the stylesheet at [path].
  String transformStylesheet(String css, String path) => css;

  /// Whether [transformDocument] is to be called.
  ///
  /// Pages are then sent when they are complete, also those with values that
  /// are still awaited.
  bool get transformsDocuments => false;

  /// Returns the HTML to send instead of [html], the page rendered from the
  /// module [path].
  ///
  /// The parts the browser runtime relies on — `data-lahg-*` attributes and
  /// the hydration payload — must stay as they are.
  String transformDocument(String html, String path) => html;
}

/// Runs the compiler plugins of an application.
class PluginPipeline {
  PluginPipeline(
    this.registry, {
    this.prepared = false,
    bool? checkRepeats,
    this.onWarning,
  }) : checkRepeats = checkRepeats ?? !registry.isProduction;

  final PluginRegistry registry;

  /// Whether text and stylesheets went through the plugins already, when the
  /// application was built.
  final bool prepared;

  /// Whether text is changed twice to find out if the result is the same.
  /// By default outside of production.
  final bool checkRepeats;

  /// Receives the warnings of [CompilerPlugin.check].
  void Function(Diagnostic warning)? onWarning;

  Iterable<CompilerPlugin> get _plugins => registry.active<CompilerPlugin>();

  static const _code = PluginException.hook;

  T _run<T>(CompilerPlugin plugin, String hook, String path, T Function() run) {
    try {
      return run();
    } on PluginException {
      rethrow;
    } catch (error, stackTrace) {
      throw PluginException(
        'plugin "${plugin.info.id}" failed in $hook($path): $error',
        code: _code,
        pluginId: plugin.info.id,
        cause: error,
        stackTrace: stackTrace,
      );
    }
  }

  Never _refuse(CompilerPlugin plugin, String hook, String path, String why) =>
      throw PluginException(
        'plugin "${plugin.info.id}": $hook($path) $why',
        code: _code,
        pluginId: plugin.info.id,
      );

  /// [source] after all plugins, and where its parts were.
  (String, SourceMapping?) source(String source, String path) {
    if (prepared) return (source, null);
    SourceMapping? mapping;
    var text = source;
    for (final plugin in _plugins) {
      (String, SourceMapping) edit() =>
          _run(plugin, 'transformSource', path, () {
            final editor = SourceEditor(text, path: path);
            plugin.transformSource(editor);
            return editor.apply();
          });

      final (changed, own) = edit();
      if (changed == text) continue;
      if (checkRepeats && edit().$1 != changed) {
        _refuse(
          plugin,
          'transformSource',
          path,
          'returned two different results for the same text',
        );
      }
      mapping = mapping == null ? own : own.after(mapping);
      text = changed;
    }
    return (text, mapping);
  }

  /// Parses [source], the text of the module [path] as it was written.
  ///
  /// [file] is what its spans name.
  List<Statement> parse(String source, String path, {String? file}) {
    final (text, mapping) = this.source(source, path);
    final List<Statement> parsed;
    try {
      parsed = Parser(text, file: file, mapping: mapping).parseProgram();
    } on Exception catch (error) {
      if (mapping == null ||
          (error is! ParseException && error is! LexerException)) {
        rethrow;
      }
      // Whose fault is it? Only a text that was fine blames a plugin.
      try {
        Parser(source, file: file).parseProgram();
      } on Exception {
        rethrow;
      }
      throw PluginException(
        'the text of $path is no longer valid after transformSource: $error',
        code: _code,
        cause: error,
      );
    }

    var statements = parsed;
    for (final plugin in _plugins) {
      final result = _run(
        plugin,
        'transformModule',
        path,
        () => plugin.transformModule(ParsedModule(path, statements)),
      );
      if (identical(result, statements)) continue;
      final lost = _exportsOf(statements).difference(_exportsOf(result));
      if (lost.isNotEmpty) {
        _refuse(
          plugin,
          'transformModule',
          path,
          'removed ${lost.join(', ')}, which other modules may import',
        );
      }
      if (result.whereType<ExportDefaultStatement>().length > 1) {
        _refuse(
          plugin,
          'transformModule',
          path,
          'returned more than one "export default"',
        );
      }
      statements = result;
    }
    return statements;
  }

  /// The names other modules can import.
  static Set<String> _exportsOf(List<Statement> statements) => {
    for (final statement in statements)
      ...switch (statement) {
        FunctionDeclaration(:final name) => [name],
        VariableDeclaration(:final name?) => [name],
        VariableDeclaration(:final pattern?) => [
          for (final binding in pattern) binding.name,
        ],
        ExportDefaultStatement() => const ['the default export'],
        _ => const <String>[],
      },
  };

  /// What the plugins have to say about [module]; nothing about one that was
  /// checked when the application was built.
  List<Diagnostic> check(ParsedModule module, {String? file}) => [
    for (final plugin in prepared ? const <CompilerPlugin>[] : _plugins)
      for (final problem in _run(
        plugin,
        'check',
        module.path,
        () => plugin.check(module).toList(),
      ))
        Diagnostic(
          code: problem.code,
          message: problem.message,
          severity: problem.severity,
          line: problem.line ?? problem.span?.start.line,
          column: problem.column ?? problem.span?.start.column,
          file: problem.file ?? file,
          expected: problem.expected,
          received: problem.received,
          span: problem.span,
          suggestion: problem.suggestion,
        ),
  ];

  /// [css] after all plugins.
  String stylesheet(String css, String path) {
    if (prepared) return css;
    var text = css;
    for (final plugin in _plugins) {
      final result = _run(
        plugin,
        'transformStylesheet',
        path,
        () => plugin.transformStylesheet(text, path),
      );
      if (result != text && _isBalanced(text) && !_isBalanced(result)) {
        // The rules after it would silently be lost.
        _refuse(
          plugin,
          'transformStylesheet',
          path,
          'returned CSS whose braces do not match',
        );
      }
      text = result;
    }
    return text;
  }

  static final _cssText = RegExp(
    r'''/\*[\s\S]*?\*/|"(?:\\[\s\S]|[^"\\])*"|'(?:\\[\s\S]|[^'\\])*'|\\[\s\S]''',
  );

  static bool _isBalanced(String css) {
    var depth = 0;
    for (final char in css.replaceAll(_cssText, '').codeUnits) {
      if (char == 0x7B) depth++;
      if (char == 0x7D && --depth < 0) return false;
    }
    return depth == 0;
  }

  /// Whether some plugin changes finished pages.
  bool get transformsDocuments =>
      _plugins.any((plugin) => plugin.transformsDocuments);

  /// The page [html] after all plugins.
  String document(String html, String path) {
    var text = html;
    for (final plugin in _plugins) {
      if (!plugin.transformsDocuments) continue;
      final result = _run(
        plugin,
        'transformDocument',
        path,
        () => plugin.transformDocument(text, path),
      );
      for (final part in const [
        '</body>',
        '</head>',
        'data-lahg-',
        'id="__lahg_hydration__"',
      ]) {
        if (part.allMatches(text).length > part.allMatches(result).length) {
          _refuse(
            plugin,
            'transformDocument',
            path,
            'removed "$part", which the page needs',
          );
        }
      }
      text = result;
    }
    return text;
  }
}
