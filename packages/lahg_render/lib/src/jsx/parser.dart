/// Recursive-descent parser for the JS/JSX subset understood by lahg_render.
///
/// The parser works on raw source offsets instead of a fully pre-lexed token
/// stream so that JSX text children (which may contain quotes, braces-free
/// prose, etc.) never have to pass through the JS lexer.
library;

import 'ast.dart';
import 'lexer.dart';

class ParseException implements Exception {
  ParseException(this.message, this.line, this.column);

  final String message;
  final int line;
  final int column;

  @override
  String toString() => 'Parse error at $line:$column: $message';
}

class Parser {
  Parser(this.source) : _lexer = Lexer(source);

  final String source;
  final Lexer _lexer;
  final List<Token> _buffer = <Token>[];
  int _lastEnd = 0;

  // -------------------------------------------------------------------------
  // Token helpers
  // -------------------------------------------------------------------------

  Token _peek([int lookahead = 0]) {
    while (_buffer.length <= lookahead) {
      _buffer.add(_lexer.next());
    }
    return _buffer[lookahead];
  }

  Token _advance() {
    final token = _peek(0);
    _buffer.removeAt(0);
    _lastEnd = token.end;
    return token;
  }

  void _seek(int offset) {
    _lexer.seek(offset);
    _buffer.clear();
  }

  bool get _atEof => _peek().type == TokenType.eof;

  bool _atPunct(String value) => _peek().isPunct(value);

  bool _atIdentifier(String value) => _peek().isIdentifier(value);

  Token _expectPunct(String value) {
    final token = _peek();
    if (!token.isPunct(value)) {
      throw ParseException('expected "$value", found "${token.value}"', token.line, token.column);
    }
    return _advance();
  }

  Token _expectIdentifier(String value) {
    final token = _peek();
    if (!token.isIdentifier(value)) {
      throw ParseException('expected "$value", found "${token.value}"', token.line, token.column);
    }
    return _advance();
  }

  Token _expect(TokenType type, String what) {
    final token = _peek();
    if (token.type != type) {
      throw ParseException('expected $what, found "${token.value}"', token.line, token.column);
    }
    return _advance();
  }

  bool _atEofOrPunct(String value) {
    final token = _peek();
    return token.type == TokenType.eof || token.isPunct(value);
  }

  // -------------------------------------------------------------------------
  // Entry points
  // -------------------------------------------------------------------------

  List<Statement> parseProgram() {
    final statements = <Statement>[];
    while (!_atEof) {
      if (_atPunct(';')) {
        _advance();
        continue;
      }
      statements.add(_parseStatement());
    }
    return statements;
  }

  Expression parseSingleExpression() {
    final expression = _parseExpression();
    if (!_atEof) {
      final token = _peek();
      throw ParseException('unexpected "${token.value}"', token.line, token.column);
    }
    return expression;
  }

  // -------------------------------------------------------------------------
  // Statements
  // -------------------------------------------------------------------------

  Statement _parseStatement() {
    final token = _peek();
    if (token.type == TokenType.identifier) {
      switch (token.value) {
        case 'import':
          return _parseImport();
        case 'export':
          return _parseExport();
        case 'function':
          return _parseFunctionDeclaration();
        case 'const':
        case 'let':
        case 'var':
          return _parseVariableDeclaration();
        case 'return':
          return _parseReturn();
        case 'if':
          return _parseIf();
        case 'throw':
          _advance();
          final expression = _parseExpression();
          _eatSemicolon();
          return ThrowStatement(expression);
      }
    }
    final expression = _parseExpression();
    _eatSemicolon();
    return ExpressionStatement(expression);
  }

  void _eatSemicolon() {
    if (_atPunct(';')) _advance();
  }

  Statement _parseImport() {
    _expectIdentifier('import');
    String? defaultName;
    final named = <String, String>{};
    String? source;

    final first = _peek();
    if (first.type == TokenType.string) {
      source = _advance().value;
    } else {
      if (first.type == TokenType.identifier && !first.isIdentifier('from')) {
        defaultName = _advance().value;
      }
      if (_atPunct(',')) {
        _advance();
        _parseNamedImports(named);
      } else if (_atPunct('{')) {
        _parseNamedImports(named);
      }
      _expectIdentifier('from');
      source = _expect(TokenType.string, 'module specifier').value;
    }
    _eatSemicolon();
    return ImportStatement(source: source, defaultName: defaultName, named: named);
  }

  void _parseNamedImports(Map<String, String> named) {
    _expectPunct('{');
    while (!_atPunct('}')) {
      final imported = _expect(TokenType.identifier, 'import name').value;
      var local = imported;
      if (_atIdentifier('as')) {
        _advance();
        local = _expect(TokenType.identifier, 'local name').value;
      }
      named[local] = imported;
      if (_atPunct(',')) _advance();
    }
    _expectPunct('}');
  }

  Statement _parseExport() {
    _expectIdentifier('export');
    // `export const route = '/x';` / `export function page() {}` — the
    // binding lands in the module scope like any other declaration (named
    // imports read the module scope); only `export default` picks the page
    // entry point.
    final token = _peek();
    if (token.type == TokenType.identifier) {
      switch (token.value) {
        case 'const':
        case 'let':
        case 'var':
          return _parseVariableDeclaration();
        case 'function':
          return _parseFunctionDeclaration();
      }
    }
    _expectIdentifier('default');
    final expression = _parseExpression();
    _eatSemicolon();
    return ExportDefaultStatement(expression);
  }

  Statement _parseFunctionDeclaration() {
    _expectIdentifier('function');
    final name = _expect(TokenType.identifier, 'function name').value;
    final params = _parseParams();
    final body = _parseBlock();
    return FunctionDeclaration(name: name, params: params, body: body);
  }

  List<Param> _parseParams() {
    _expectPunct('(');
    final params = <Param>[];
    var argIndex = 0;
    while (!_atPunct(')')) {
      if (_atPunct('...')) _advance();
      final token = _peek();
      if (token.type == TokenType.identifier) {
        params.add(Param(_advance().value, argIndex: argIndex));
        argIndex++;
      } else if (token.isPunct('{')) {
        // Destructured object pattern: { a, b: c, size = 'big' }
        final patternIndex = argIndex;
        argIndex++;
        _advance();
        while (!_atPunct('}')) {
          if (_atPunct('...')) {
            _advance();
            params.add(
              Param(
                _expect(TokenType.identifier, 'binding name').value,
                destructured: true,
                argIndex: patternIndex,
              ),
            );
          } else {
            final binding = _expect(TokenType.identifier, 'binding name');
            if (_atPunct(':')) {
              _advance();
              params.add(
                Param(
                  _expect(TokenType.identifier, 'binding name').value,
                  destructured: true,
                  argIndex: patternIndex,
                ),
              );
            } else {
              params.add(
                Param(binding.value, destructured: true, argIndex: patternIndex),
              );
            }
          }
          if (_atPunct(',')) _advance();
        }
        _expectPunct('}');
      } else if (token.isPunct('[')) {
        // Destructured array pattern: [a, b]
        final patternIndex = argIndex;
        argIndex++;
        _advance();
        while (!_atPunct(']')) {
          params.add(
            Param(
              _expect(TokenType.identifier, 'binding name').value,
              destructured: true,
              argIndex: patternIndex,
            ),
          );
          if (_atPunct(',')) _advance();
        }
        _expectPunct(']');
      } else {
        throw ParseException('unsupported parameter', token.line, token.column);
      }
      if (_atPunct('=')) {
        // Default value: parsed for validation, the binding is already known.
        _advance();
        _parseExpression();
      }
      if (_atPunct(',')) _advance();
    }
    _expectPunct(')');
    return params;
  }

  List<Statement> _parseBlock() {
    _expectPunct('{');
    final statements = <Statement>[];
    while (!_atPunct('}')) {
      if (_atEof) {
        final token = _peek();
        throw ParseException('unterminated block', token.line, token.column);
      }
      statements.add(_parseStatement());
    }
    _expectPunct('}');
    return statements;
  }

  Statement _parseVariableDeclaration() {
    _advance(); // const | let | var
    final name = _expect(TokenType.identifier, 'variable name').value;
    _expectPunct('=');
    final initializer = _parseExpression();
    _eatSemicolon();
    return VariableDeclaration(name: name, initializer: initializer);
  }

  Statement _parseReturn() {
    _expectIdentifier('return');
    Expression? expression;
    if (!_atEofOrPunct(';') && !_atPunct('}')) {
      expression = _parseExpression();
    }
    _eatSemicolon();
    return ReturnStatement(expression);
  }

  Statement _parseIf() {
    _expectIdentifier('if');
    _expectPunct('(');
    final condition = _parseExpression();
    _expectPunct(')');
    final thenBranch = <Statement>[_parseStatement()];
    List<Statement>? elseBranch;
    if (_atIdentifier('else')) {
      _advance();
      elseBranch = <Statement>[_parseStatement()];
    }
    return IfStatement(
      condition: condition,
      thenBranch: thenBranch,
      elseBranch: elseBranch,
    );
  }

  // -------------------------------------------------------------------------
  // Expressions
  // -------------------------------------------------------------------------

  Expression _parseExpression() => _parseAssignment();

  Expression _parseAssignment() {
    // Arrow functions are detected in primary position; plain assignment
    // targets are not supported in this subset.
    return _parseConditional();
  }

  Expression _parseConditional() {
    final condition = _parseBinary(0);
    if (_atPunct('?')) {
      _advance();
      final consequent = _parseExpression();
      _expectPunct(':');
      final alternate = _parseExpression();
      return ConditionalExpression(condition, consequent, alternate);
    }
    return condition;
  }

  static const _binaryLevels = <List<String>>[
    ['||', '??'],
    ['&&'],
    ['==', '!=', '===', '!=='],
    ['<', '>', '<=', '>='],
    ['+', '-'],
    ['*', '/', '%'],
  ];

  Expression _parseBinary(int level) {
    if (level >= _binaryLevels.length) return _parseUnary();
    var left = _parseBinary(level + 1);
    while (true) {
      final token = _peek();
      if (token.type != TokenType.punct ||
          !_binaryLevels[level].contains(token.value)) {
        break;
      }
      _advance();
      final right = _parseBinary(level + 1);
      if (token.value == '&&' || token.value == '||' || token.value == '??') {
        left = LogicalExpression(token.value, left, right);
      } else {
        left = BinaryExpression(token.value, left, right);
      }
    }
    return left;
  }

  Expression _parseUnary() {
    final token = _peek();
    if (token.isPunct('!') ||
        token.isPunct('-') ||
        token.isPunct('+')) {
      _advance();
      return UnaryExpression(token.value, _parseUnary());
    }
    if (token.isIdentifier('typeof')) {
      _advance();
      return UnaryExpression('typeof', _parseUnary());
    }
    return _parsePostfix();
  }

  Expression _parsePostfix() {
    var expression = _parsePrimary();
    while (true) {
      if (_atPunct('.')) {
        _advance();
        final name = _expect(TokenType.identifier, 'property name');
        expression = MemberExpression(
          expression,
          LiteralExpression(name.value),
        );
        continue;
      }
      if (_atPunct('[')) {
        _advance();
        final index = _parseExpression();
        _expectPunct(']');
        expression = MemberExpression(expression, index, computed: true);
        continue;
      }
      if (_atPunct('(')) {
        _advance();
        final arguments = <Expression>[];
        while (!_atPunct(')')) {
          if (_atPunct('...')) _advance();
          arguments.add(_parseExpression());
          if (_atPunct(',')) _advance();
        }
        _expectPunct(')');
        expression = CallExpression(expression, arguments);
        continue;
      }
      // Tagged template: css`color: red;`
      if (_peek().type == TokenType.template) {
        final template = _advance();
        expression = CallExpression(
          expression,
          [_parseTemplate(template.value)],
        );
        continue;
      }
      break;
    }
    return expression;
  }

  Expression _parsePrimary() {
    final token = _peek();

    if (token.type == TokenType.number) {
      _advance();
      final raw = token.value;
      final value = raw.contains('.')
          ? double.parse(raw)
          : int.tryParse(raw) ?? double.parse(raw);
      return LiteralExpression(value);
    }
    if (token.type == TokenType.string) {
      _advance();
      return LiteralExpression(token.value);
    }
    if (token.type == TokenType.template) {
      _advance();
      return _parseTemplate(token.value);
    }
    if (token.isPunct('(')) {
      if (_isArrowAhead()) return _parseParenArrow();
      _advance();
      final inner = _parseExpression();
      _expectPunct(')');
      return inner;
    }
    if (token.isPunct('[')) return _parseArrayLiteral();
    if (token.isPunct('{')) return _parseObjectLiteral();
    if (token.isPunct('<')) {
      final element = _parseJsxNode();
      return JsxExpression(element);
    }
    if (token.type == TokenType.identifier) {
      switch (token.value) {
        case 'true':
          _advance();
          return const LiteralExpression(true);
        case 'false':
          _advance();
          return const LiteralExpression(false);
        case 'null':
          _advance();
          return const LiteralExpression(null);
        case 'undefined':
          _advance();
          return const LiteralExpression(null);
      }
      if (_peek(1).isPunct('=>')) {
        return _parseArrowWithParams([Param(_advance().value)]);
      }
      _advance();
      return IdentifierExpression(token.value);
    }

    throw ParseException('unexpected "${token.value}"', token.line, token.column);
  }

  /// True when the token stream ahead looks like `(a, b) =>`.
  bool _isArrowAhead() {
    var depth = 0;
    var index = 0;
    while (true) {
      final token = _peek(index);
      if (token.type == TokenType.eof) return false;
      if (token.isPunct('(')) {
        depth++;
      } else if (token.isPunct(')')) {
        depth--;
        if (depth == 0) return _peek(index + 1).isPunct('=>');
      } else if (token.isPunct('{') || token.isPunct('[')) {
        // Not a parameter list (object/array literal).
        return false;
      }
      index++;
    }
  }

  Expression _parseParenArrow() {
    _expectPunct('(');
    final params = <Param>[];
    var argIndex = 0;
    while (!_atPunct(')')) {
      if (_atPunct('...')) _advance();
      final token = _expect(TokenType.identifier, 'parameter name');
      params.add(Param(token.value, argIndex: argIndex));
      argIndex++;
      if (_atPunct(',')) _advance();
    }
    _expectPunct(')');
    return _parseArrowWithParams(params);
  }

  Expression _parseArrowWithParams(List<Param> params) {
    _expectPunct('=>');
    if (_atPunct('{')) {
      final body = _parseBlock();
      return ArrowFunctionExpression(params, body, isExpressionBody: false);
    }
    final body = _parseExpression();
    return ArrowFunctionExpression(params, body, isExpressionBody: true);
  }

  Expression _parseArrayLiteral() {
    _expectPunct('[');
    final elements = <Expression>[];
    while (!_atPunct(']')) {
      if (_atPunct('...')) _advance();
      elements.add(_parseExpression());
      if (_atPunct(',')) _advance();
    }
    _expectPunct(']');
    return ArrayExpression(elements);
  }

  Expression _parseObjectLiteral() {
    _expectPunct('{');
    final properties = <String, Expression>{};
    final spreads = <Expression>[];
    while (!_atPunct('}')) {
      if (_atSpread()) {
        _advance();
        spreads.add(_parseExpression());
      } else {
        final keyToken = _peek();
        String key;
        if (keyToken.type == TokenType.identifier ||
            keyToken.type == TokenType.number) {
          key = _advance().value;
        } else if (keyToken.type == TokenType.string) {
          key = _advance().value;
        } else if (keyToken.isPunct('[')) {
          _advance();
          final computed = _parseExpression();
          _expectPunct(']');
          key = _computedKey(computed);
        } else {
          throw ParseException(
            'unsupported object key "${keyToken.value}"',
            keyToken.line,
            keyToken.column,
          );
        }
        _expectPunct(':');
        properties[key] = _parseExpression();
      }
      if (_atPunct(',')) _advance();
    }
    _expectPunct('}');
    final object = ObjectExpression(properties);
    return spreads.isEmpty ? object : ObjectWithSpreads(object, spreads);
  }

  bool _atSpread() => _atPunct('...');

  String _computedKey(Expression expression) {
    if (expression is LiteralExpression) return '${expression.value}';
    throw ParseException('computed key must be a literal', _peek().line, _peek().column);
  }

  Expression _parseTemplate(String raw) {
    final parts = <Object>[];
    final literal = StringBuffer();
    var index = 0;
    while (index < raw.length) {
      if (raw[index] == r'$' && index + 1 < raw.length && raw[index + 1] == '{') {
        final end = _findTemplateEnd(raw, index + 2);
        if (end < 0) {
          literal.write(raw.substring(index));
          break;
        }
        parts.add(literal.toString());
        literal.clear();
        final inner = raw.substring(index + 2, end);
        parts.add(Parser(inner).parseSingleExpression());
        index = end + 1;
        continue;
      }
      literal.write(raw[index]);
      index++;
    }
    parts.add(literal.toString());
    return TemplateExpression(parts);
  }

  int _findTemplateEnd(String raw, int start) {
    var depth = 0;
    var index = start;
    while (index < raw.length) {
      final char = raw[index];
      if (char == "'" || char == '"') {
        index = _skipString(raw, index);
        continue;
      }
      if (char == '{') depth++;
      if (char == '}') {
        if (depth == 0) return index;
        depth--;
      }
      index++;
    }
    return -1;
  }

  int _skipString(String raw, int index) {
    final quote = raw[index];
    index++;
    while (index < raw.length) {
      if (raw[index] == r'\') {
        index += 2;
        continue;
      }
      if (raw[index] == quote) return index + 1;
      index++;
    }
    return index;
  }

  // -------------------------------------------------------------------------
  // JSX
  // -------------------------------------------------------------------------

  JsxNode _parseJsxNode() {
    _expectPunct('<');
    if (_atPunct('>')) {
      _advance();
      return JsxFragmentNode(_parseJsxChildren('</>'));
    }

    final name = _readJsxName();
    final attributes = <JsxAttribute>[];
    var selfClosing = false;

    while (true) {
      final token = _peek();
      if (token.isPunct('/')) {
        _advance();
        _expectPunct('>');
        selfClosing = true;
        break;
      }
      if (token.isPunct('>')) {
        _advance();
        break;
      }
      if (token.isPunct('{')) {
        // Spread attribute: {...props}
        _advance();
        _expectPunct('...');
        final expression = _parseExpression();
        _expectPunct('}');
        attributes.add(JsxSpreadAttributeNode(expression));
        continue;
      }
      if (token.type == TokenType.identifier) {
        final attributeName = _readJsxAttributeName();
        Expression? value;
        if (_atPunct('=')) {
          _advance();
          value = _parseJsxAttributeValue();
        }
        attributes.add(JsxNameAttribute(attributeName, value));
        continue;
      }
      throw ParseException(
        'unexpected "${token.value}" in JSX tag <$name>',
        token.line,
        token.column,
      );
    }

    if (selfClosing) {
      return JsxElementNode(
        name: name,
        attributes: attributes,
        children: const [],
        selfClosing: true,
      );
    }

    return JsxElementNode(
      name: name,
      attributes: attributes,
      children: _parseJsxChildren('</$name>'),
    );
  }

  /// Reads a hyphen/colon tolerant JSX name (`div`, `my-widget`, `xlink:href`).
  String _readJsxName() {
    final token = _expect(TokenType.identifier, 'JSX tag name');
    final buffer = StringBuffer(token.value);
    while (true) {
      final separator = _peek();
      if (!separator.isPunct('-') && !separator.isPunct(':')) break;
      if (separator.start != _lastEnd) break;
      final next = _peek(1);
      if (next.type != TokenType.identifier && next.type != TokenType.number) {
        break;
      }
      _advance();
      buffer.write(separator.value);
      buffer.write(_advance().value);
    }
    return buffer.toString();
  }

  String _readJsxAttributeName() {
    final token = _advance();
    final buffer = StringBuffer(token.value);
    while (true) {
      final separator = _peek();
      if (!separator.isPunct('-') && !separator.isPunct(':')) break;
      if (separator.start != _lastEnd) break;
      final next = _peek(1);
      if (next.type != TokenType.identifier && next.type != TokenType.number) {
        break;
      }
      _advance();
      buffer.write(separator.value);
      buffer.write(_advance().value);
    }
    return buffer.toString();
  }

  Expression? _parseJsxAttributeValue() {
    final token = _peek();
    if (token.type == TokenType.string) {
      _advance();
      return LiteralExpression(token.value);
    }
    if (token.isPunct('{')) {
      _advance();
      if (_atPunct('}')) {
        _advance();
        return const LiteralExpression(null);
      }
      final expression = _parseExpression();
      _expectPunct('}');
      return expression;
    }
    if (token.isPunct('<')) {
      return JsxExpression(_parseJsxNode());
    }
    throw ParseException(
      'unsupported JSX attribute value "${token.value}"',
      token.line,
      token.column,
    );
  }

  /// Parses children up to (and including) the closing [closingTag] token
  /// sequence, e.g. `</div>`.
  ///
  /// JSX text is read straight from the source (never through the JS lexer)
  /// so prose containing quotes or braces-free punctuation is safe.
  List<JsxNode> _parseJsxChildren(String closingTag) {
    final children = <JsxNode>[];
    final closing = _closingTokens(closingTag);
    var offset = _lastEnd;

    while (true) {
      // Raw text region: everything until the next `<` or `{`.
      if (offset < source.length && source[offset] != '<' && source[offset] != '{') {
        var end = offset;
        while (end < source.length && source[end] != '<' && source[end] != '{') {
          end++;
        }
        final raw = source.substring(offset, end);
        _seek(end);
        offset = end;
        final text = _normalizeJsxText(raw);
        if (text.isNotEmpty) {
          children.add(JsxTextNode(text));
        }
        continue;
      }

      final token = _peek();
      if (token.type == TokenType.eof) {
        throw ParseException(
          'missing closing tag $closingTag',
          token.line,
          token.column,
        );
      }

      if (token.isPunct('<')) {
        if (_matchesClosing(closing)) {
          _consumeClosing(closing);
          return children;
        }
        if (_peek(1).isPunct('/')) {
          throw ParseException(
            'unexpected closing tag, expected $closingTag',
            token.line,
            token.column,
          );
        }
        children.add(_parseJsxNode());
        offset = _lastEnd;
        continue;
      }

      if (token.isPunct('{')) {
        _advance();
        if (_atPunct('}')) {
          _advance();
          children.add(const JsxExpressionContainerNode(null));
        } else if (_atPunct('...')) {
          _advance();
          final expression = _parseExpression();
          _expectPunct('}');
          children.add(JsxExpressionContainerNode(expression, spread: true));
        } else {
          final expression = _parseExpression();
          _expectPunct('}');
          children.add(JsxExpressionContainerNode(expression));
        }
        offset = _lastEnd;
        continue;
      }

      throw ParseException(
        'unexpected "${token.value}" in JSX children',
        token.line,
        token.column,
      );
    }
  }

  /// Applies the JSX text rules: multi-line text is trimmed and collapsed
  /// into single-spaced lines, single-line text is preserved verbatim.
  String _normalizeJsxText(String raw) {
    if (!raw.contains('\n')) return raw;
    final lines = raw.split('\n').map((line) => line.trim()).toList();
    while (lines.isNotEmpty && lines.first.isEmpty) {
      lines.removeAt(0);
    }
    while (lines.isNotEmpty && lines.last.isEmpty) {
      lines.removeLast();
    }
    return lines.join(' ');
  }

  List<String> _closingTokens(String closingTag) {
    // "</div>" -> ["<", "/", "div", ">"], "</>" -> ["<", "/", ">"]
    final inner = closingTag.substring(2, closingTag.length - 1);
    if (inner.isEmpty) return ['<', '/', '>'];
    return ['<', '/', ..._splitName(inner), '>'];
  }

  List<String> _splitName(String name) {
    // Names are identifier/`-`/`:` sequences; split on separators.
    final parts = <String>[];
    final buffer = StringBuffer();
    for (final char in name.split('')) {
      if (char == '-' || char == ':') {
        parts.add(buffer.toString());
        buffer.clear();
        parts.add(char);
      } else {
        buffer.write(char);
      }
    }
    parts.add(buffer.toString());
    return parts;
  }

  bool _matchesClosing(List<String> parts) {
    for (var i = 0; i < parts.length; i++) {
      final token = _peek(i);
      if (parts[i] == '<' || parts[i] == '>' || parts[i] == '/' ||
          parts[i] == '-' || parts[i] == ':') {
        if (!token.isPunct(parts[i])) return false;
      } else if (token.value != parts[i]) {
        return false;
      }
    }
    return true;
  }

  void _consumeClosing(List<String> parts) {
    for (var i = 0; i < parts.length; i++) {
      _advance();
    }
  }
}
