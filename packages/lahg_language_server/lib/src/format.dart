/// The formatter: indentation and whitespace at the edges of lines.
library;

import 'package:lahg_compiler/lahg_compiler.dart';

/// [source] with every line indented by its nesting, no trailing whitespace,
/// at most one blank line in a row and a final newline.
///
/// Line breaks stay where the author put them. What is inside strings,
/// template literals and comments is not touched, and the result is compared
/// token by token with [source]: formatting never changes what a module does.
///
/// Throws a [ParseException] or [LexerException] when [source] is not valid —
/// there is no nesting to follow then.
String formatSource(String source, {int indent = 2}) {
  final eol = source.contains('\r\n') ? '\r\n' : '\n';
  final text = source.replaceAll('\r\n', '\n');
  final layout = _Layout(text)..run();
  final formatted = layout.write(' ' * indent);
  if (!_sameTokens(layout.tokens, _tokensOf(formatted).tokens)) {
    throw StateError('formatting would change the meaning of the source');
  }
  return formatted.replaceAll('\n', eol);
}

/// A token of a module, JSX text included — which the lexer cannot see.
class _Token {
  const _Token(this.type, this.value, this.start, this.end);

  /// `null` for JSX text.
  final TokenType? type;
  final String value;
  final int start;
  final int end;

  bool isPunct(String value) => type == TokenType.punct && this.value == value;

  bool get isText => type == null;
}

({List<_Token> tokens, Set<int> tags}) _tokensOf(String source) {
  final texts = <int, JsxTextNode>{};
  final tags = <int>{};
  for (final node in _jsxNodes(Parser(source).parseProgram())) {
    if (node is JsxTextNode) {
      texts[node.span!.start.offset] = node;
    } else if (node is! JsxExpressionContainerNode) {
      tags.add(node.span!.start.offset);
    }
  }
  final tokens = <_Token>[];
  final lexer = Lexer(source);
  final starts = texts.keys.toList()..sort();
  var next = 0;
  while (true) {
    // Text starts right after a `>` or `}`; the lexer must not enter it.
    while (next < starts.length && starts[next] < lexer.offset) {
      next++;
    }
    if (next < starts.length && starts[next] == lexer.offset) {
      final node = texts[starts[next++]]!;
      tokens.add(
        _Token(null, node.text, node.span!.start.offset, node.span!.end.offset),
      );
      lexer.seek(node.span!.end.offset);
      continue;
    }
    final token = lexer.next();
    if (token.type == TokenType.eof) break;
    tokens.add(_Token(token.type, token.value, token.start, token.end));
  }
  return (tokens: tokens, tags: tags);
}

bool _sameTokens(List<_Token> a, List<_Token> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i].type != b[i].type || a[i].value != b[i].value) return false;
  }
  return true;
}

/// An open bracket, tag or element.
class _Open {
  _Open(this.kind, this.outer, {this.control = false});

  final _Kind kind;

  /// Indent of the line it was opened on.
  final int outer;

  /// Whether it is the `(` of an `if`, `for` or `while`.
  final bool control;

  /// Indent of the line the current element or statement began on.
  int? item;

  int get inner => outer + 1;
}

enum _Kind { bracket, tag, children }

class _Layout {
  _Layout(this.source);

  final String source;
  late final List<_Token> tokens;
  late final List<String> _lines = source.split('\n');
  late final List<int> _starts;

  /// Indent of every line that gets one. Lines without are kept as they are.
  final Map<int, int> _indents = {};

  /// Lines that begin or end inside a string or comment: kept as they are.
  final Set<int> _keepStart = {};
  final Set<int> _keepEnd = {};

  /// Interior lines of a block comment, moved along with its first line.
  final Map<int, int> _follows = {};

  /// Lines inside JSX text, where a blank line is part of the text.
  final Set<int> _keepBlank = {};

  static const _continues = {
    '?', ':', '.', '?.', '&&', '||', '??', '+', '-', '*', '/', '%', '**', //
    '==', '===', '!=', '!==', '<', '>', '<=', '>=', '=', '=>',
  };

  void run() {
    var offset = 0;
    _starts = [
      for (final line in _lines) (offset += line.length + 1) - line.length - 1,
    ];
    final (:tokens, :tags) = _tokensOf(source);
    this.tokens = tokens;

    final stack = <_Open>[];
    _Token? before;
    var afterControl = false;
    var closing = false; // inside `</name>`
    for (var i = 0; i < tokens.length; i++) {
      final token = tokens[i];
      final next = i + 1 < tokens.length ? tokens[i + 1] : null;
      final top = stack.lastOrNull;
      final inside = top?.inner ?? 0;

      _comments(before?.end ?? 0, token.start, inside);

      if (token.isText) {
        _text(token, inside);
        before = token;
        continue;
      }

      final line = _lineOf(token.start);
      if (_firstOn(line, token.start)) {
        final int indent;
        if (_closes(token, next, top)) {
          indent = top!.outer;
        } else if (top?.kind != _Kind.children &&
            !closing &&
            before != null &&
            !tags.contains(token.start) &&
            _continuation(before, token, afterControl, top)) {
          indent = (top?.item ?? inside) + 1;
        } else if (tags.contains(token.start) &&
            top?.kind != _Kind.children &&
            before != null &&
            _continuation(before, null, afterControl, top)) {
          indent = (top?.item ?? inside) + 1;
        } else {
          indent = inside;
        }
        _indents[line] = indent;
      }
      final current = _indentOf(line);
      if (top != null) top.item ??= current;
      if (token.type == TokenType.template || token.type == TokenType.string) {
        _protect(token.start, token.end);
      }

      afterControl = false;
      if (closing) {
        if (token.isPunct('>')) closing = false;
      } else if (tags.contains(token.start)) {
        stack.add(_Open(_Kind.tag, current));
      } else if (top?.kind == _Kind.tag && token.isPunct('>')) {
        stack.removeLast();
        if (!before!.isPunct('/')) stack.add(_Open(_Kind.children, top!.outer));
      } else if (top?.kind == _Kind.children && token.isPunct('<')) {
        stack.removeLast();
        closing = true;
      } else if (token.type == TokenType.punct) {
        switch (token.value) {
          case '(' || '[' || '{':
            stack.add(
              _Open(
                _Kind.bracket,
                current,
                control:
                    token.value == '(' &&
                    before?.type == TokenType.identifier &&
                    const {'if', 'for', 'while'}.contains(before!.value),
              ),
            );
          case ')' || ']' || '}':
            afterControl = stack.removeLast().control;
          case ',' || ';':
            top?.item = null;
        }
      }
      before = token;
    }
    _comments(before?.end ?? 0, source.length, 0);
  }

  static bool _closes(_Token token, _Token? next, _Open? top) =>
      switch (top?.kind) {
        null => false,
        _Kind.bracket =>
          token.isPunct(')') || token.isPunct(']') || token.isPunct('}'),
        _Kind.tag =>
          token.isPunct('>') ||
              token.isPunct('/') && (next?.isPunct('>') ?? false),
        _Kind.children => token.isPunct('<') && (next?.isPunct('/') ?? false),
      };

  /// Whether a line starting with [token] goes on with what [before] began.
  bool _continuation(
    _Token before,
    _Token? token,
    bool afterControl,
    _Open? top,
  ) {
    if (top?.kind == _Kind.tag) return false;
    if (afterControl) return !(token?.isPunct('{') ?? false);
    if (before.type == TokenType.identifier && before.value == 'else') {
      return !(token?.isPunct('{') ?? false);
    }
    if (before.type == TokenType.punct && _continues.contains(before.value)) {
      // `<p>` or `/>` on the line before ends an element, not an operand.
      return before.value != '>';
    }
    return token != null &&
        token.type == TokenType.punct &&
        token.value != '<' &&
        token.value != '-' &&
        token.value != '+' &&
        _continues.contains(token.value);
  }

  void _text(_Token token, int indent) {
    final last = _lineOf(token.end);
    for (var line = _lineOf(token.start); line <= last; line++) {
      final first = _firstCharacter(line);
      if (first != null && first >= token.start && first < token.end) {
        _indents[line] = indent;
      }
      _keepBlank.add(line);
    }
    // A single line of text is kept to the letter, spaces at its end too.
    if (!source.substring(token.start, token.end).contains('\n')) {
      _keepEnd.add(last);
    }
  }

  /// Indents the comments in `[from, to)`, which holds no tokens.
  void _comments(int from, int to, int indent) {
    var at = from;
    while (at < to) {
      if (source.startsWith('//', at)) {
        final line = _lineOf(at);
        if (_firstOn(line, at)) _indents[line] = indent;
        at = source.indexOf('\n', at);
        if (at < 0) return;
      } else if (source.startsWith('/*', at)) {
        final close = source.indexOf('*/', at + 2);
        final end = close < 0 ? to : close + 2;
        final line = _lineOf(at);
        if (_firstOn(line, at)) _indents[line] = indent;
        for (var inner = line + 1; inner <= _lineOf(end); inner++) {
          _follows[inner] = line;
        }
        at = end;
      } else {
        at++;
      }
    }
  }

  void _protect(int start, int end) {
    for (var line = _lineOf(start); line < _lineOf(end); line++) {
      _keepEnd.add(line);
      _keepStart.add(line + 1);
    }
  }

  int _lineOf(int offset) {
    var low = 0, high = _starts.length - 1;
    while (low < high) {
      final middle = (low + high + 1) >> 1;
      if (_starts[middle] <= offset) {
        low = middle;
      } else {
        high = middle - 1;
      }
    }
    return low;
  }

  int? _firstCharacter(int line) {
    final text = _lines[line];
    final index = text.length - text.trimLeft().length;
    return index == text.length ? null : _starts[line] + index;
  }

  bool _firstOn(int line, int offset) =>
      !_keepStart.contains(line) &&
      !_follows.containsKey(line) &&
      _firstCharacter(line) == offset;

  int _indentOf(int line) {
    // A line that begins inside a literal belongs to the one it started on.
    while (line > 0 && !_indents.containsKey(line)) {
      line--;
    }
    return _indents[line] ?? 0;
  }

  String write(String unit) {
    final out = <String>[];
    for (var i = 0; i < _lines.length; i++) {
      var line = _lines[i];
      if (!_keepEnd.contains(i)) line = line.trimRight();
      if (!_keepStart.contains(i)) {
        if (_follows[i] case final first?) {
          final from = _width(_lines[first]);
          final to = unit.length * (_indents[first] ?? 0);
          final width =
              _width(line) + (_indents.containsKey(first) ? to - from : 0);
          line = line.isEmpty
              ? line
              : ' ' * (width < 0 ? 0 : width) + line.trimLeft();
        } else if (_indents[i] case final depth?) {
          line = unit * depth + line.trimLeft();
        }
        if (line.trim().isEmpty &&
            !_keepBlank.contains(i) &&
            !_keepEnd.contains(i)) {
          if (out.isEmpty || out.last.isEmpty) continue;
          line = '';
        }
      }
      out.add(line);
    }
    while (out.isNotEmpty && out.last.isEmpty) {
      out.removeLast();
    }
    return out.isEmpty ? '' : '${out.join('\n')}\n';
  }

  static int _width(String line) {
    var width = 0;
    for (final unit in line.codeUnits) {
      if (unit == 0x20) {
        width++;
      } else if (unit == 0x09) {
        width += 2;
      } else {
        break;
      }
    }
    return width;
  }
}

/// Every JSX node in [statements].
Iterable<JsxNode> _jsxNodes(List<Statement> statements) sync* {
  final pending = <Object?>[...statements];
  while (pending.isNotEmpty) {
    final node = pending.removeLast();
    if (node is JsxNode) yield node;
    switch (node) {
      case FunctionDeclaration(:final params, :final body):
        pending.addAll([for (final p in params) p.defaultValue, ...body]);
      case VariableDeclaration(:final pattern, :final initializer):
        pending
          ..add(initializer)
          ..addAll([
            for (final b in pattern ?? const <Binding>[]) b.defaultValue,
          ]);
      case ForStatement(
        :final init,
        :final condition,
        :final update,
        :final body,
      ):
        pending.addAll([init, condition, update, ...body]);
      case ForInOfStatement(:final iterable, :final body):
        pending.addAll([iterable, ...body]);
      case WhileStatement(:final condition, :final body):
      case DoWhileStatement(:final condition, :final body):
        pending.addAll([condition, ...body]);
      case TryStatement(:final body, :final catchBody, :final finallyBody):
        pending.addAll([...body, ...?catchBody, ...?finallyBody]);
      case BlockStatement(:final statements):
        pending.addAll(statements);
      case ReturnStatement(:final expression):
        pending.add(expression);
      case IfStatement(:final condition, :final thenBranch, :final elseBranch):
        pending.addAll([condition, ...thenBranch, ...?elseBranch]);
      case ExpressionStatement(:final expression):
      case ExportDefaultStatement(:final expression):
      case ThrowStatement(:final expression):
        pending.add(expression);
      case MemberExpression(:final object, :final property):
        pending.addAll([object, property]);
      case CallExpression(:final callee, :final arguments):
        pending.addAll([callee, ...arguments]);
      case AssignmentExpression(:final target, :final value):
        pending.addAll([target, value]);
      case UpdateExpression(:final target):
      case SpreadExpression(:final target):
        pending.add(target);
      case BinaryExpression(:final left, :final right):
      case LogicalExpression(:final left, :final right):
        pending.addAll([left, right]);
      case UnaryExpression(:final operand):
        pending.add(operand);
      case ConditionalExpression(
        :final condition,
        :final consequent,
        :final alternate,
      ):
        pending.addAll([condition, consequent, alternate]);
      case ObjectExpression(:final properties):
        pending.addAll(properties.values);
      case ComputedPropertyExpression(:final key, :final value):
        pending.addAll([key, value]);
      case ObjectWithSpreads(:final object, :final spreads):
        pending.addAll([object, ...spreads]);
      case ArrayExpression(:final elements):
        pending.addAll(elements);
      case ArrowFunctionExpression(:final params, :final body):
        pending.addAll([for (final p in params) p.defaultValue]);
        body is List<Statement> ? pending.addAll(body) : pending.add(body);
      case JsxExpression(:final element):
        pending.add(element);
      case JsxElementNode(:final attributes, :final children):
        for (final attribute in attributes) {
          pending.add(switch (attribute) {
            JsxNameAttribute(:final value) => value,
            JsxSpreadAttributeNode(:final expression) => expression,
          });
        }
        pending.addAll(children);
      case JsxFragmentNode(:final children):
        pending.addAll(children);
      case JsxExpressionContainerNode(:final expression):
        pending.add(expression);
      // Templates are left alone, so what they contain does not matter.
      default:
    }
  }
}
