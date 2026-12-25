/// Leaving out what no page of an application uses.
library;

import '../jsx/ast.dart';
import '../jsx/parser.dart';
import '../shared/source_location.dart';
import 'dead_code.dart' show isInert;
import 'rewriter.dart';

/// What [shakeModules] left of an application.
class ShakenModules {
  const ShakenModules({
    required this.sources,
    required this.removedFiles,
    required this.removedNames,
  });

  /// The files that are needed: source text by path, sorted by path.
  /// Removed declarations leave their line breaks behind, so what remains is
  /// on the line it was written on.
  final Map<String, String> sources;

  /// Files nothing reaches, sorted.
  final List<String> removedFiles;

  /// Declarations and imports that were cut from [sources], by path.
  final Map<String, List<String>> removedNames;
}

/// Removes unreachable files, unused imports and unused declarations from
/// the modules of an application.
///
/// [sources] holds the text of every `.lah`, `.jsx` and `.css` file by path;
/// [resolve] turns an import specifier into such a path. [entries] are the
/// modules something other than an import asks for: pages, and whatever the
/// application's Dart code or its HTML files name. All their declarations
/// that [isNamedElsewhere] recognizes stay as well.
///
/// The result behaves like the original:
///
/// * a file goes only when no import leads to it from an entry;
/// * a declaration goes only when its name is used neither in its own module
///   nor by an import, and evaluating it does nothing (functions, literals);
/// * an import goes only when none of its names is used and evaluating the
///   module it names does nothing — no stylesheet, no call, no assignment;
/// * a module's default export and its `route` and `routes` always stay.
///
/// A module that does not parse is kept as it is, with everything it might
/// import.
ShakenModules shakeModules(
  Map<String, String> sources, {
  required Iterable<String> entries,
  required String? Function(String from, String specifier) resolve,
  bool Function(String name) isNamedElsewhere = _nowhere,
}) {
  final shaker = _Shaker(sources, resolve, isNamedElsewhere);
  entries.forEach(shaker.reachEntry);
  shaker.drain();
  return shaker.result();
}

bool _nowhere(String name) => false;

/// One module and which of its statements are used.
class _Module {
  _Module(this.path, this.source, this.statements)
    : used = List.filled(statements.length, false);

  final String path;
  final String source;
  final List<Statement> statements;
  final List<bool> used;

  /// Statements by the module-scope names they introduce.
  late final Map<String, List<int>> declares = () {
    final declares = <String, List<int>>{};
    for (final (index, statement) in statements.indexed) {
      for (final name in _namesOf(statement)) {
        (declares[name] ??= []).add(index);
      }
    }
    return declares;
  }();

  static Iterable<String> _namesOf(Statement statement) => switch (statement) {
    ImportStatement(:final defaultName, :final named) => [
      ?defaultName,
      ...named.keys,
    ],
    FunctionDeclaration(:final name) => [name],
    VariableDeclaration(:final name, :final pattern) => [
      ?name,
      ...?pattern?.map((binding) => binding.name),
    ],
    _ => const [],
  };
}

class _Shaker {
  _Shaker(this.sources, this.resolve, this.isNamedElsewhere);

  final Map<String, String> sources;
  final String? Function(String from, String specifier) resolve;
  final bool Function(String name) isNamedElsewhere;

  final Set<String> _reached = {};
  final Map<String, _Module?> _modules = {};
  final List<void Function()> _pending = [];

  void drain() {
    while (_pending.isNotEmpty) {
      _pending.removeLast()();
    }
  }

  /// The parsed module at [path]; `null` when it is something else, or does
  /// not parse.
  _Module? _module(String path) => _modules.putIfAbsent(path, () {
    final source = sources[path];
    if (source == null || !_isScript(path)) return null;
    try {
      return _Module(path, source, Parser(source, file: path).parseProgram());
    } on Exception {
      return null;
    }
  });

  static bool _isScript(String path) {
    final lower = path.toLowerCase();
    return lower.endsWith('.lah') || lower.endsWith('.jsx');
  }

  void reachEntry(String path) {
    reach(path);
    final module = _module(path);
    if (module == null) return;
    for (final name in module.declares.keys) {
      if (isNamedElsewhere(name)) _pending.add(() => useName(path, name));
    }
  }

  /// [path] is going to be evaluated: whatever has an effect there is used.
  void reach(String path) {
    if (!sources.containsKey(path) || !_reached.add(path)) return;
    final module = _module(path);
    if (module == null) {
      if (_isScript(path)) _reachImportsOf(sources[path]!, path);
      return;
    }
    for (final (index, statement) in module.statements.indexed) {
      if (!_isOptional(module, statement))
        _pending.add(() => _use(module, index));
    }
  }

  /// A module that cannot be read keeps everything its text seems to import.
  void _reachImportsOf(String source, String path) {
    for (final match in _specifier.allMatches(source)) {
      final target = resolve(path, match[2]!);
      if (target != null) _pending.add(() => reachEntry(target));
    }
  }

  static final RegExp _specifier = RegExp(
    r'''(['"])([^'"\n]+\.(?:lah|jsx|css))\1''',
    caseSensitive: false,
  );

  /// Something reads [name] from the scope of the module at [path].
  void useName(String path, String name) {
    final module = _module(path);
    if (module == null) return;
    for (final index in module.declares[name] ?? const <int>[]) {
      _pending.add(() => _use(module, index));
    }
  }

  void _use(_Module module, int index) {
    if (module.used[index]) return;
    module.used[index] = true;
    final statement = module.statements[index];
    if (statement is ImportStatement) {
      final target = resolve(module.path, statement.source);
      if (target == null) return;
      reach(target);
      for (final name in statement.named.values) {
        useName(target, name);
      }
      return;
    }
    for (final name in referencedNames([statement])) {
      useName(module.path, name);
    }
  }

  /// Whether [statement] may go when nothing uses the names it introduces.
  bool _isOptional(_Module module, Statement statement) {
    switch (statement) {
      case ImportStatement(:final defaultName, :final named):
        if (defaultName == null && named.isEmpty) return false;
        final target = resolve(module.path, statement.source);
        return target != null && _isPure(target, {});
      case FunctionDeclaration(:final name):
        return !_isDeclaration(name);
      case VariableDeclaration(name: final name?, :final initializer):
        return !_isDeclaration(name) && isInert(initializer);
      default:
        return false;
    }
  }

  /// `route` and `routes` tell the server about a page.
  static bool _isDeclaration(String name) =>
      name == 'route' || name == 'routes';

  final Map<String, bool> _pure = {};

  /// Whether evaluating the module at [path] and its imports does nothing
  /// but declare things.
  bool _isPure(String path, Set<String> visiting) {
    final known = _pure[path];
    if (known != null) return known;
    if (!visiting.add(path)) return false; // a circle: keep it
    final module = _module(path);
    final pure =
        module != null &&
        module.statements.every((statement) {
          switch (statement) {
            case ImportStatement():
              final target = resolve(path, statement.source);
              return target != null && _isPure(target, visiting);
            case FunctionDeclaration():
              return true;
            case VariableDeclaration(name: _?, :final initializer):
              return isInert(initializer);
            case ExportDefaultStatement(:final expression):
              return expression is IdentifierExpression || isInert(expression);
            default:
              return false;
          }
        });
    visiting.remove(path);
    return _pure[path] = pure;
  }

  ShakenModules result() {
    final kept = <String, String>{};
    final removed = <String, List<String>>{};
    for (final path in sources.keys.toList()..sort()) {
      if (!_reached.contains(path)) continue;
      final module = _module(path);
      if (module == null) {
        kept[path] = sources[path]!;
        continue;
      }
      final (source, names) = _cut(module);
      kept[path] = source;
      if (names.isNotEmpty) removed[path] = names;
    }
    return ShakenModules(
      sources: kept,
      removedFiles: [
        for (final path in sources.keys)
          if (!_reached.contains(path)) path,
      ]..sort(),
      removedNames: removed,
    );
  }

  /// The source of [module] without its unused statements, and their names.
  static (String, List<String>) _cut(_Module module) {
    final source = module.source;
    final out = StringBuffer();
    final names = <String>[];
    var copied = 0;
    var left = 0;
    for (final (index, statement) in module.statements.indexed) {
      final range = module.used[index] ? null : _rangeOf(source, statement);
      if (range == null || range.$1 < copied) {
        left++;
        continue;
      }
      final (start, end) = range;
      out
        ..write(source.substring(copied, start))
        ..write(_blank(source, start, end));
      copied = end;
      names.addAll(_Module._namesOf(statement));
    }
    if (names.isEmpty) return (source, names);
    out.write(source.substring(copied));
    final result = '$out';
    try {
      if (Parser(result, file: module.path).parseProgram().length == left) {
        return (result, names);
      }
    } on Exception {
      // Fall through: better too much than something else than was written.
    }
    return (source, const []);
  }

  static final RegExp _export = RegExp(r'\bexport[ \t\r\n]+$');
  static final RegExp _semicolon = RegExp(r'[ \t]*;');

  /// Where [statement] is written, with `export` and the semicolon.
  static (int, int)? _rangeOf(String source, Statement statement) {
    final SourceSpan? span = statement.span;
    if (span == null) return null;
    var start = span.start.offset;
    var end = span.end.offset;
    final export = _export.firstMatch(source.substring(0, start));
    if (export != null) start = export.start;
    if (source[end - 1] != ';') {
      end = _semicolon.matchAsPrefix(source, end)?.end ?? end;
    }
    return (start, end);
  }

  /// The line breaks of a removed range; the whole range as spaces when
  /// other code follows on its last line, which then keeps its column.
  static String _blank(String source, int start, int end) {
    final text = source.substring(start, end);
    final lineEnd = source.indexOf('\n', end);
    final rest = source.substring(end, lineEnd < 0 ? source.length : lineEnd);
    return rest.trim().isEmpty
        ? text.replaceAll(_notLineBreak, '')
        : text.replaceAll(_notLineBreak, ' ');
  }

  static final RegExp _notLineBreak = RegExp(r'[^\r\n]');
}
