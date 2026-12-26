/// The island engine: the pure, DOM-free half of the lahg client runtime.
///
/// `lahg_server` renders a stateful component into declarative attributes:
///
/// ```html
/// <div data-lahg-island="island-1" data-lahg-state='{"count":0}'>
///   <button data-lahg-on='{"click":["count"]}'
///           data-lahg-update='{"count":"count + 1"}'
///           data-lahg-bind="count">0</button>
///   <button data-lahg-rpc='{"click":{"action":"counter.sync","args":"{}"}}'>
///     Sync
///   </button>
/// </div>
/// ```
///
/// This library parses exactly those attributes and evaluates the
/// expressions inside them against the island state. It never touches a
/// DOM, so it runs — and is tested — anywhere; `bin/runtime.dart` is the
/// only file that knows elements exist.
///
/// The expression subset is the one `lahg_compiler`'s `printExpression`
/// emits: literals, identifiers (island state and `$event`), member access
/// and whitelisted method calls, the usual operators, ternaries, arrays,
/// objects and template literals. Anything else throws [IslandException],
/// which the runtime reports instead of silently doing nothing.
library;

import 'dart:convert';

/// A binding the browser runtime cannot evaluate (unknown identifier, method
/// outside the whitelist, syntax the subset does not cover).
class IslandException implements Exception {
  IslandException(this.message);

  final String message;

  @override
  String toString() => 'Island error: $message';
}

// ---------------------------------------------------------------------------
// Attribute contract
// ---------------------------------------------------------------------------

/// `data-lahg-state` → the island's live state map.
Map<String, Object?> islandState(String source) {
  final Object? decoded = _json(source, 'state');
  if (decoded is! Map) {
    throw IslandException('state is not an object: $source');
  }
  final out = <String, Object?>{};
  decoded.forEach((key, value) => out['$key'] = value);
  return out;
}

/// `data-lahg-update` → state key → expression to evaluate on update.
Map<String, String> islandUpdates(String source) {
  if (source.trim().isEmpty) return <String, String>{};
  final decoded = _json(source, 'update');
  if (decoded is! Map) {
    throw IslandException('update is not an object: $source');
  }
  final out = <String, String>{};
  decoded.forEach((key, value) => out['$key'] = '$value');
  return out;
}

/// The expressions of [updates] for [event], which changes the state keys
/// [keys]: `{"form": …, "blur form": …}` has one for `blur`, and one for every
/// other event.
Map<String, String> islandUpdatesOf(
  String event,
  Iterable<String> keys,
  Map<String, String> updates,
) => {for (final key in keys) key: ?(updates['$event $key'] ?? updates[key])};

/// `data-lahg-on` → DOM event name → the state keys that event updates.
Map<String, List<String>> islandEvents(String source) {
  if (source.trim().isEmpty) return <String, List<String>>{};
  final decoded = _json(source, 'on');
  if (decoded is! Map) {
    throw IslandException('on is not an object: $source');
  }
  final out = <String, List<String>>{};
  decoded.forEach((key, value) {
    out['$key'] = value is List
        ? <String>[for (final item in value) '$item']
        : <String>['$value'];
  });
  return out;
}

/// `data-lahg-attrs` → attribute name → expression producing its value.
Map<String, String> islandAttributes(String source) {
  if (source.trim().isEmpty) return <String, String>{};
  final decoded = _json(source, 'attrs');
  if (decoded is! Map) {
    throw IslandException('attrs is not an object: $source');
  }
  final out = <String, String>{};
  decoded.forEach((key, value) => out['$key'] = '$value');
  return out;
}

/// `data-lahg-rpc` → DOM event name → the action to call and the args
/// **source**, evaluated against island state when the event fires.
///
/// ```dart
/// islandRpc('{"click":{"action":"todos.toggle","args":"{id: 3}"}}');
/// // → {click: (action: todos.toggle, args: {id: 3})}
/// ```
Map<String, ({String action, String args})> islandRpc(String source) {
  if (source.trim().isEmpty) return <String, ({String action, String args})>{};
  final decoded = _json(source, 'rpc');
  if (decoded is! Map) {
    throw IslandException('rpc is not an object: $source');
  }
  final out = <String, ({String action, String args})>{};
  decoded.forEach((key, value) {
    if (value is! Map) {
      throw IslandException('rpc binding is not an object: $value');
    }
    final action = value['action'];
    if (action is! String || action.isEmpty) {
      throw IslandException('rpc binding needs an action name: $value');
    }
    out['$key'] = (action: action, args: '${value['args'] ?? '{}'}');
  });
  return out;
}

/// `data-lahg-rpc` → DOM event name → the state keys that receive the outcome
/// of the call: `data` the answer, `error` what went wrong (`null` after a
/// success), `busy` whether it is still running. Empty for a call without
/// them.
///
/// ```dart
/// islandRpcTargets('{"click":{"action":"notes.add","error":"problem"}}');
/// // → {click: {error: problem}}
/// ```
Map<String, Map<String, String>> islandRpcTargets(String source) {
  if (source.trim().isEmpty) return const {};
  final decoded = _json(source, 'rpc');
  if (decoded is! Map) {
    throw IslandException('rpc is not an object: $source');
  }
  return {
    for (final MapEntry(:key, :value) in decoded.entries)
      if (value is Map)
        '$key': {
          for (final target in const ['data', 'error', 'busy'])
            if (value[target] case final String name) target: name,
        },
  };
}

/// `data-lahg-query` → list of pending queries the browser must resolve
/// via ServiceStub.
///
/// ```dart
/// islandQueries('[{"service":"todos","method":"list","args":"{}","key":"query_todos_list","slot":"h0"}]');
/// ```
List<({String service, String method, String args, String key, String slot})>
islandQueries(String source) {
  if (source.trim().isEmpty) return [];
  final decoded = _json(source, 'query');
  if (decoded is! List) {
    throw IslandException('query is not an array: $source');
  }
  return decoded.map((item) {
    if (item is! Map) {
      throw IslandException('query entry is not an object: $item');
    }
    final service = item['service'];
    final method = item['method'];
    if (service is! String || service.isEmpty) {
      throw IslandException('query entry needs a service name: $item');
    }
    if (method is! String || method.isEmpty) {
      throw IslandException('query entry needs a method name: $item');
    }
    return (
      service: service,
      method: method,
      args: '${item['args'] ?? '{}'}',
      key: '${item['key'] ?? ''}',
      slot: '${item['slot'] ?? ''}',
    );
  }).toList();
}

Object? _json(String source, String what) {
  try {
    return jsonDecode(source);
  } on FormatException catch (error) {
    throw IslandException('invalid data-lahg-$what JSON: ${error.message}');
  }
}

// ---------------------------------------------------------------------------
// Updates and rendering helpers
// ---------------------------------------------------------------------------

/// Evaluates every expression in [updates] against [state] and writes the
/// results back, returning the keys that changed.
///
/// Expressions run in order, each seeing the writes of the previous ones —
/// the same order the setters ran in on the server.
Set<String> applyIslandUpdates(
  Map<String, String> updates,
  Map<String, Object?> state, {
  Object? event,
}) {
  final changed = <String>{};
  updates.forEach((key, source) {
    final value = evaluateIsland(source, state: state, event: event);
    state[key] = value;
    changed.add(key);
  });
  return changed;
}

/// Text a binding produces — what the server's `{expression}` rendered:
/// `null` and booleans are empty, numbers print without a trailing `.0`.
String islandText(Object? value) {
  if (value == null || value is bool) return '';
  return _stringify(value);
}

/// Value for a `data-lahg-attrs` expression: `true` renders as `''`
/// (a bare attribute), `false`/`null` drop it (see [islandDropsAttribute]).
String islandAttributeValue(Object? value) {
  if (value is bool) return '';
  return islandText(value);
}

/// Whether an attribute expression's value means "do not render this
/// attribute" — mirroring the server's `value == null || value == false`.
bool islandDropsAttribute(Object? value) => value == null || value == false;

/// `data-lahg-value` target value; `null` becomes `''` (an empty field,
/// never the string "null").
String islandInputValue(Object? value) =>
    value == null || value is bool ? '' : _stringify(value);

// ---------------------------------------------------------------------------
// Expression evaluation
// ---------------------------------------------------------------------------

/// Evaluates [source] — one island binding or update expression — against
/// the island [state], with [event] available as `$event`.
/// JavaScript-like truthiness used by island expression evaluation.
bool isIslandTruthy(Object? value) {
  if (value == null || value is bool) return value == true;
  if (value is num) return value != 0 && !value.isNaN;
  if (value is String) return value.isNotEmpty;
  return true;
}

Object? evaluateIsland(
  String source, {
  required Map<String, Object?> state,
  Object? event,
}) {
  final node = _parse(source);
  return _Evaluator(state, event).eval(node);
}

/// Parses [source] **without evaluating it** and returns the state
/// identifiers it reads (`$event` excluded — it is supplied per run, never
/// part of state).
///
/// Throws [IslandException] for syntax outside the subset — exactly what
/// [evaluateIsland] would raise — so callers can validate a binding before
/// it ever runs. Hydration uses this to check a payload's expressions
/// against the state it carries, with no side effects: an update like
/// `count + 1` is inspected, never executed.
Set<String> islandExpressionIdentifiers(String source) {
  final found = <String>{};
  final stack = <_Node>[_parse(source)];
  while (stack.isNotEmpty) {
    final node = stack.removeLast();
    if (node case _Ident(:final name)) {
      if (name != r'$event') found.add(name);
    }
    stack.addAll(_childrenOf(node));
  }
  return found;
}

/// Sub-expressions of [node] — every child that can read state.
List<_Node> _childrenOf(_Node node) => switch (node) {
  _Literal() => const <_Node>[],
  _Ident() => const <_Node>[],
  _Member(:final object, :final index) =>
    index == null ? <_Node>[object] : <_Node>[object, index],
  _Call(:final callee, :final arguments) => <_Node>[callee, ...arguments],
  _Binary(:final left, :final right) => <_Node>[left, right],
  _Unary(:final operand) => <_Node>[operand],
  _Conditional(:final condition, :final consequent, :final alternate) =>
    <_Node>[condition, consequent, alternate],
  _Array(:final elements) => elements,
  _ObjectLiteral(:final entries) => <_Node>[for (final e in entries) e.$2],
  _Template(:final parts) => <_Node>[
    for (final part in parts)
      if (part is _Node) part,
  ],
  _ComputedEntry(:final key, :final value) => <_Node>[key, value],
  _Spread(:final target) => <_Node>[target],
};

/// Thrown for anything outside the island subset.
Never _fail(String message) => throw IslandException(message);

// ---------------------------------------------------------------------------
// Tokens
// ---------------------------------------------------------------------------

enum _Kind { number, string, template, identifier, punct, end }

class _Token {
  const _Token(this.kind, this.text, [this.value]);

  final _Kind kind;
  final String text;
  final Object? value;
}

/// Multi-character operators, longest first (a `?` before `?.` would eat
/// the dot of an optional chain).
const List<String> _punctuation = <String>[
  '...',
  '===',
  '!==',
  '==',
  '!=',
  '<=',
  '>=',
  '&&',
  '||',
  '??',
  '?.',
  '+',
  '-',
  '*',
  '/',
  '%',
  '<',
  '>',
  '!',
  '?',
  ':',
  ',',
  '.',
  '(',
  ')',
  '[',
  ']',
  '{',
  '}',
];

List<_Token> _tokenize(String source) {
  final out = <_Token>[];
  var i = 0;
  while (i < source.length) {
    final char = source[i];
    if (_isSpace(char)) {
      i++;
      continue;
    }
    if (char == '"' || char == "'") {
      final end = _stringEnd(source, i);
      out.add(
        _Token(
          _Kind.string,
          source.substring(i, end),
          _unescape(source.substring(i + 1, end - 1)),
        ),
      );
      i = end;
      continue;
    }
    if (char == '`') {
      final end = _templateEnd(source, i);
      out.add(_Token(_Kind.template, source.substring(i + 1, end - 1)));
      i = end;
      continue;
    }
    if (_isDigit(char)) {
      final start = i;
      while (i < source.length &&
          (_isDigit(source[i]) ||
              source[i] == '.' ||
              source[i] == 'e' ||
              source[i] == 'E' ||
              ((source[i] == '+' || source[i] == '-') &&
                  i > start &&
                  (source[i - 1] == 'e' || source[i - 1] == 'E')))) {
        i++;
      }
      out.add(_Token(_Kind.number, source.substring(start, i)));
      continue;
    }
    if (_isIdentifierStart(char)) {
      final start = i;
      while (i < source.length && _isIdentifierPart(source[i])) {
        i++;
      }
      out.add(_Token(_Kind.identifier, source.substring(start, i)));
      continue;
    }

    final three = i + 3 <= source.length ? source.substring(i, i + 3) : '';
    final two = i + 2 <= source.length ? source.substring(i, i + 2) : '';
    if (_punctuation.contains(three)) {
      out.add(_Token(_Kind.punct, three));
      i += 3;
      continue;
    }
    if (_punctuation.contains(two)) {
      out.add(_Token(_Kind.punct, two));
      i += 2;
      continue;
    }
    if (_punctuation.contains(char)) {
      out.add(_Token(_Kind.punct, char));
      i++;
      continue;
    }
    _fail('unexpected character "$char" in expression "$source"');
  }
  out.add(const _Token(_Kind.end, ''));
  return out;
}

bool _isSpace(String char) =>
    char == ' ' || char == '\t' || char == '\n' || char == '\r';

bool _isDigit(String char) =>
    char.codeUnitAt(0) >= 48 && char.codeUnitAt(0) <= 57;

bool _isIdentifierStart(String char) {
  final code = char.codeUnitAt(0);
  return (code >= 97 && code <= 122) ||
      (code >= 65 && code <= 90) ||
      code == 95 ||
      code == 36;
}

bool _isIdentifierPart(String char) =>
    _isIdentifierStart(char) || _isDigit(char);

/// Index just past the closing quote of a string literal starting at [start].
int _stringEnd(String source, int start) {
  final quote = source[start];
  var i = start + 1;
  while (i < source.length) {
    final char = source[i];
    if (char == '\\') {
      i += 2;
      continue;
    }
    if (char == quote) return i + 1;
    i++;
  }
  _fail('unterminated string in expression');
}

/// Index just past the closing backtick of a template starting at [start].
int _templateEnd(String source, int start) {
  var i = start + 1;
  while (i < source.length) {
    final char = source[i];
    if (char == '\\') {
      i += 2;
      continue;
    }
    if (char == '`') return i + 1;
    i++;
  }
  _fail('unterminated template literal in expression');
}

String _unescape(String text) {
  final out = StringBuffer();
  var i = 0;
  while (i < text.length) {
    final char = text[i];
    if (char != '\\' || i + 1 >= text.length) {
      out.write(char);
      i++;
      continue;
    }
    final next = text[i + 1];
    switch (next) {
      case 'n':
        out.write('\n');
      case 'r':
        out.write('\r');
      case 't':
        out.write('\t');
      case 'b':
        out.write('\b');
      case 'f':
        out.write('\f');
      case 'u':
        if (text.length >= i + 6) {
          final hex = text.substring(i + 2, i + 6);
          final code = int.tryParse(hex, radix: 16);
          if (code != null) {
            out.writeCharCode(code);
            i += 6;
            continue;
          }
        }
        out.write('u');
      default:
        out.write(next);
    }
    i += 2;
  }
  return out.toString();
}

// ---------------------------------------------------------------------------
// Nodes
// ---------------------------------------------------------------------------

sealed class _Node {
  const _Node();
}

class _Literal extends _Node {
  const _Literal(this.value);

  final Object? value;
}

class _Ident extends _Node {
  const _Ident(this.name);

  final String name;
}

class _Member extends _Node {
  const _Member(this.object, {this.name, this.index, this.optional = false});

  final _Node object;
  final String? name;
  final _Node? index;
  final bool optional;
}

class _Call extends _Node {
  const _Call(this.callee, this.arguments, {this.optional = false});

  final _Node callee;
  final List<_Node> arguments;
  final bool optional;
}

class _Binary extends _Node {
  const _Binary(this.left, this.operator, this.right);

  final _Node left;
  final String operator;
  final _Node right;
}

class _Unary extends _Node {
  const _Unary(this.operator, this.operand);

  final String operator;
  final _Node operand;
}

class _Conditional extends _Node {
  const _Conditional(this.condition, this.consequent, this.alternate);

  final _Node condition;
  final _Node consequent;
  final _Node alternate;
}

class _Array extends _Node {
  const _Array(this.elements);

  final List<_Node> elements;
}

/// `[key]: value`, as the object it adds.
class _ComputedEntry extends _Node {
  const _ComputedEntry(this.key, this.value);

  final _Node key;
  final _Node value;
}

class _ObjectLiteral extends _Node {
  const _ObjectLiteral(this.entries);

  /// `key` is `null` for a spread (`...value`).
  final List<(String? key, _Node value)> entries;
}

class _Template extends _Node {
  const _Template(this.parts);

  /// `String` for literal text, `[_Node]` for `${...}` substitutions.
  final List<Object> parts;
}

class _Spread extends _Node {
  const _Spread(this.target);

  final _Node target;
}

// ---------------------------------------------------------------------------
// Parser
// ---------------------------------------------------------------------------

_Node _parse(String source) {
  if (source.trim().isEmpty) _fail('empty expression');
  final parser = _Parser(_tokenize(source), source);
  final node = parser.expression();
  parser.expectEnd();
  return node;
}

class _Parser {
  _Parser(this.tokens, this.source);

  final List<_Token> tokens;
  final String source;
  int pos = 0;

  _Token get current => tokens[pos];

  bool at(String text) => current.kind == _Kind.punct && current.text == text;

  void next() => pos++;

  void expect(String text) {
    if (!at(text)) {
      _fail('expected "$text" but found "${current.text}" in "$source"');
    }
    next();
  }

  void expectEnd() {
    if (current.kind != _Kind.end) {
      _fail('unexpected "${current.text}" in expression "$source"');
    }
  }

  String expectIdentifier() {
    if (current.kind != _Kind.identifier) {
      _fail('expected a name but found "${current.text}" in "$source"');
    }
    return tokens[pos++].text;
  }

  /// conditional → logical-or
  _Node expression() {
    final condition = _logicalOr();
    if (!at('?')) return condition;
    next();
    final consequent = expression();
    expect(':');
    final alternate = expression();
    return _Conditional(condition, consequent, alternate);
  }

  _Node _logicalOr() {
    var left = _logicalAnd();
    while (at('||') || at('??')) {
      final operator = tokens[pos++].text;
      left = _Binary(left, operator, _logicalAnd());
    }
    return left;
  }

  _Node _logicalAnd() {
    var left = _equality();
    while (at('&&')) {
      next();
      left = _Binary(left, '&&', _equality());
    }
    return left;
  }

  _Node _equality() {
    var left = _relational();
    while (at('==') || at('!=') || at('===') || at('!==')) {
      final operator = tokens[pos++].text;
      left = _Binary(left, operator, _relational());
    }
    return left;
  }

  _Node _relational() {
    var left = _additive();
    while (at('<') || at('>') || at('<=') || at('>=')) {
      final operator = tokens[pos++].text;
      left = _Binary(left, operator, _additive());
    }
    return left;
  }

  _Node _additive() {
    var left = _multiplicative();
    while (at('+') || at('-')) {
      final operator = tokens[pos++].text;
      left = _Binary(left, operator, _multiplicative());
    }
    return left;
  }

  _Node _multiplicative() {
    var left = _unary();
    while (at('*') || at('/') || at('%')) {
      final operator = tokens[pos++].text;
      left = _Binary(left, operator, _unary());
    }
    return left;
  }

  _Node _unary() {
    if (at('!') || at('-') || at('+')) {
      final operator = tokens[pos++].text;
      return _Unary(operator, _unary());
    }
    if (current.kind == _Kind.identifier && current.text == 'typeof') {
      next();
      return _Unary('typeof', _unary());
    }
    return _postfix();
  }

  _Node _postfix() {
    var node = _primary();
    while (true) {
      if (at('?.')) {
        next();
        if (at('(')) {
          node = _Call(node, _arguments(), optional: true);
          continue;
        }
        if (at('[')) {
          next();
          final index = expression();
          expect(']');
          node = _Member(node, index: index, optional: true);
          continue;
        }
        node = _Member(node, name: expectIdentifier(), optional: true);
        continue;
      }
      if (at('.')) {
        next();
        node = _Member(node, name: expectIdentifier());
        continue;
      }
      if (at('[')) {
        next();
        final index = expression();
        expect(']');
        node = _Member(node, index: index);
        continue;
      }
      if (at('(')) {
        node = _Call(node, _arguments());
        continue;
      }
      break;
    }
    return node;
  }

  List<_Node> _arguments() {
    expect('(');
    final args = <_Node>[];
    while (!at(')')) {
      if (at('...')) {
        next();
        args.add(_Spread(expression()));
      } else {
        args.add(expression());
      }
      if (at(',')) next();
    }
    expect(')');
    return args;
  }

  _Node _primary() {
    final token = current;
    switch (token.kind) {
      case _Kind.number:
        next();
        final value = num.tryParse(token.text);
        if (value == null) _fail('invalid number "${token.text}"');
        return _Literal(value);
      case _Kind.string:
        next();
        return _Literal(token.value);
      case _Kind.template:
        next();
        return _Template(_templateParts(token.text));
      case _Kind.identifier:
        next();
        switch (token.text) {
          case 'true':
            return const _Literal(true);
          case 'false':
            return const _Literal(false);
          case 'null':
            return const _Literal(null);
          case 'undefined':
            return const _Literal(null);
          default:
            return _Ident(token.text);
        }
      case _Kind.punct:
        if (token.text == '(') {
          next();
          final inner = expression();
          expect(')');
          return inner;
        }
        if (token.text == '[') {
          next();
          final elements = <_Node>[];
          while (!at(']')) {
            if (at('...')) {
              next();
              elements.add(_Spread(expression()));
            } else {
              elements.add(expression());
            }
            if (at(',')) next();
          }
          expect(']');
          return _Array(elements);
        }
        if (token.text == '{') {
          next();
          final entries = <(String?, _Node)>[];
          while (!at('}')) {
            if (at('...')) {
              next();
              entries.add((null, expression()));
            } else if (at('[')) {
              next();
              final key = expression();
              expect(']');
              expect(':');
              entries.add((null, _ComputedEntry(key, expression())));
            } else {
              final key = _objectKey();
              expect(':');
              entries.add((key, expression()));
            }
            if (at(',')) next();
          }
          expect('}');
          return _ObjectLiteral(entries);
        }
        break;
      case _Kind.end:
        break;
    }
    _fail('unexpected "${token.text}" in expression "$source"');
  }

  String _objectKey() {
    final token = current;
    if (token.kind == _Kind.identifier ||
        token.kind == _Kind.number ||
        token.kind == _Kind.string) {
      next();
      return '${token.value ?? token.text}';
    }
    _fail('expected an object key but found "${token.text}"');
  }

  /// Splits `text ${expr} more` into literal text and parsed expressions.
  List<Object> _templateParts(String text) {
    final parts = <Object>[];
    final buffer = StringBuffer();
    var i = 0;
    while (i < text.length) {
      final char = text[i];
      if (char == '\\' && i + 1 < text.length) {
        buffer.write(char);
        buffer.write(text[i + 1]);
        i += 2;
        continue;
      }
      if (char == r'$' && i + 1 < text.length && text[i + 1] == '{') {
        final close = _substitutionEnd(text, i + 1);
        if (buffer.isNotEmpty) {
          parts.add(buffer.toString());
          buffer.clear();
        }
        parts.add(_parse(text.substring(i + 2, close)));
        i = close + 1;
        continue;
      }
      buffer.write(char);
      i++;
    }
    if (buffer.isNotEmpty) parts.add(buffer.toString());
    return parts;
  }

  /// Index of the `}` closing the substitution that starts at [start]
  /// (the `{`), skipping nested braces and string literals.
  int _substitutionEnd(String text, int start) {
    var depth = 0;
    var i = start;
    while (i < text.length) {
      final char = text[i];
      if (char == '\\') {
        i += 2;
        continue;
      }
      if (char == '"' || char == "'" || char == '`') {
        i = _stringEnd(text, i);
        continue;
      }
      if (char == '{') {
        depth++;
      } else if (char == '}') {
        depth--;
        if (depth == 0) return i;
      }
      i++;
    }
    _fail('unterminated \${...} in template literal');
  }
}

// ---------------------------------------------------------------------------
// Evaluation
// ---------------------------------------------------------------------------

class _Evaluator {
  _Evaluator(this.state, this.event);

  final Map<String, Object?> state;
  final Object? event;

  Object? eval(_Node node) {
    switch (node) {
      case _Literal(:final value):
        return value;
      case _Ident(:final name):
        if (name == r'$event') return event;
        if (!state.containsKey(name)) {
          _fail('"$name" is not island state');
        }
        return state[name];
      case _Member(:final object, :final name, :final index, :final optional):
        final target = eval(object);
        // `a?.b` short-circuits: the property is not even read.
        if (optional && target == null) return null;
        return _member(target, index != null ? eval(index) : name);
      case _Call(:final callee, :final arguments, :final optional):
        if (callee is! _Member) {
          _fail('only method calls are available in the browser runtime');
        }
        final target = eval(callee.object);
        if (optional && target == null) return null;
        final name = callee.name ?? '${eval(callee.index!)}';
        return _invoke(target, name, [for (final arg in arguments) eval(arg)]);
      case _Binary(:final left, :final operator, :final right):
        final value = eval(left);
        // Short-circuit: the right side of `name && name.trim()` must not
        // even be evaluated when the left side already decides.
        return switch (operator) {
          '&&' => _truthy(value) ? eval(right) : value,
          '||' => _truthy(value) ? value : eval(right),
          '??' => value ?? eval(right),
          _ => _binary(operator, value, eval(right)),
        };
      case _Unary(:final operator, :final operand):
        return _unary(operator, eval(operand));
      case _Conditional(:final condition, :final consequent, :final alternate):
        return _truthy(eval(condition)) ? eval(consequent) : eval(alternate);
      case _Array(:final elements):
        final out = <Object?>[];
        for (final element in elements) {
          if (element is _Spread) {
            final spread = eval(element.target);
            if (spread is List) {
              out.addAll(spread);
            } else if (spread != null) {
              out.add(spread);
            }
          } else {
            out.add(eval(element));
          }
        }
        return out;
      case _ComputedEntry(:final key, :final value):
        return <String, Object?>{'${eval(key)}': eval(value)};
      case _ObjectLiteral(:final entries):
        final out = <String, Object?>{};
        for (final (key, value) in entries) {
          if (key == null) {
            final spread = eval(value);
            if (spread is Map) {
              spread.forEach((k, v) => out['$k'] = v);
            }
          } else {
            out[key] = eval(value);
          }
        }
        return out;
      case _Template(:final parts):
        final buffer = StringBuffer();
        for (final part in parts) {
          buffer.write(
            part is String
                ? _unescapeTemplate(part)
                : _stringify(eval(part as _Node)),
          );
        }
        return buffer.toString();
      case _Spread():
        _fail('...spread is only valid inside a literal');
    }
  }

  // -- members and methods --------------------------------------------------

  Object? _member(Object? object, Object? key) {
    if (object == null) return null;
    // Never let a binding reach into JavaScript internals: `constructor`,
    // `__proto__` and `prototype` have no meaning in the island subset.
    if (key is String && _blockedProperties.contains(key)) {
      _fail('"$key" is not available in the browser runtime');
    }
    if (object is Map) {
      final value = object[key];
      return value ?? object['$key'];
    }
    if (object is String) {
      if (key == 'length') return object.length;
      final index = _indexOf(key);
      if (index == null || index < 0) return null;
      return index < object.length ? object[index] : null;
    }
    if (object is List) {
      if (key == 'length') return object.length;
      final index = _indexOf(key);
      if (index == null || index < 0) return null;
      return index < object.length ? object[index] : null;
    }
    // Numbers, strings and booleans have no readable properties in the
    // subset — except `.value`, which unwraps a UICycle state cell
    // (`count.value` where the island state stores the raw value).
    if (key == 'value') return object;
    return null;
  }

  int? _indexOf(Object? key) {
    if (key is num) return key.toInt();
    return int.tryParse('$key');
  }

  Object? _invoke(Object? target, String name, List<Object?> args) {
    if (target is String) return _stringMethod(target, name, args);
    if (target is List) return _listMethod(target, name, args);
    if (target is num) return _numberMethod(target, name, args);
    _fail('"$name" is not available on ${_typeName(target)}');
  }

  Object? _stringMethod(String target, String name, List<Object?> args) {
    if (!_stringMethods.contains(name)) {
      _fail('String.$name is not available in the browser runtime');
    }
    Object? arg(int i, [Object? fallback]) =>
        i < args.length ? args[i] : fallback;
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
      case 'includes':
        return target.contains(_str(arg(0)));
      case 'startsWith':
        return target.startsWith(_str(arg(0)));
      case 'endsWith':
        return target.endsWith(_str(arg(0)));
      case 'indexOf':
        return target.indexOf(_str(arg(0)));
      case 'lastIndexOf':
        return target.lastIndexOf(_str(arg(0)));
      case 'slice':
        return _slice(target, arg(0), arg(1));
      case 'substring':
        final start = _clamp(_int(arg(0), 0), 0, target.length);
        final end = _clamp(
          _int(arg(1, target.length), target.length),
          0,
          target.length,
        );
        return start <= end
            ? target.substring(start, end)
            : target.substring(end, start);
      case 'split':
        return target.split(_str(arg(0)));
      case 'replace':
        return target.replaceFirst(_str(arg(0)), _str(arg(1)));
      case 'replaceAll':
        return target.replaceAll(_str(arg(0)), _str(arg(1)));
      case 'repeat':
        final count = _int(arg(0), 0);
        final buffer = StringBuffer();
        for (var i = 0; i < count && i < 10000; i++) {
          buffer.write(target);
        }
        return buffer.toString();
      case 'padStart':
        return target.padLeft(_int(arg(0), 0), _str(arg(1, ' ')));
      case 'padEnd':
        return target.padRight(_int(arg(0), 0), _str(arg(1, ' ')));
      case 'charAt':
        final index = _int(arg(0), 0);
        return index >= 0 && index < target.length ? target[index] : '';
      case 'charCodeAt':
        final index = _int(arg(0), 0);
        return index >= 0 && index < target.length
            ? target.codeUnitAt(index)
            : double.nan;
      case 'at':
        var index = _int(arg(0), 0);
        if (index < 0) index += target.length;
        return index >= 0 && index < target.length ? target[index] : null;
      case 'toString':
        return target;
    }
    _fail('String.$name is not available in the browser runtime');
  }

  Object? _listMethod(List<Object?> target, String name, List<Object?> args) {
    if (!_listMethods.contains(name)) {
      _fail('Array.$name is not available in the browser runtime');
    }
    Object? arg(int i, [Object? fallback]) =>
        i < args.length ? args[i] : fallback;
    switch (name) {
      case 'includes':
        return target.contains(arg(0));
      case 'indexOf':
        return target.indexOf(arg(0));
      case 'slice':
        return _slice(target, arg(0), arg(1));
      case 'join':
        return target
            .map((item) => item == null ? '' : _stringify(item))
            .join(_str(arg(0, ',')));
      case 'concat':
        final out = List<Object?>.from(target);
        for (final value in args) {
          if (value is List) {
            out.addAll(value);
          } else {
            out.add(value);
          }
        }
        return out;
      case 'reverse':
        return target.reversed.toList();
      case 'at':
        var index = _int(arg(0), 0);
        if (index < 0) index += target.length;
        return index >= 0 && index < target.length ? target[index] : null;
      case 'toString':
        return target
            .map((item) => item == null ? 'null' : _stringify(item))
            .join(', ');
    }
    _fail('Array.$name is not available in the browser runtime');
  }

  Object? _numberMethod(num target, String name, List<Object?> args) {
    if (!_numberMethods.contains(name)) {
      _fail('Number.$name is not available in the browser runtime');
    }
    switch (name) {
      case 'toFixed':
        final digits = args.isNotEmpty && args.first is num
            ? (args.first as num).toInt()
            : 0;
        return target.toStringAsFixed(_clamp(digits, 0, 20));
      case 'toPrecision':
        final digits = args.isNotEmpty && args.first is num
            ? (args.first as num).toInt()
            : 0;
        return target.toStringAsPrecision(_clamp(digits, 1, 21));
      case 'toString':
        return _stringify(target);
    }
    _fail('Number.$name is not available in the browser runtime');
  }

  Object? _slice(Object target, Object? from, Object? to) {
    final int length;
    if (target is String) {
      length = target.length;
    } else if (target is List) {
      length = target.length;
    } else {
      _fail('"${_typeName(target)}" has no slice()');
    }
    var start = _int(from, 0);
    var end = _int(to, length);
    if (start < 0) start += length;
    if (end < 0) end += length;
    start = _clamp(start, 0, length);
    end = _clamp(end, 0, length);
    if (start > end) return target is String ? '' : <Object?>[];
    return target is String
        ? target.substring(start, end)
        : (target as List).sublist(start, end);
  }

  // -- operators ------------------------------------------------------------

  Object? _binary(String operator, Object? left, Object? right) {
    switch (operator) {
      case '+':
        if (left is String || right is String) {
          return '${_stringify(left)}${_stringify(right)}';
        }
        if (left is List && right is List) {
          return <Object?>[...left, ...right];
        }
        return _num(left) + _num(right);
      case '-':
        return _num(left) - _num(right);
      case '*':
        return _num(left) * _num(right);
      case '/':
        return _num(left) / _num(right);
      case '%':
        // JavaScript's `%` keeps the sign of the left side; Dart's does not.
        return _num(left).remainder(_num(right));
      case '==':
        return _looseEquals(left, right);
      case '!=':
        return !_looseEquals(left, right);
      case '===':
        return _strictEquals(left, right);
      case '!==':
        return !_strictEquals(left, right);
      case '<':
        return _compare(left, right) < 0;
      case '>':
        return _compare(left, right) > 0;
      case '<=':
        return _compare(left, right) <= 0;
      case '>=':
        return _compare(left, right) >= 0;
    }
    _fail('unsupported operator "$operator"');
  }

  Object? _unary(String operator, Object? operand) {
    switch (operator) {
      case '!':
        return !_truthy(operand);
      case '-':
        return -_num(operand);
      case '+':
        return _num(operand);
      case 'typeof':
        return switch (operand) {
          null => 'undefined',
          bool => 'boolean',
          num => 'number',
          String => 'string',
          List || Map => 'object',
          _ => 'object',
        };
    }
    _fail('unsupported operator "$operator"');
  }

  bool _truthy(Object? value) {
    if (value == null || value is bool) return value == true;
    if (value is num) return value != 0 && !value.isNaN;
    if (value is String) return value.isNotEmpty;
    return true;
  }

  bool _looseEquals(Object? left, Object? right) {
    if (left is num && right is num) {
      return left.toDouble() == right.toDouble();
    }
    if (left is List && right is List) {
      if (left.length != right.length) return false;
      for (var i = 0; i < left.length; i++) {
        if (!_looseEquals(left[i], right[i])) return false;
      }
      return true;
    }
    if (left is Map && right is Map) {
      if (left.length != right.length) return false;
      for (final key in left.keys) {
        if (!right.containsKey(key) || !_looseEquals(left[key], right[key])) {
          return false;
        }
      }
      return true;
    }
    // `null == undefined` — both arrive here as null.
    if (left == null || right == null) return left == right;
    return left == right;
  }

  bool _strictEquals(Object? left, Object? right) {
    if (left is num && right is num) {
      return left.toDouble() == right.toDouble();
    }
    if (left == null || right == null) return left == null && right == null;
    if (left is String || left is bool) return left == right;
    return identical(left, right);
  }

  int _compare(Object? left, Object? right) {
    if (left is String && right is String) return left.compareTo(right);
    final a = _num(left);
    final b = _num(right);
    return a.compareTo(b);
  }
}

// ---------------------------------------------------------------------------
// Whitelists and conversions
// ---------------------------------------------------------------------------

/// Methods the browser runtime may call. Everything else (free functions,
/// `eval`, anything invented) stays on the server.
const Set<String> _stringMethods = <String>{
  'toUpperCase',
  'toLowerCase',
  'trim',
  'trimStart',
  'trimEnd',
  'includes',
  'startsWith',
  'endsWith',
  'indexOf',
  'lastIndexOf',
  'slice',
  'substring',
  'split',
  'replace',
  'replaceAll',
  'repeat',
  'padStart',
  'padEnd',
  'charAt',
  'charCodeAt',
  'at',
  'toString',
};

const Set<String> _listMethods = <String>{
  'includes',
  'indexOf',
  'slice',
  'join',
  'concat',
  'reverse',
  'at',
  'toString',
};

const Set<String> _numberMethods = <String>{
  'toFixed',
  'toPrecision',
  'toString',
};

/// Properties no binding may read — they would expose the host JavaScript
/// object model instead of island state.
const Set<String> _blockedProperties = <String>{
  'constructor',
  'prototype',
  '__proto__',
};

String _typeName(Object? value) => switch (value) {
  null => 'undefined',
  bool => 'boolean',
  num => 'number',
  String => 'string',
  List => 'Array',
  Map => 'object',
  _ => 'object',
};

double _num(Object? value) {
  if (value is num) return value.toDouble();
  if (value is bool) return value ? 1 : 0;
  final parsed = double.tryParse('$value');
  if (parsed == null) _fail('"$value" is not a number');
  return parsed;
}

int _int(Object? value, int fallback) {
  if (value is num) return value.toInt();
  final parsed = int.tryParse('$value') ?? double.tryParse('$value')?.toInt();
  return parsed ?? fallback;
}

int _clamp(int value, int low, int high) =>
    value < low ? low : (value > high ? high : value);

String _str(Object? value, [String fallback = '']) =>
    value == null ? fallback : _stringify(value);

/// JavaScript-flavoured stringification: integral numbers lose the `.0`,
/// `null` prints as `null`.
String _stringify(Object? value) {
  if (value == null) return 'null';
  if (value is String) return value;
  if (value is bool) return value ? 'true' : 'false';
  if (value is num) {
    if (value is double && value.isNaN) return 'NaN';
    if (value == value.roundToDouble() && value.abs() < 1e21) {
      return value.toInt().toString();
    }
    return '$value';
  }
  if (value is List) {
    return value
        .map((item) => item == null ? 'null' : _stringify(item))
        .join(',');
  }
  if (value is Map) {
    final parts = <String>[];
    value.forEach((key, entry) {
      parts.add(
        '${_stringify(key)}: ${entry == null ? 'null' : _stringify(entry)}',
      );
    });
    return '{${parts.join(', ')}}';
  }
  return '$value';
}

/// Template-literal text: only the escapes `printExpression` writes.
String _unescapeTemplate(String text) {
  if (!text.contains(r'\')) return text;
  final out = StringBuffer();
  var i = 0;
  while (i < text.length) {
    final char = text[i];
    if (char == '\\' && i + 1 < text.length) {
      out.write(text[i + 1]);
      i += 2;
      continue;
    }
    out.write(char);
    i++;
  }
  return out.toString();
}
