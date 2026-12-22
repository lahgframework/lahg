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

class _Printer {
  _Printer(this.rename);

  final Map<String, String> rename;
  final StringBuffer out = StringBuffer();
  bool ok = true;

  /// Writes [expression]; sets [ok] to `false` for anything the island subset
  /// cannot represent (the first failure short-circuits the whole print).
  void write(Expression expression) {
    if (!ok) return;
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
        write(object);
        if (optional) out.write('?.');
        if (computed) {
          out.write('[');
          write(property);
          out.write(']');
        } else {
          final key = property is LiteralExpression ? property.value : null;
          if (key is! String || !_isIdentifier(key)) {
            ok = false;
            return;
          }
          out.write('.$key');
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
          if (arguments[i] is SpreadExpression) {
            ok = false;
            return;
          }
          write(arguments[i]);
        }
        out.write(')');
      case BinaryExpression(:final operator, :final left, :final right):
        write(left);
        out.write(' $operator ');
        write(right);
      case LogicalExpression(:final operator, :final left, :final right):
        write(left);
        out.write(' $operator ');
        write(right);
      case UnaryExpression(:final operator, :final operand):
        out.write(operator);
        if (operator == 'typeof') out.write(' ');
        write(operand);
      case ConditionalExpression(
          :final condition,
          :final consequent,
          :final alternate,
        ):
        write(condition);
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
      // Not part of the island subset: assignments and updates are recognised
      // by the handler analysis before printing, arrow functions have no
      // browser-side equivalent, spreads only exist inside literals (handled
      // above) and JSX is markup, not an expression.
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
  bool identPart(int char) =>
      identStart(char) || (char >= 48 && char <= 57);
  if (!identStart(name.codeUnitAt(0))) return false;
  for (var i = 1; i < name.length; i++) {
    if (!identPart(name.codeUnitAt(i))) return false;
  }
  return true;
}
