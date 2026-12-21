/// Interpreter for the JS/JSX subset: evaluates JSX modules and renders them
/// to HTML strings for server-side rendering.
library;

import 'dart:io';

import '../css/css_rules.dart';
import 'ast.dart';
import 'parser.dart';

class LahgException implements Exception {
  LahgException(this.message);

  final String message;

  @override
  String toString() => 'Lahg error: $message';
}

/// A native Dart function callable from JSX (`typedef` style API).
typedef LahgFunction = Object? Function(List<Object?> arguments);

/// Escapes a value for safe interpolation into HTML text or attributes.
String escapeHtml(Object? value) {
  final text = value.toString();
  final buffer = StringBuffer();
  for (final char in text.split('')) {
    switch (char) {
      case '&':
        buffer.write('&amp;');
      case '<':
        buffer.write('&lt;');
      case '>':
        buffer.write('&gt;');
      case '"':
        buffer.write('&quot;');
      case "'":
        buffer.write('&#39;');
      default:
        buffer.write(char);
    }
  }
  return buffer.toString();
}

// ---------------------------------------------------------------------------
// Scopes and closures
// ---------------------------------------------------------------------------

class Scope {
  Scope([this.parent]);

  final Scope? parent;
  final Map<String, Object?> values = <String, Object?>{};

  bool contains(String name) =>
      values.containsKey(name) || (parent?.contains(name) ?? false);

  Object? lookup(String name) {
    if (values.containsKey(name)) return values[name];
    return parent?.lookup(name);
  }

  void define(String name, Object? value) => values[name] = value;

  /// Assigns to an existing binding (walks up the scope chain).
  void assign(String name, Object? value) {
    if (values.containsKey(name)) {
      values[name] = value;
      return;
    }
    final parentScope = parent;
    if (parentScope != null && parentScope.contains(name)) {
      parentScope.assign(name, value);
      return;
    }
    values[name] = value;
  }
}

class FunctionClosure {
  const FunctionClosure({
    required this.params,
    required this.body,
    required this.isExpressionBody,
    required this.scope,
  });

  final List<Param> params;

  /// `List<Statement>` for block bodies, `Expression` for `=> expr`.
  final Object body;
  final bool isExpressionBody;
  final Scope scope;
}

/// Marker for the `css` CSS-in-JS tagged template.
class CssTag {
  const CssTag();
}

/// JSX children passed to a component as `props.children`, rendered with the
/// scope of the place where they were written.
class ChildrenValue {
  ChildrenValue(this.children, this.scope, this._renderNode);

  final List<JsxNode> children;
  final Scope scope;
  final String Function(JsxNode node, Scope scope) _renderNode;

  String render() =>
      children.map((child) => _renderNode(child, scope)).join();
}

/// A JSX node paired with the scope it was written in, so that identifiers
/// captured by an arrow function (`items.map(x => <li>{x}</li>)`) resolve
/// when the node is eventually rendered.
class BoundJsx {
  BoundJsx(this.node, this.scope);

  final JsxNode node;
  final Scope scope;
}

class _ReturnSignal {
  const _ReturnSignal(this.value);

  final Object? value;
}

// ---------------------------------------------------------------------------
// Modules
// ---------------------------------------------------------------------------

class LahgModule {
  LahgModule(this.path);

  /// Absolute path of the module file.
  final String path;
  final Scope scope = Scope();
  Object? defaultExpressionValue;
  String? defaultName;
  bool evaluated = false;

  /// Modification time of [path] as it was when this module was parsed.
  DateTime? selfStamp;

  /// Modification time of every imported file (modules and stylesheets) at
  /// the moment this module was evaluated. A dependency whose file changed
  /// since then invalidates this module, all the way up the import tree.
  final Map<String, DateTime> depStamps = <String, DateTime>{};

  Object? get defaultExport {
    if (defaultExpressionValue != null) return defaultExpressionValue;
    final name = defaultName;
    if (name != null) return scope.lookup(name);
    return null;
  }
}

// ---------------------------------------------------------------------------
// Runtime
// ---------------------------------------------------------------------------

/// Loads, evaluates and renders JSX modules against an HTML skeleton.
class LahgRuntime {
  LahgRuntime({required Object root, CssRegistry? css, bool cacheModules = true})
      : root = root is Directory ? root : Directory('$root'),
        css = css ?? CssRegistry(),
        cacheModules = cacheModules;

  /// Root directory that module specifiers resolve against (usually the
  /// directory containing `index.html`).
  final Directory root;

  /// CSS collected from `import './styles.css'` and `css\`...\`` templates.
  final CssRegistry css;

  final bool cacheModules;
  final Map<String, LahgModule> _modules = <String, LahgModule>{};
  late final Evaluator _evaluator = Evaluator(this);

  /// Modification time of [path], or `null` when the file is missing.
  DateTime? _stampOf(String path) {
    try {
      return File(path).statSync().modified;
    } on FileSystemException {
      return null;
    }
  }

  /// Whether [module] and everything it imported still match the files they
  /// were evaluated from — so an edited dependency invalidates its importers.
  bool _isFresh(LahgModule module, Set<String> visited) {
    if (!module.evaluated) return false;
    if (!visited.add(module.path)) return true; // cycle: already being checked

    final self = _stampOf(module.path);
    if (self == null || module.selfStamp == null || self != module.selfStamp) {
      return false;
    }
    for (final entry in module.depStamps.entries) {
      final current = _stampOf(entry.key);
      if (current == null || current != entry.value) return false;
      final child = _modules[entry.key];
      if (child != null && !_isFresh(child, visited)) return false;
    }
    return true;
  }

  Evaluator get evaluator => _evaluator;

  /// Parses and evaluates [path] (absolute or relative to [root]).
  LahgModule loadModule(String path) {
    final candidate = path.startsWith('/') || RegExp(r'^[a-zA-Z]:').hasMatch(path)
        ? path
        : '${root.path}${Platform.pathSeparator}$path';
    final absolute = normalizePath(File(candidate).absolute.path);
    if (cacheModules) {
      final cached = _modules[absolute];
      if (cached != null && cached.evaluated && _isFresh(cached, <String>{})) {
        return cached;
      }
    }
    final file = File(absolute);
    if (!file.existsSync()) {
      throw LahgException('module not found: $absolute');
    }
    // Captured before reading, so a file edited while it is being evaluated
    // is detected by the next request instead of passing as fresh.
    final stamp = _stampOf(absolute);
    final module = LahgModule(absolute);
    if (cacheModules) _modules[absolute] = module;
    try {
      final statements = Parser(file.readAsStringSync()).parseProgram();
      // Marked before execution so a circular import receives this module
      // (partially filled) instead of recursing forever.
      module.selfStamp = stamp;
      module.evaluated = true;
      _evaluator.execAll(statements, module.scope, module);
    } catch (_) {
      // A module that failed to parse or evaluate must never be served from
      // the cache: the next request has to see the error (or the fixed file)
      // again instead of a half-evaluated module.
      if (identical(_modules[absolute], module)) _modules.remove(absolute);
      rethrow;
    }
    return module;
  }

  /// Renders a JSX module to HTML (its default export, or [exportName]).
  String renderModule(String path, {String? exportName, Map<Object?, Object?> props = const {}}) {
    final module = loadModule(path);
    final value = exportName == null
        ? module.defaultExport
        : module.scope.lookup(exportName);
    if (value == null) {
      throw LahgException(
        exportName == null
            ? 'module ${_display(path)} has no default export'
            : 'module ${_display(path)} has no export "$exportName"',
      );
    }
    final target = _evaluator.isCallable(value)
        ? _evaluator.callTarget(value, [props], module.scope)
        : value;
    return _evaluator.renderValue(target, module.scope);
  }

  /// Renders a raw JSX snippet (useful for tests and partials).
  String renderJsx(String source) {
    final expression = Parser(source).parseSingleExpression();
    final scope = Scope();
    final value = _evaluator.evalExpr(expression, scope);
    return _evaluator.renderValue(value, scope);
  }

  /// Forgets cached modules (e.g. after files change while `cacheModules` is
  /// enabled).
  void clearCache() => _modules.clear();

  String _display(String path) => path.replaceAll('\\', '/');

  static String normalizePath(String path) {
    final parts = <String>[];
    for (final part in path.replaceAll('\\', '/').split('/')) {
      if (part.isEmpty || part == '.') continue;
      if (part == '..') {
        if (parts.isNotEmpty) parts.removeLast();
        continue;
      }
      parts.add(part);
    }
    final prefix = path.startsWith('/') ? '/' : '';
    final joined = parts.join('/');
    if (RegExp(r'^[a-zA-Z]:').hasMatch(joined)) return joined;
    return '$prefix$joined';
  }
}

// ---------------------------------------------------------------------------
// Evaluator
// ---------------------------------------------------------------------------

class Evaluator {
  Evaluator(this.runtime);

  final LahgRuntime runtime;
  static const _noBuiltin = Object();
  static const _cssTag = CssTag();

  // -------------------------------------------------------------------------
  // Statements
  // -------------------------------------------------------------------------

  void execAll(List<Statement> statements, Scope scope, LahgModule? module) {
    for (final statement in statements) {
      exec(statement, scope, module);
    }
  }

  void exec(Statement statement, Scope scope, LahgModule? module) {
    switch (statement) {
      case ImportStatement():
        _execImport(statement, scope, module);
      case FunctionDeclaration(:final name, :final params, :final body):
        scope.define(
          name,
          FunctionClosure(
            params: params,
            body: body,
            isExpressionBody: false,
            scope: scope,
          ),
        );
      case VariableDeclaration(:final name, :final initializer):
        scope.define(name, evalExpr(initializer, scope));
      case ReturnStatement(:final expression):
        throw _ReturnSignal(expression == null ? null : evalExpr(expression, scope));
      case IfStatement(:final condition, :final thenBranch, :final elseBranch):
        if (evalTruthy(evalExpr(condition, scope))) {
          execAll(thenBranch, scope, module);
        } else if (elseBranch != null) {
          execAll(elseBranch, scope, module);
        }
      case ExpressionStatement(:final expression):
        evalExpr(expression, scope);
      case ExportDefaultStatement(:final expression):
        if (module == null) {
          throw LahgException('export default outside of a module');
        }
        if (expression is IdentifierExpression) {
          module.defaultName = expression.name;
        } else {
          module.defaultExpressionValue = evalExpr(expression, scope);
        }
      case ThrowStatement(:final expression):
        throw LahgException('${evalExpr(expression, scope)}');
    }
  }

  void _execImport(ImportStatement statement, Scope scope, LahgModule? module) {
    final base = module == null ? runtime.root.path : module.path;
    final resolved = _resolveSpecifier(base, statement.source);
    // Remember when the imported file last changed, so editing it later
    // invalidates this module (and every module importing it).
    module?.depStamps[resolved] = runtime._stampOf(resolved) ?? DateTime(0);

    if (resolved.toLowerCase().endsWith('.css')) {
      final file = File(resolved);
      if (!file.existsSync()) {
        throw LahgException('stylesheet not found: $resolved');
      }
      runtime.css.registerFile(
        file.readAsStringSync(),
        path: _relativeToRoot(resolved),
      );
      return;
    }

    final imported = runtime.loadModule(resolved);
    final defaultName = statement.defaultName;
    if (defaultName != null) {
      scope.define(defaultName, imported.defaultExport);
    }
    statement.named.forEach((local, exported) {
      if (!imported.scope.contains(exported)) {
        throw LahgException(
          'module ${_relativeToRoot(resolved)} has no export "$exported"',
        );
      }
      scope.define(local, imported.scope.lookup(exported));
    });
  }

  String _resolveSpecifier(String fromPath, String specifier) {
    final directory = fromPath.replaceAll('\\', '/');
    final lastSlash = directory.lastIndexOf('/');
    final parent = lastSlash <= 0 ? directory : directory.substring(0, lastSlash);
    return LahgRuntime.normalizePath('$parent/$specifier');
  }

  String _relativeToRoot(String path) {
    final root = runtime.root.path.replaceAll('\\', '/');
    final normalized = path.replaceAll('\\', '/');
    if (normalized.startsWith(root)) {
      return normalized.substring(root.length).replaceFirst(RegExp(r'^/'), '');
    }
    return normalized;
  }

  // -------------------------------------------------------------------------
  // Expressions
  // -------------------------------------------------------------------------

  Object? evalExpr(Expression expression, Scope scope) {
    switch (expression) {
      case LiteralExpression(:final value):
        return value;
      case IdentifierExpression(:final name):
        return _lookup(name, scope);
      case MemberExpression(:final object, :final property, :final computed):
        final target = evalExpr(object, scope);
        final key = computed
            ? evalExpr(property, scope)
            : (property as LiteralExpression).value;
        return _member(target, key);
      case CallExpression():
        return _evalCall(expression, scope);
      case BinaryExpression(:final operator, :final left, :final right):
        return _binary(operator, evalExpr(left, scope), evalExpr(right, scope));
      case LogicalExpression(:final operator, :final left, :final right):
        final l = evalExpr(left, scope);
        return switch (operator) {
          '&&' => evalTruthy(l) ? evalExpr(right, scope) : l,
          '||' => evalTruthy(l) ? l : evalExpr(right, scope),
          _ => l == null ? evalExpr(right, scope) : l,
        };
      case UnaryExpression(:final operator, :final operand):
        return _unary(operator, evalExpr(operand, scope));
      case ConditionalExpression(:final condition, :final consequent, :final alternate):
        return evalTruthy(evalExpr(condition, scope))
            ? evalExpr(consequent, scope)
            : evalExpr(alternate, scope);
      case ObjectExpression(:final properties):
        final map = <String, Object?>{};
        properties.forEach((key, value) {
          map[key] = evalExpr(value, scope);
        });
        return map;
      case ObjectWithSpreads(:final object, :final spreads):
        final map = <String, Object?>{};
        for (final spread in spreads) {
          final value = evalExpr(spread, scope);
          if (value is Map) {
            value.forEach((key, entry) => map['$key'] = entry);
          }
        }
        object.properties.forEach((key, value) {
          map[key] = evalExpr(value, scope);
        });
        return map;
      case ArrayExpression(:final elements):
        return [for (final element in elements) evalExpr(element, scope)];
      case ArrowFunctionExpression():
        return FunctionClosure(
          params: expression.params,
          body: expression.body,
          isExpressionBody: expression.isExpressionBody,
          scope: scope,
        );
      case TemplateExpression(:final parts):
        final buffer = StringBuffer();
        for (final part in parts) {
          buffer.write(part is String ? part : evalExpr(part as Expression, scope));
        }
        return buffer.toString();
      case JsxExpression(:final element):
        return BoundJsx(element, scope);
    }
  }

  Object? _lookup(String name, Scope scope) {
    if (scope.contains(name)) return scope.lookup(name);
    switch (name) {
      case 'css':
        return _cssTag;
      case 'NaN':
        return double.nan;
      case 'Infinity':
        return double.infinity;
      case 'undefined':
        return null;
    }
    throw LahgException('undefined variable "$name"');
  }

  // -------------------------------------------------------------------------
  // Calls
  // -------------------------------------------------------------------------

  Object? _evalCall(CallExpression expression, Scope scope) {
    final args = [
      for (final argument in expression.arguments) evalExpr(argument, scope),
    ];

    final callee = expression.callee;
    if (callee is MemberExpression) {
      final target = evalExpr(callee.object, scope);
      final key = callee.computed
          ? evalExpr(callee.property, scope)
          : (callee.property as LiteralExpression).value;
      final builtin = _listBuiltin(target, key, args, scope);
      if (builtin != _noBuiltin) return builtin;
      final stringBuiltin = _stringBuiltin(target, key, args);
      if (stringBuiltin != _noBuiltin) return stringBuiltin;
      return callTarget(_member(target, key), args, scope);
    }

    return callTarget(evalExpr(callee, scope), args, scope);
  }

  /// Invokes any callable value: closures, native [LahgFunction]s, the `css`
  /// tag and plain Dart `Function`s taking a single `List<Object?>`.
  Object? callTarget(Object? target, List<Object?> args, Scope scope) {
    if (target is FunctionClosure) return _callClosure(target, args);
    if (target is CssTag) {
      final source = args.isNotEmpty ? '${args.first}' : '';
      return runtime.css.register(source);
    }
    if (target is LahgFunction) return target(args);
    if (target is Function) {
      // Plain Dart function: called with the arguments list.
      return Function.apply(target, [args]);
    }
    throw LahgException('value is not callable: ${target.runtimeType}');
  }

  Object? _callClosure(FunctionClosure closure, List<Object?> args) {
    final local = Scope(closure.scope);
    for (final param in closure.params) {
      final raw = param.argIndex < args.length ? args[param.argIndex] : null;
      local.define(
        param.name,
        param.destructured ? (raw is Map ? raw[param.name] : null) : raw,
      );
    }
    if (closure.isExpressionBody) {
      return evalExpr(closure.body as Expression, local);
    }
    try {
      execAll(closure.body as List<Statement>, local, null);
    } on _ReturnSignal catch (signal) {
      return signal.value;
    }
    return null;
  }

  Object? _listBuiltin(Object? target, Object? key, List<Object?> args, Scope scope) {
    if (target is! List) return _noBuiltin;
    final name = '$key';
    switch (name) {
      case 'map':
        final fn = args.isNotEmpty ? args.first : null;
        return [
          for (var i = 0; i < target.length; i++)
            callTarget(fn, [target[i], i], scope),
        ];
      case 'filter':
        final fn = args.isNotEmpty ? args.first : null;
        return [
          for (var i = 0; i < target.length; i++)
            if (evalTruthy(callTarget(fn, [target[i], i], scope))) target[i],
        ];
      case 'forEach':
        final fn = args.isNotEmpty ? args.first : null;
        for (var i = 0; i < target.length; i++) {
          callTarget(fn, [target[i], i], scope);
        }
        return null;
      case 'join':
        final separator = args.isNotEmpty ? '${args.first}' : ',';
        return target.map((item) => '${item ?? ''}').join(separator);
      case 'includes':
        return target.contains(args.isNotEmpty ? args.first : null);
      case 'indexOf':
        return target.indexOf(args.isNotEmpty ? args.first : null);
      case 'slice':
        final start = args.isNotEmpty && args.first is num ? (args.first as num).toInt() : 0;
        final end = args.length > 1 && args[1] is num ? (args[1] as num).toInt() : target.length;
        final s = _clamp(start < 0 ? target.length + start : start, 0, target.length);
        final e = _clamp(end < 0 ? target.length + end : end, 0, target.length);
        return s <= e ? target.sublist(s, e) : <Object?>[];
      case 'reverse':
        return target.reversed.toList();
      case 'some':
        final fn = args.isNotEmpty ? args.first : null;
        return target.any((item) => evalTruthy(callTarget(fn, [item], scope)));
      case 'every':
        final fn = args.isNotEmpty ? args.first : null;
        return target.every((item) => evalTruthy(callTarget(fn, [item], scope)));
      case 'reduce':
        final fn = args.isNotEmpty ? args.first : null;
        var acc = args.length > 1 ? args[1] : null;
        var started = args.length > 1;
        for (final item in target) {
          if (!started) {
            acc = item;
            started = true;
            continue;
          }
          acc = callTarget(fn, [acc, item], scope);
        }
        return acc;
      case 'concat':
        final result = List<Object?>.from(target);
        for (final arg in args) {
          if (arg is List) {
            result.addAll(arg);
          } else {
            result.add(arg);
          }
        }
        return result;
      case 'fill':
        return List<Object?>.filled(target.length, args.isNotEmpty ? args.first : null);
      case 'at':
        final index = args.isNotEmpty && args.first is num ? (args.first as num).toInt() : 0;
        final real = index < 0 ? target.length + index : index;
        return (real >= 0 && real < target.length) ? target[real] : null;
    }
    return _noBuiltin;
  }

  Object? _stringBuiltin(Object? target, Object? key, List<Object?> args) {
    if (target is! String) return _noBuiltin;
    final name = '$key';
    String arg(int i, [String fallback = '']) =>
        i < args.length && args[i] != null ? '${args[i]}' : fallback;
    switch (name) {
      case 'toUpperCase':
        return target.toUpperCase();
      case 'toLowerCase':
        return target.toLowerCase();
      case 'trim':
        return target.trim();
      case 'trimStart':
        return target.trimLeft();
      case 'trimEnd':
        return target.trimRight();
      case 'split':
        return target.split(arg(0));
      case 'replace':
        return target.replaceFirst(arg(0), arg(1));
      case 'replaceAll':
        return target.replaceAll(arg(0), arg(1));
      case 'contains':
        return target.contains(arg(0));
      case 'startsWith':
        return target.startsWith(arg(0));
      case 'endsWith':
        return target.endsWith(arg(0));
      case 'indexOf':
        return target.indexOf(arg(0));
      case 'substring':
        final start = args.isNotEmpty && args.first is num ? (args.first as num).toInt() : 0;
        final end = args.length > 1 && args[1] is num ? (args[1] as num).toInt() : target.length;
        final s = _clamp(start, 0, target.length);
        final e = _clamp(end, 0, target.length);
        return s <= e ? target.substring(s, e) : target.substring(s);
      case 'padStart':
        return target.padLeft(args.isNotEmpty && args.first is num ? (args.first as num).toInt() : 0, arg(1, ' '));
      case 'padEnd':
        return target.padRight(args.isNotEmpty && args.first is num ? (args.first as num).toInt() : 0, arg(1, ' '));
      case 'repeat':
        final count = args.isNotEmpty && args.first is num ? (args.first as num).toInt() : 0;
        final buffer = StringBuffer();
        for (var i = 0; i < count; i++) {
          buffer.write(target);
        }
        return buffer.toString();
      case 'charAt':
        final index = args.isNotEmpty && args.first is num ? (args.first as num).toInt() : 0;
        return (index >= 0 && index < target.length) ? target[index] : '';
      case 'toString':
        return target;
    }
    return _noBuiltin;
  }

  // -------------------------------------------------------------------------
  // Operators
  // -------------------------------------------------------------------------

  bool evalTruthy(Object? value) {
    if (value == null || value is bool) return value == true;
    if (value is num) return value != 0 && !value.isNaN;
    if (value is String) return value.isNotEmpty;
    return true;
  }

  Object? _unary(String operator, Object? operand) {
    switch (operator) {
      case '!':
        return !evalTruthy(operand);
      case '-':
        if (operand is num) return -operand;
        final parsed = double.tryParse('$operand');
        return parsed == null ? double.nan : -parsed;
      case '+':
        if (operand is num) return operand;
        final parsed = double.tryParse('$operand');
        return parsed ?? double.nan;
      case 'typeof':
        return switch (operand) {
          null => 'undefined',
          bool => 'boolean',
          num => 'number',
          String => 'string',
          List || Map => 'object',
          FunctionClosure || LahgFunction || Function => 'function',
          _ => 'object',
        };
    }
    throw LahgException('unsupported operator "$operator"');
  }

  Object? _binary(String operator, Object? left, Object? right) {
    switch (operator) {
      case '+':
        if (left is String || right is String) {
          return '${_stringify(left)}${_stringify(right)}';
        }
        if (left is num && right is num) return left + right;
        if (left is List && right is List) return [...left, ...right];
        return '${_stringify(left)}${_stringify(right)}';
      case '-':
      case '*':
      case '/':
      case '%':
        final l = _toNum(left);
        final r = _toNum(right);
        return switch (operator) {
          '-' => l - r,
          '*' => l * r,
          '/' => r == 0 ? double.infinity : l / r,
          _ => r == 0 ? double.nan : l % r,
        };
      case '==':
      case '===':
        return _equals(left, right);
      case '!=':
      case '!==':
        return !_equals(left, right);
      case '<':
        return _compare(left, right) < 0;
      case '>':
        return _compare(left, right) > 0;
      case '<=':
        return _compare(left, right) <= 0;
      case '>=':
        return _compare(left, right) >= 0;
    }
    throw LahgException('unsupported operator "$operator"');
  }

  double _toNum(Object? value) {
    if (value is num) return value.toDouble();
    if (value is bool) return value ? 1 : 0;
    return double.tryParse('$value') ?? double.nan;
  }

  bool _equals(Object? left, Object? right) {
    if (left is num && right is num) {
      return left.toDouble() == right.toDouble();
    }
    if (left is List && right is List) {
      if (left.length != right.length) return false;
      for (var i = 0; i < left.length; i++) {
        if (!_equals(left[i], right[i])) return false;
      }
      return true;
    }
    if (left is Map && right is Map) {
      if (left.length != right.length) return false;
      var matches = true;
      left.forEach((key, value) {
        if (!right.containsKey(key) || !_equals(value, right[key])) {
          matches = false;
        }
      });
      return matches;
    }
    return left == right;
  }

  int _compare(Object? left, Object? right) {
    if (left is String && right is String) return left.compareTo(right);
    return _toNum(left).compareTo(_toNum(right));
  }

  String _stringify(Object? value) {
    if (value == null) return 'null';
    if (value is String) return value;
    if (value is bool) return '$value';
    if (value is num) {
      if (value is double && value.isNaN) return 'NaN';
      if (value == value.roundToDouble() && value.abs() < 1e21) {
        return value.toInt().toString();
      }
      return '$value';
    }
    if (value is List) return value.map(_stringify).join(',');
    return '$value';
  }

  Object? _member(Object? object, Object? key) {
    if (object == null) return null;
    if (object is Map) return object['$key'];
    if (object is List) {
      if (key == 'length') return object.length;
      if (key is num) {
        final index = key.toInt();
        return index >= 0 && index < object.length ? object[index] : null;
      }
      final parsed = int.tryParse('$key');
      if (parsed != null) {
        return parsed >= 0 && parsed < object.length ? object[parsed] : null;
      }
      return null;
    }
    if (object is String) {
      if (key == 'length') return object.length;
      final parsed = int.tryParse('$key');
      if (parsed != null) {
        return parsed >= 0 && parsed < object.length ? object[parsed] : null;
      }
      return null;
    }
    if (object is FunctionClosure) return null;
    return null;
  }

  // -------------------------------------------------------------------------
  // JSX rendering
  // -------------------------------------------------------------------------

  String renderValue(Object? value, Scope scope) {
    if (value == null || value is bool) return '';
    if (value is BoundJsx) return renderNode(value.node, value.scope);
    if (value is JsxNode) return renderNode(value, scope);
    if (value is ChildrenValue) return value.render();
    if (value is List) {
      return value.map((item) => renderValue(item, scope)).join();
    }
    // Numbers stringify like JavaScript: integral doubles print without the
    // trailing `.0` (`5 - 3` renders `2`, not `2.0`).
    return escapeHtml(_stringify(value));
  }

  String renderNode(JsxNode node, Scope scope) {
    switch (node) {
      case JsxTextNode(:final text):
        return escapeHtml(text);
      case JsxExpressionContainerNode(:final expression, :final spread):
        if (expression == null || spread) return '';
        return renderValue(evalExpr(expression, scope), scope);
      case JsxFragmentNode(:final children):
        return children.map((child) => renderNode(child, scope)).join();
      case JsxElementNode():
        return _renderElement(node, scope);
    }
  }

  String _renderElement(JsxElementNode node, Scope scope) {
    final props = collectProps(node.attributes, scope);

    if (isComponentName(node.name)) {
      props['children'] = ChildrenValue(node.children, scope, renderNode);
      final target = resolveComponent(node.name, scope);
      final result = callTarget(target, [props], scope);
      return renderValue(result, scope);
    }

    return _renderHost(node, props, scope);
  }

  Map<String, Object?> collectProps(List<JsxAttribute> attributes, Scope scope) {
    final props = <String, Object?>{};
    for (final attribute in attributes) {
      switch (attribute) {
        case JsxSpreadAttributeNode(:final expression):
          final value = evalExpr(expression, scope);
          if (value is Map) {
            value.forEach((key, entry) => props['$key'] = entry);
          }
        case JsxNameAttribute(:final name, :final value):
          props[name] = value == null ? true : evalExpr(value, scope);
      }
    }
    return props;
  }

  static const _voidElements = <String>{
    'area', 'base', 'br', 'col', 'embed', 'hr', 'img', 'input',
    'link', 'meta', 'param', 'source', 'track', 'wbr',
  };

  static const _attributeRenames = <String, String>{
    'className': 'class',
    'htmlFor': 'for',
  };

  String _renderHost(JsxElementNode node, Map<String, Object?> props, Scope scope) {
    final attributes = StringBuffer();
    String? rawInnerHtml;

    props.forEach((name, value) {
      if (name == 'children') return;
      if (name == 'key' || name == 'ref') return;
      if (name == 'dangerouslySetInnerHTML') {
        if (value is Map) {
          final html = value['__html'];
          if (html != null) rawInnerHtml = '$html';
        }
        return;
      }
      // Event handlers are client-side only; string attributes are kept.
      if (name.startsWith('on') && isCallable(value)) return;

      if (value == null || value == false) return;
      final attributeName = _attributeRenames[name] ?? name;
      if (value == true) {
        attributes.write(' $attributeName=""');
        return;
      }
      if (name == 'style' && value is Map) {
        final cssText = styleObjectToCss(value);
        if (cssText.isNotEmpty) {
          attributes.write(' style="${escapeHtml(cssText)}"');
        }
        return;
      }
      final rendered = value is List ? value.join(' ') : _stringify(value);
      attributes.write(' $attributeName="${escapeHtml(rendered)}"');
    });

    final buffer = StringBuffer();
    buffer.write('<${node.name}$attributes>');
    if (rawInnerHtml != null) {
      buffer.write(rawInnerHtml);
    } else {
      for (final child in node.children) {
        buffer.write(renderNode(child, scope));
      }
    }
    if (!_voidElements.contains(node.name)) {
      buffer.write('</${node.name}>');
    }
    return buffer.toString();
  }

  bool isCallable(Object? value) =>
      value is FunctionClosure || value is LahgFunction || value is Function;

  static int _clamp(int value, int low, int high) =>
      value < low ? low : (value > high ? high : value);

  bool isComponentName(String name) {
    if (name.isEmpty) return false;
    if (name.contains('.')) return true;
    final code = name.codeUnitAt(0);
    return code >= 65 && code <= 90;
  }

  /// Resolves a component reference (`Card`, `Layout.Header`) in [scope].
  Object? resolveComponent(String name, Scope scope) {
    final parts = name.split('.');
    var current = _lookup(parts[0], scope);
    for (var i = 1; i < parts.length; i++) {
      current = _member(current, parts[i]);
    }
    return current;
  }
}
