/// Prints expressions back to source — how JSX handlers and bindings become
/// strings the browser-side runtime can parse again.
///
/// The server derives declarative updates from component code:
///
/// ```jsx
/// <button onClick={() => setCount(count + 1)}>+</button>
/// ```
///
/// becomes `data-lahg-update='{"count":"count + 1"}'`, printed from the
/// handler's AST. Anything outside the island subset (assignments, arrow
/// functions, free function calls, ...) prints as `null`, and the render then
/// reports a warning instead of emitting an update the browser cannot run.
library;

import 'ast.dart';

/// Prints [expression] as source, or `null` when it contains a node the
/// island subset cannot represent.
///
/// [rename] maps identifiers to replacements — used to turn the event
/// parameter of a handler into `$event` (`e => setQuery(e.target.value)` →
/// `"$event.target.value"`).
String? printExpression(
  Expression expression, {
  Map<String, String> rename = const <String, String>{},
}) {
  final printer = _Printer(rename);
  printer.write(expression);
  return printer.ok ? printer.out.toString() : null;
}

/// The function a method of a list is given, in the form the browser knows: it
/// has [item] and, when [body] asks for it, [index] as names nothing else has.
ArrowFunctionExpression listFunction(
  String item,
  String index,
  Expression body,
) {
  final names = <String>{};
  collectIdentifiers(body, names);
  return ArrowFunctionExpression([
    Param(item),
    if (names.contains(index)) Param(index, argIndex: 1),
  ], body);
}

bool _isListFunction(ArrowFunctionExpression node) =>
    node.params.firstOrNull?.name.startsWith(r'$item') ?? false;

/// Every identifier an expression reads (object keys and non-computed
/// property names are not identifiers).
void collectIdentifiers(Expression expression, Set<String> out) {
  switch (expression) {
    case IdentifierExpression(:final name):
      out.add(name);
    case MemberExpression(:final object, :final property, :final computed):
      collectIdentifiers(object, out);
      if (computed) collectIdentifiers(property, out);
    case CallExpression(:final callee, :final arguments):
      collectIdentifiers(callee, out);
      for (final argument in arguments) {
        collectIdentifiers(argument, out);
      }
    case BinaryExpression(:final left, :final right):
      collectIdentifiers(left, out);
      collectIdentifiers(right, out);
    case LogicalExpression(:final left, :final right):
      collectIdentifiers(left, out);
      collectIdentifiers(right, out);
    case UnaryExpression(:final operand):
      collectIdentifiers(operand, out);
    case ConditionalExpression(
      :final condition,
      :final consequent,
      :final alternate,
    ):
      collectIdentifiers(condition, out);
      collectIdentifiers(consequent, out);
      collectIdentifiers(alternate, out);
    case ArrayExpression(:final elements):
      for (final element in elements) {
        collectIdentifiers(
          element is SpreadExpression ? element.target : element,
          out,
        );
      }
    case ObjectExpression(:final properties):
      for (final value in properties.values) {
        collectIdentifiers(value, out);
      }
    case ComputedPropertyExpression(:final key, :final value):
      collectIdentifiers(key, out);
      collectIdentifiers(value, out);
    case ObjectWithSpreads(:final object, :final spreads):
      for (final spread in spreads) {
        collectIdentifiers(spread, out);
      }
      for (final value in object.properties.values) {
        collectIdentifiers(value, out);
      }
    case TemplateExpression(:final parts):
      for (final part in parts) {
        if (part is Expression) collectIdentifiers(part, out);
      }
    case AssignmentExpression(:final target, :final value):
      collectIdentifiers(target, out);
      collectIdentifiers(value, out);
    case UpdateExpression(:final target):
      collectIdentifiers(target, out);
    case SpreadExpression(:final target):
      collectIdentifiers(target, out);
    case ArrowFunctionExpression(:final params, body: final Expression body)
        when _isListFunction(expression):
      final names = <String>{};
      collectIdentifiers(body, names);
      out.addAll(names.difference({for (final param in params) param.name}));
    // Literal, JSX and arrow-function nodes contribute no free reads that
    // the island subset could resolve (arrows fail in printExpression).
    case LiteralExpression():
    case JsxExpression():
    case ArrowFunctionExpression():
      break;
  }
}

class _Printer {
  _Printer(this.rename);

  final Map<String, String> rename;
  final StringBuffer out = StringBuffer();
  bool ok = true;

  /// Writes [expression], in parentheses when it binds looser than [min];
  /// sets [ok] to `false` for anything the island subset cannot represent
  /// (the first failure short-circuits the whole print).
  void write(Expression expression, [int min = 0]) {
    if (!ok) return;
    if (_precedence(expression) < min) {
      out.write('(');
      write(expression);
      out.write(')');
      return;
    }
    switch (expression) {
      case LiteralExpression(:final value):
        _literal(value);
      case IdentifierExpression(:final name):
        out.write(rename[name] ?? name);
      case MemberExpression(
        :final object,
        :final property,
        :final computed,
        :final optional,
      ):
        // `3.toFixed()` would read the dot as part of the number.
        write(object, object.isNumber ? _parenthesized : _postfix);
        if (computed) {
          out.write(optional ? '?.[' : '[');
          write(property);
          out.write(']');
        } else {
          final key = property is LiteralExpression ? property.value : null;
          if (key is! String || !_isIdentifier(key)) {
            ok = false;
            return;
          }
          out.write(optional ? '?.$key' : '.$key');
        }
      case CallExpression(:final callee, :final arguments, :final optional):
        // The island runtime resolves methods, never free functions.
        if (callee is! MemberExpression || optional) {
          ok = false;
          return;
        }
        write(callee);
        out.write('(');
        for (var i = 0; i < arguments.length; i++) {
          if (i > 0) out.write(', ');
          final argument = arguments[i];
          if (argument is SpreadExpression) {
            out.write('...');
            write(argument.target);
          } else {
            write(argument);
          }
        }
        out.write(')');
      case BinaryExpression(:final operator, :final left, :final right):
      case LogicalExpression(:final operator, :final left, :final right):
        // Left-associative: `a - (b - c)` needs its parentheses, and
        // `(a ** b) ** c` as the only one of the other kind.
        final own = _precedence(expression);
        final isPower = operator == '**';
        write(left, isPower ? own + 1 : own);
        out.write(' $operator ');
        write(right, isPower ? own : own + 1);
      case UnaryExpression(:final operator, :final operand):
        out.write(operator);
        if (operator == 'typeof') out.write(' ');
        // `- -a` must not become the token `--`.
        final signed = switch (operand) {
          UnaryExpression() => operand.operator == operator,
          LiteralExpression(:final num value) => value.isNegative,
          _ => false,
        };
        write(operand, signed && operator != '!' ? _parenthesized : _unary);
      case ConditionalExpression(
        :final condition,
        :final consequent,
        :final alternate,
      ):
        write(condition, _conditional + 1);
        out.write(' ? ');
        write(consequent);
        out.write(' : ');
        write(alternate);
      case ArrayExpression(:final elements):
        out.write('[');
        for (var i = 0; i < elements.length; i++) {
          if (i > 0) out.write(', ');
          final element = elements[i];
          if (element is SpreadExpression) {
            out.write('...');
            write(element.target);
          } else {
            write(element);
          }
        }
        out.write(']');
      case ObjectExpression(:final properties):
        out.write('{');
        var first = true;
        properties.forEach((key, value) {
          if (!ok) return;
          if (!first) out.write(', ');
          first = false;
          _key(key);
          out.write(': ');
          write(value);
        });
        out.write('}');
      case ComputedPropertyExpression(:final key, :final value):
        out.write('{[');
        write(key);
        out.write(']: ');
        write(value);
        out.write('}');
      case ObjectWithSpreads(:final object, :final spreads):
        out.write('{');
        var first = true;
        void entry(void Function() body) {
          if (!ok) return;
          if (!first) out.write(', ');
          first = false;
          body();
        }

        for (final spread in spreads) {
          entry(() {
            out.write('...');
            write(spread);
          });
        }
        object.properties.forEach((key, value) {
          entry(() {
            _key(key);
            out.write(': ');
            write(value);
          });
        });
        out.write('}');
      case TemplateExpression(:final parts):
        out.write('`');
        for (final part in parts) {
          if (part is String) {
            _templateText(part);
          } else {
            out.write(r'${');
            write(part as Expression);
            out.write('}');
          }
        }
        out.write('`');
      case ArrowFunctionExpression(:final params, body: final Expression body)
          when _isListFunction(expression):
        out.write(
          params.length == 1
              ? params.single.name
              : '(${params.first.name}, ${params.last.name})',
        );
        out.write(' => ');
        final isObject = switch (body) {
          ObjectExpression() ||
          ObjectWithSpreads() ||
          ComputedPropertyExpression() => true,
          _ => false,
        };
        write(body, isObject ? _parenthesized : 0);
      // Not part of the island subset: assignments and updates are recognised
      // by the handler analysis before printing, arrow functions have no
      // browser-side equivalent, spreads only exist inside literals and
      // arguments (handled above) and JSX is markup, not an expression.
      case AssignmentExpression():
      case UpdateExpression():
      case SpreadExpression():
      case ArrowFunctionExpression():
      case JsxExpression():
        ok = false;
    }
  }

  void _key(String key) {
    if (_isIdentifier(key)) {
      out.write(key);
    } else {
      out.write(_quote(key));
    }
  }

  /// Template literal text: escapes what would end the literal or start a
  /// substitution, mirroring what the browser-side parser unescapes.
  void _templateText(String text) {
    for (var i = 0; i < text.length; i++) {
      final char = text[i];
      if (char == '\\' || char == '`') {
        out.write('\\$char');
      } else if (char == r'$' && i + 1 < text.length && text[i + 1] == '{') {
        out.write(r'\$');
      } else {
        out.write(char);
      }
    }
  }

  void _literal(Object? value) {
    switch (value) {
      case null:
        out.write('null');
      case bool():
        out.write(value ? 'true' : 'false');
      case num():
        if (value is double &&
            value == value.roundToDouble() &&
            value.abs() < 1e21) {
          out.write(value.toInt());
        } else {
          out.write(value);
        }
      case String():
        out.write(_quote(value));
      default:
        ok = false; // functions and Dart objects have no source form
    }
  }
}

// How tightly each form binds, loosest first — the levels of the grammar both
// parsers share.
const int _conditional = 0;
const int _unary = 8;
const int _postfix = 9;

/// Above everything: always parenthesized.
const int _parenthesized = 10;

const Map<String, int> _operators = {
  '||': 1,
  '??': 1,
  '&&': 2,
  '==': 3,
  '!=': 3,
  '===': 3,
  '!==': 3,
  '<': 4,
  '>': 4,
  '<=': 4,
  '>=': 4,
  '+': 5,
  '-': 5,
  '*': 6,
  '/': 6,
  '%': 6,
  '**': 7,
};

int _precedence(Expression expression) => switch (expression) {
  ConditionalExpression() => _conditional,
  BinaryExpression(:final operator) ||
  LogicalExpression(:final operator) => _operators[operator]!,
  UnaryExpression() => _unary,
  LiteralExpression(:final num value) when value.isNegative => _unary,
  _ => _postfix,
};

extension on Expression {
  bool get isNumber => switch (this) {
    LiteralExpression(value: num()) => true,
    _ => false,
  };
}

/// A double-quoted string literal with the escapes both parsers agree on.
String _quote(String value) {
  final buffer = StringBuffer('"');
  for (final char in value.split('')) {
    switch (char) {
      case '"':
        buffer.write(r'\"');
      case '\\':
        buffer.write(r'\\');
      case '\n':
        buffer.write(r'\n');
      case '\r':
        buffer.write(r'\r');
      case '\t':
        buffer.write(r'\t');
      default:
        buffer.write(char);
    }
  }
  buffer.write('"');
  return buffer.toString();
}

bool _isIdentifier(String name) {
  if (name.isEmpty) return false;
  bool identStart(int char) =>
      (char >= 97 && char <= 122) ||
      (char >= 65 && char <= 90) ||
      char == 95 ||
      char == 36;
  bool identPart(int char) => identStart(char) || (char >= 48 && char <= 57);
  if (!identStart(name.codeUnitAt(0))) return false;
  for (var i = 1; i < name.length; i++) {
    if (!identPart(name.codeUnitAt(i))) return false;
  }
  return true;
}
