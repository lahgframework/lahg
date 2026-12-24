/// Recursive-descent parser for the JS/JSX subset understood by lahg_compiler.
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
      throw ParseException(
        'expected "$value", found "${token.value}"',
        token.line,
        token.column,
      );
    }
    return _advance();
  }

  Token _expectIdentifier(String value) {
    final token = _peek();
    if (!token.isIdentifier(value)) {
      throw ParseException(
        'expected "$value", found "${token.value}"',
        token.line,
        token.column,
      );
    }
    return _advance();
  }

  Token _expect(TokenType type, String what) {
    final token = _peek();
    if (token.type != type) {
      throw ParseException(
        'expected $what, found "${token.value}"',
        token.line,
        token.column,
      );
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
      throw ParseException(
        'unexpected "${token.value}"',
        token.line,
        token.column,
      );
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
        case 'for':
          return _parseFor();
        case 'while':
          return _parseWhile();
        case 'do':
          return _parseDoWhile();
        case 'break':
          _advance();
          if (_peek().type == TokenType.identifier) _advance(); // label
          _eatSemicolon();
          return const BreakStatement();
        case 'continue':
          _advance();
          if (_peek().type == TokenType.identifier) _advance(); // label
          _eatSemicolon();
          return const ContinueStatement();
        case 'try':
          return _parseTry();
        case 'throw':
          _advance();
          final expression = _parseExpression();
          _eatSemicolon();
          return ThrowStatement(expression);
      }
    }
    if (token.isPunct('{')) {
      return BlockStatement(_parseBlock());
    }
    final expression = _parseExpression();
    _eatSemicolon();
    return ExpressionStatement(expression);
  }

  // -------------------------------------------------------------------------
  // Loops and try
  // -------------------------------------------------------------------------

  Statement _parseFor() {
    _expectIdentifier('for');
    _expectPunct('(');

    // `for (const x of list)` / `for (const x in obj)` — decided before the
    // C-style form, because both start with a declaration.
    final ahead = _peek();
    final isDeclaration =
        ahead.isIdentifier('const') ||
        ahead.isIdentifier('let') ||
        ahead.isIdentifier('var');
    if (isDeclaration || ahead.type == TokenType.identifier) {
      final saved = _peek().start;
      final kind = _tryParseForInOf(isDeclaration);
      if (kind != null) return kind;
      _seek(saved); // not for-of/for-in: rewind into the C-style form
    }

    Statement? init;
    if (!_atPunct(';')) {
      if (isDeclaration) {
        init = _parseVariableDeclaration(requireSemicolon: false);
      } else {
        final expression = _parseExpression();
        init = ExpressionStatement(expression);
      }
    }
    _expectPunct(';');
    Expression? condition;
    if (!_atPunct(';')) condition = _parseExpression();
    _expectPunct(';');
    Expression? update;
    if (!_atPunct(')')) update = _parseExpression();
    _expectPunct(')');
    final body = <Statement>[_parseStatement()];
    return ForStatement(
      init: init,
      condition: condition,
      update: update,
      body: body,
    );
  }

  /// Parses `const x of list` / `const x in obj` from the current position,
  /// or returns `null` (leaving the stream untouched) when it is not one.
  ForInOfStatement? _tryParseForInOf(bool isDeclaration) {
    final start = _peek().start;
    if (isDeclaration) {
      _advance(); // const | let | var
    }
    final nameToken = _peek();
    if (nameToken.type != TokenType.identifier) {
      _seek(start);
      return null;
    }
    _advance();
    final after = _peek();
    if (!after.isIdentifier('of') && !after.isIdentifier('in')) {
      _seek(start);
      return null;
    }
    final kind = _advance().value;
    final iterable = _parseExpression();
    _expectPunct(')');
    final body = <Statement>[_parseStatement()];
    return ForInOfStatement(
      kind: kind,
      name: nameToken.value,
      iterable: iterable,
      body: body,
      declaration: isDeclaration,
    );
  }

  Statement _parseWhile() {
    _expectIdentifier('while');
    _expectPunct('(');
    final condition = _parseExpression();
    _expectPunct(')');
    final body = <Statement>[_parseStatement()];
    return WhileStatement(condition: condition, body: body);
  }

  Statement _parseDoWhile() {
    _expectIdentifier('do');
    final body = <Statement>[_parseStatement()];
    _expectIdentifier('while');
    _expectPunct('(');
    final condition = _parseExpression();
    _expectPunct(')');
    _eatSemicolon();
    return DoWhileStatement(body: body, condition: condition);
  }

  Statement _parseTry() {
    _expectIdentifier('try');
    final body = _parseBlock();
    String? catchParam;
    List<Statement>? catchBody;
    List<Statement>? finallyBody;

    if (_atIdentifier('catch')) {
      _advance();
      if (_atPunct('(')) {
        _advance();
        catchParam = _expect(TokenType.identifier, 'catch binding').value;
        _expectPunct(')');
      }
      catchBody = _parseBlock();
    }
    if (_atIdentifier('finally')) {
      _advance();
      finallyBody = _parseBlock();
    }
    if (catchBody == null && finallyBody == null) {
      final token = _peek();
      throw ParseException(
        'try needs a catch or finally block',
        token.line,
        token.column,
      );
    }
    return TryStatement(
      body: body,
      catchParam: catchParam,
      catchBody: catchBody,
      finallyBody: finallyBody,
    );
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
    return ImportStatement(
      source: source,
      defaultName: defaultName,
      named: named,
    );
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
    var sawRest = false;
    while (!_atPunct(')')) {
      if (sawRest) {
        final token = _peek();
        throw ParseException(
          'rest parameter must be the last parameter',
          token.line,
          token.column,
        );
      }
      var rest = false;
      if (_atPunct('...')) {
        _advance();
        rest = true;
      }
      final token = _peek();
      final addedFrom = params.length;
      if (token.type == TokenType.identifier) {
        params.add(Param(_advance().value, argIndex: argIndex, rest: rest));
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
                Param(
                  binding.value,
                  destructured: true,
                  argIndex: patternIndex,
                ),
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
      sawRest = rest;
      if (_atPunct('=')) {
        // Default value: applies when the argument (or the key) is missing.
        _advance();
        final defaultValue = _parseExpression();
        for (var i = addedFrom; i < params.length; i++) {
          final existing = params[i];
          params[i] = Param(
            existing.name,
            destructured: existing.destructured,
            argIndex: existing.argIndex,
            rest: existing.rest,
            defaultValue: defaultValue,
          );
        }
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

  Statement _parseVariableDeclaration({bool requireSemicolon = true}) {
    _advance(); // const | let | var
    String? name;
    List<Binding>? pattern;
    if (_atPunct('[')) {
      pattern = _parseArrayPattern();
    } else if (_atPunct('{')) {
      pattern = _parseObjectPattern();
    } else {
      name = _expect(TokenType.identifier, 'variable name').value;
    }
    _expectPunct('=');
    final initializer = _parseExpression();
    if (requireSemicolon) _eatSemicolon();
    return VariableDeclaration(
      name: name,
      pattern: pattern,
      initializer: initializer,
    );
  }

  /// `const [a, b = 1] = pair` — flat array patterns; holes are skipped.
  List<Binding> _parseArrayPattern() {
    _expectPunct('[');
    final bindings = <Binding>[];
    var index = 0;
    while (!_atPunct(']')) {
      if (_atPunct(',')) {
        _advance(); // hole: `[a, , b]`
        index++;
        continue;
      }
      final token = _expect(TokenType.identifier, 'binding name');
      Expression? defaultValue;
      if (_atPunct('=')) {
        _advance();
        defaultValue = _parseExpression();
      }
      bindings.add(
        Binding(token.value, index: index, defaultValue: defaultValue),
      );
      index++;
      if (_atPunct(',')) _advance();
    }
    _expectPunct(']');
    return bindings;
  }

  /// `const {x, y: z = 1} = obj` — flat object patterns.
  List<Binding> _parseObjectPattern() {
    _expectPunct('{');
    final bindings = <Binding>[];
    while (!_atPunct('}')) {
      if (_atPunct('...')) {
        final token = _peek();
        throw ParseException(
          'rest patterns are not supported in destructuring',
          token.line,
          token.column,
        );
      }
      final keyToken = _peek();
      String key;
      if (keyToken.type == TokenType.identifier ||
          keyToken.type == TokenType.number) {
        key = _advance().value;
      } else if (keyToken.type == TokenType.string) {
        key = _advance().value;
      } else {
        throw ParseException(
          'unsupported pattern key "${keyToken.value}"',
          keyToken.line,
          keyToken.column,
        );
      }
      var name = key;
      if (_atPunct(':')) {
        _advance();
        name = _expect(TokenType.identifier, 'binding name').value;
      }
      Expression? defaultValue;
      if (_atPunct('=')) {
        _advance();
        defaultValue = _parseExpression();
      }
      bindings.add(Binding(name, key: key, defaultValue: defaultValue));
      if (_atPunct(',')) _advance();
    }
    _expectPunct('}');
    return bindings;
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

  static const Set<String> _assignmentOperators = <String>{
    '=',
    '+=',
    '-=',
    '*=',
    '/=',
    '%=',
    '&&=',
    '||=',
    '??=',
  };

  Expression _parseAssignment() {
    // Arrow functions are detected in primary position; assignment targets
    // are identifiers and member expressions (`x = 1`, `obj.count += 1`).
    final target = _parseConditional();
    final token = _peek();
    if (token.type == TokenType.punct &&
        _assignmentOperators.contains(token.value)) {
      _advance();
      if (target is! IdentifierExpression && target is! MemberExpression) {
        throw ParseException(
          'invalid assignment target "${token.value}"',
          token.line,
          token.column,
        );
      }
      final value = _parseAssignment(); // assignments are right-associative
      return AssignmentExpression(target, token.value, value);
    }
    return target;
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
    if (token.isPunct('!') || token.isPunct('-') || token.isPunct('+')) {
      _advance();
      return UnaryExpression(token.value, _parseUnary());
    }
    if (token.isPunct('++') || token.isPunct('--')) {
      _advance();
      final operand = _parsePostfix();
      if (operand is! IdentifierExpression && operand is! MemberExpression) {
        throw ParseException(
          'invalid ${token.value} target',
          token.line,
          token.column,
        );
      }
      return UpdateExpression(operand, token.value, prefix: true);
    }
    if (token.isIdentifier('typeof')) {
      _advance();
      return UnaryExpression('typeof', _parseUnary());
    }
    return _parsePostfix();
  }

  /// `(...)` argument list of a call — `optional` marks `a?.b()`, which the
  /// evaluator turns into `null` instead of a call when the target is null.
  Expression _parseCallArguments(Expression callee, {bool optional = false}) {
    _expectPunct('(');
    final arguments = <Expression>[];
    while (!_atPunct(')')) {
      if (_atPunct('...')) {
        _advance();
        arguments.add(SpreadExpression(_parseExpression()));
      } else {
        arguments.add(_parseExpression());
      }
      if (_atPunct(',')) _advance();
    }
    _expectPunct(')');
    return CallExpression(callee, arguments, optional: optional);
  }

  Expression _parsePostfix() {
    var expression = _parsePrimary();
    while (true) {
      if (_atPunct('++') || _atPunct('--')) {
        final token = _advance();
        if (expression is! IdentifierExpression &&
            expression is! MemberExpression) {
          throw ParseException(
            'invalid ${token.value} target',
            token.line,
            token.column,
          );
        }
        // Postfix binds tighter than any further member/call access.
        return UpdateExpression(expression, token.value);
      }
      if (_atPunct('.') || _atPunct('?.')) {
        final optional = _atPunct('?.');
        _advance();
        if (optional && _atPunct('(')) {
          expression = _parseCallArguments(expression, optional: true);
          continue;
        }
        if (optional && _atPunct('[')) {
          _advance();
          final index = _parseExpression();
          _expectPunct(']');
          expression = MemberExpression(
            expression,
            index,
            computed: true,
            optional: true,
          );
          continue;
        }
        final name = _expect(TokenType.identifier, 'property name');
        expression = MemberExpression(
          expression,
          LiteralExpression(name.value),
          optional: optional,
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
        expression = _parseCallArguments(expression);
        continue;
      }
      // Tagged template: css`color: red;`
      if (_peek().type == TokenType.template) {
        final template = _advance();
        expression = CallExpression(expression, [
          _parseTemplate(template.value),
        ]);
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
        case 'await':
          throw ParseException(
            'await is not supported: async data enters JSX through '
            'globals/props and is resolved by renderModuleAsync',
            token.line,
            token.column,
          );
        case 'async':
          throw ParseException(
            'async functions are not supported: components are synchronous; '
            'load data in Dart and pass it through globals/props',
            token.line,
            token.column,
          );
      }
      if (_peek(1).isPunct('=>')) {
        return _parseArrowWithParams([Param(_advance().value)]);
      }
      _advance();
      return IdentifierExpression(token.value);
    }

    throw ParseException(
      'unexpected "${token.value}"',
      token.line,
      token.column,
    );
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
      var rest = false;
      if (_atPunct('...')) {
        _advance();
        rest = true;
      }
      final token = _expect(TokenType.identifier, 'parameter name');
      Expression? defaultValue;
      if (_atPunct('=')) {
        _advance();
        defaultValue = _parseExpression();
      }
      params.add(
        Param(
          token.value,
          argIndex: argIndex,
          rest: rest,
          defaultValue: defaultValue,
        ),
      );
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
      if (_atPunct('...')) {
        _advance();
        elements.add(SpreadExpression(_parseExpression()));
      } else {
        elements.add(_parseExpression());
      }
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
        if (_atPunct(':')) {
          _advance();
          properties[key] = _parseExpression();
        } else if (_atPunct('}') || _atPunct(',')) {
          // Shorthand: `{ count }` is `{ count: count }`.
          properties[key] = IdentifierExpression(key);
        } else {
          final bad = _peek();
          throw ParseException(
            'expected ":" after object key "$key"',
            bad.line,
            bad.column,
          );
        }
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
    throw ParseException(
      'computed key must be a literal',
      _peek().line,
      _peek().column,
    );
  }

  Expression _parseTemplate(String raw) {
    final parts = <Object>[];
    final literal = StringBuffer();
    var index = 0;
    while (index < raw.length) {
      if (raw[index] == r'$' &&
          index + 1 < raw.length &&
          raw[index + 1] == '{') {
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

  /// Reads a hyphen/colon/dot tolerant JSX name (`div`, `my-widget`,
  /// `xlink:href`, `Theme.Provider`).
  String _readJsxName() {
    final token = _expect(TokenType.identifier, 'JSX tag name');
    final buffer = StringBuffer(token.value);
    while (true) {
      final separator = _peek();
      if (!separator.isPunct('-') &&
          !separator.isPunct(':') &&
          !separator.isPunct('.')) {
        break;
      }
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
      if (offset < source.length &&
          source[offset] != '<' &&
          source[offset] != '{') {
        var end = offset;
        while (end < source.length &&
            source[end] != '<' &&
            source[end] != '{') {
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
    // Names are identifier/`-`/`:`/`.` sequences; split on separators.
    final parts = <String>[];
    final buffer = StringBuffer();
    for (final char in name.split('')) {
      if (char == '-' || char == ':' || char == '.') {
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
      if (parts[i] == '<' ||
          parts[i] == '>' ||
          parts[i] == '/' ||
          parts[i] == '-' ||
          parts[i] == ':' ||
          parts[i] == '.') {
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
