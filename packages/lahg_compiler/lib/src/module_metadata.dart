/// Static metadata of a `.lah` module: what it declares about itself, read
/// from the AST without evaluating the module.
///
/// `lahg_server` uses it to discover routes:
///
/// ```lahg
/// export const route = '/tulisan/:slug';
/// export const routes = [{route: '/a'}, {route: '/b', file: 'views/b.lah'}];
/// ```
///
/// Working on the AST means a commented-out declaration, one inside a string
/// or one that is not exported is never mistaken for a route.
library;

import 'jsx/ast.dart';
import 'jsx/interpreter.dart' show LahgException;
import 'jsx/parser.dart';

/// One route a module declares for itself.
class DeclaredRoute {
  const DeclaredRoute(this.pattern, {this.file, this.line});

  /// URL pattern exactly as written in the source.
  final String pattern;

  /// Page file of a `routes` entry, relative to the app root; `null` means
  /// the declaring module itself.
  final String? file;

  /// 1-based source line of the declaration, when known.
  final int? line;
}

/// Metadata of one module (see the library documentation).
class ModuleMetadata {
  const ModuleMetadata({this.routes = const <DeclaredRoute>[]});

  /// Parses [source] and collects its declarations.
  ///
  /// Throws `ParseException`/`LexerException` when [source] is not valid
  /// `.lah`, and [LahgException] when a declaration is not a plain literal —
  /// routes must be known without running the module.
  factory ModuleMetadata.parse(String source) {
    // Most modules declare nothing: skip the parse for them.
    if (!_mayDeclare.hasMatch(source)) return const ModuleMetadata();

    final parser = Parser(source);
    final statements = parser.parseProgram();
    final exported = parser.exportedNames;
    final routes = <DeclaredRoute>[];
    for (final statement in statements) {
      if (statement is! VariableDeclaration) continue;
      final name = statement.name;
      if (name == null || !exported.contains(name)) continue;
      final line = statement.span?.start.line;
      if (name == 'route') {
        routes.add(
          DeclaredRoute(
            _string(statement.initializer, '"route"', line),
            line: line,
          ),
        );
      } else if (name == 'routes') {
        routes.addAll(_list(statement.initializer, line));
      }
    }
    return ModuleMetadata(routes: List.unmodifiable(routes));
  }

  /// Routes from `export const route` and `export const routes`, in source
  /// order.
  final List<DeclaredRoute> routes;

  static final RegExp _mayDeclare = RegExp(r'\broutes?\b');

  static Iterable<DeclaredRoute> _list(Expression value, int? line) sync* {
    if (value is! ArrayExpression) {
      throw _invalid(
        '"routes" must be an array of {route, file} objects',
        line,
      );
    }
    for (final element in value.elements) {
      final at = element.span?.start.line ?? line;
      if (element is! ObjectExpression) {
        throw _invalid(
          'every "routes" entry must be a {route, file} object',
          at,
        );
      }
      for (final key in element.properties.keys) {
        if (key == 'route' || key == 'file') continue;
        throw _invalid('unknown key "$key" in a "routes" entry', at);
      }
      final route = element.properties['route'];
      if (route == null) {
        throw _invalid('a "routes" entry needs a "route"', at);
      }
      final file = element.properties['file'];
      yield DeclaredRoute(
        _string(route, '"route"', at),
        file: file == null ? null : _string(file, '"file"', at),
        line: at,
      );
    }
  }

  static String _string(Expression value, String what, int? line) {
    if (value case LiteralExpression(value: final String text)) return text;
    if (value case TemplateExpression(parts: [final String text])) return text;
    throw _invalid('$what must be a string literal', line);
  }

  static LahgException _invalid(String message, int? line) => LahgException(
    'invalid route declaration${line == null ? '' : ' (line $line)'}: $message',
  );
}
