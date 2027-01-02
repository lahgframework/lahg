/// Recursive-descent parser for the JS/JSX subset understood by lahg_compiler.
///
/// The parser works on raw source offsets instead of a fully pre-lexed token
/// stream so that JSX text children (which may contain quotes, braces-free
/// prose, etc.) never have to pass through the JS lexer.
library;

import '../plugins/source_editor.dart';
import '../shared/source_location.dart';
import 'ast.dart';
import 'entities.dart';
import 'lexer.dart';

/// Source code that breaks a rule of the language, and where.
class ParseException implements Exception {
  ParseException(this.message, this.line, this.column, {this.file});

  final String message;
  final int line;
  final int column;

  /// Path of the module this was found in, when the parser was told one.
  String? file;

  @override
  String toString() => 'Parse error at $line:$column: $message';
}

/// Reads the source text of a `.lah` file into the nodes of `ast.dart`.
class Parser {
  /// [file] names the module [source] comes from: it is part of every span
  /// and of the exceptions thrown here.
  ///
  /// With a [mapping], [source] was made out of another text, and positions
  /// are reported in that one.
  Parser(this.source, {bool collectSpans = true, this.file, this.mapping})
    : _collectSpans = collectSpans,
      _lexer = Lexer(source);

  final String source;

  /// Path of the module being parsed, or `null` for a snippet.
  final String? file;
  final SourceMapping? mapping;

  /// Whether this parses a part of [source] for another parser, which reports
  /// its errors.
  bool _nested = false;
  final Lexer _lexer;
  final List<Token> _buffer = <Token>[];
  int _lastEnd = 0;

  /// Whether nodes built by this parser carry [SourceSpan]s.
  final bool _collectSpans;

  /// Start offset of every line in [source], for offset → line/column.
  late final List<int> _lineStarts = _computeLineStarts(source);

  /// Where a comma is missing between two items of a list, an object, a call
  /// or a pattern: the item it should stand before. They are read as two.
  final List<SourceSpan> missingCommas = [];

  /// Export names already declared in this module (named exports) — a
  /// second `export` of the same name is a duplicate-export error.
  final Set<String> _exportedNames = <String>{};

  /// Names this module exports besides its default — complete once
  /// [parseProgram] has returned.
  Set<String> get exportedNames => Set<String>.unmodifiable(_exportedNames);

  /// The names in every `export { … }`, as the module itself has them, which
  /// says nothing of whether it does.
  final List<(String, SourceSpan?)> exportedLocals = [];

  /// What exporting a name takes once everything is declared.
  final List<Statement> _atEnd = [];

  /// Whether `export default` has been seen already — a module may
  /// declare it only once.
  bool _hasDefaultExport = false;

  /// Whether this module has an `export default` — known once
  /// [parseProgram] has returned.
  bool get hasDefaultExport => _hasDefaultExport;

  static List<int> _computeLineStarts(String source) {
    final starts = <int>[0];
    for (var i = 0; i < source.length; i++) {
      if (source.codeUnitAt(i) == 0x0A) starts.add(i + 1);
    }
    return starts;
  }

  /// 1-based line/column of [offset] in [source].
  SourceLocation _locationAt(int offset) {
    if (mapping case final mapping?) return mapping.locate(offset);
    var lo = 0;
    var hi = _lineStarts.length - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (_lineStarts[mid] <= offset) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return SourceLocation(
      line: lo + 1,
      column: offset - _lineStarts[lo] + 1,
      offset: offset,
    );
  }

  /// Span from the first character of [start] to the last consumed
  /// character; `null` when span collection is off.
  SourceSpan? _spanFrom(Token start) {
    if (!_collectSpans) return null;
    return SourceSpan(
      start: mapping != null
          ? _locationAt(start.start)
          : SourceLocation(
              line: start.line,
              column: start.column,
              offset: start.start,
            ),
      end: _locationAt(_lastEnd),
      file: file,
    );
  }

  /// Span of exactly [token].
  SourceSpan? _spanOf(Token token) => _spanRange(token.start, token.end);

  /// Span covering `[startOffset, endOffset)`; `null` when off.
  SourceSpan? _spanRange(int startOffset, int endOffset) {
    if (!_collectSpans) return null;
    return SourceSpan(
      start: _locationAt(startOffset),
      end: _locationAt(endOffset),
      file: file,
    );
  }

  /// Span of a composite expression: from [first]'s start to the last
  /// consumed character; `null` when off or when [first] has no span.
  SourceSpan? _spanThrough(Expression first) {
    if (!_collectSpans) return null;
    final childSpan = first.span;
    if (childSpan == null) return null;
    return SourceSpan(
      start: childSpan.start,
      end: _locationAt(_lastEnd),
      file: file,
    );
  }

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
    // The read position is now the consumed position, so spans computed
    // after a rewind (before the next token) are not stale.
    _lastEnd = offset;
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

  List<Statement> parseProgram() => _located(_parseProgram);

  /// Every syntax error that [parseProgram] would throw, one after the other:
  /// the first one, and then one for each further declaration that has any.
  ///
  /// Where a declaration ends that does not parse is not known. This goes on
  /// with the next one that begins a line, and gives up when the code is not
  /// indented: what it found then would be no mistakes.
  List<Exception> findErrors() {
    final errors = <Exception>[];
    final places = <(int, int)>{};
    var start = 0;
    var exported = <String>{};
    var hasDefault = false;
    while (true) {
      try {
        _located(() {
          while (!_atEof) {
            start = _peek().start;
            exported = {..._exportedNames};
            hasDefault = _hasDefaultExport;
            _parseTopLevel([]);
          }
        });
        return errors;
      } on ParseException catch (error) {
        if (places.add((error.line, error.column))) errors.add(error);
      } on LexerException catch (error) {
        if (places.add((error.line, error.column))) errors.add(error);
      }
      final next = _declarationAfter(start);
      if (next == null) return errors;
      // What did not parse may have gone on into the declarations after it.
      _exportedNames
        ..clear()
        ..addAll(exported);
      _hasDefaultExport = hasDefault;
      _seek(start = next);
    }
  }

  static final RegExp _declaration = RegExp(
    r'(?:import|export|function|const|let|var)\b',
  );
  static final RegExp _inDeclaration = RegExp(r'\s|$|[)\]}`]|//|/\*');

  static final RegExp _leavesOpen = RegExp(r'[{(\[`,=]\s*$');

  /// Where the next line begins with a declaration after the one at [offset].
  int? _declarationAfter(int offset) {
    for (final line in _lineStarts) {
      if (line <= offset) continue;
      if (_declaration.matchAsPrefix(source, line) != null) {
        // After `function A() {` it is the first one in the function.
        return _leavesOpen.hasMatch(source.substring(offset, line))
            ? null
            : line;
      }
      if (_inDeclaration.matchAsPrefix(source, line) == null) return null;
    }
    return null;
  }

  Expression parseSingleExpression() => _located(_parseSingleExpression);

  /// Runs [parse], adding [file] to the exceptions it throws.
  T _located<T>(T Function() parse) {
    try {
      return parse();
    } on StackOverflowError {
      final at = _locationAt(_lastEnd);
      throw ParseException('nested too deeply', at.line, at.column, file: file);
    } on ParseException catch (error) {
      if (_original(error.line, error.column) case final at?) {
        throw ParseException(error.message, at.line, at.column, file: file);
      }
      error.file ??= file;
      rethrow;
    } on LexerException catch (error) {
      if (_original(error.line, error.column) case final at?) {
        throw LexerException(error.message, at.line, at.column, file: file);
      }
      error.file ??= file;
      rethrow;
    }
  }

  /// Where [line] and [column] of [source] were before it was changed.
  SourceLocation? _original(int line, int column) {
    final mapping = this.mapping;
    if (mapping == null || _nested) return null;
    return mapping.locate(_lineStarts[line - 1] + column - 1);
  }

  List<Statement> _parseProgram() {
    final statements = <Statement>[];
    while (!_atEof) {
      _parseTopLevel(statements);
    }
    return statements..addAll(_atEnd);
  }

  void _parseTopLevel(List<Statement> statements) {
    if (_atPunct(';')) {
      _advance();
    } else if (_atIdentifier('export') && _peek(1).isPunct('{')) {
      if (_parseExportList() case final reexport?) statements.add(reexport);
    } else {
      statements.add(_parseStatement());
    }
  }

  Expression _parseSingleExpression() {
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
          return BreakStatement(span: _spanFrom(token));
        case 'continue':
          _advance();
          if (_peek().type == TokenType.identifier) _advance(); // label
          _eatSemicolon();
          return ContinueStatement(span: _spanFrom(token));
        case 'try':
          return _parseTry();
        case 'throw':
          _advance();
          final expression = _parseExpression();
          _eatSemicolon();
          return ThrowStatement(expression, span: _spanFrom(token));
      }
    }
    if (token.isPunct('{')) {
      return BlockStatement(_parseBlock(), span: _spanFrom(token));
    }
    final expression = _parseExpression();
    _eatSemicolon();
    return ExpressionStatement(expression, span: _spanFrom(token));
  }

  // -------------------------------------------------------------------------
  // Loops and try
  // -------------------------------------------------------------------------

  Statement _parseFor() {
    final start = _peek();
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
        init = ExpressionStatement(expression, span: expression.span);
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
      span: _spanFrom(start),
    );
  }

  /// Parses `const x of list` / `const x in obj` from the current position,
  /// or returns `null` (leaving the stream untouched) when it is not one.
  ForInOfStatement? _tryParseForInOf(bool isDeclaration) {
    final startToken = _peek();
    final start = startToken.start;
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
      nameSpan: _spanOf(nameToken),
      iterable: iterable,
      body: body,
      declaration: isDeclaration,
      span: _spanFrom(startToken),
    );
  }

  Statement _parseWhile() {
    final start = _peek();
    _expectIdentifier('while');
    _expectPunct('(');
    final condition = _parseExpression();
    _expectPunct(')');
    final body = <Statement>[_parseStatement()];
    return WhileStatement(
      condition: condition,
      body: body,
      span: _spanFrom(start),
    );
  }

  Statement _parseDoWhile() {
    final start = _peek();
    _expectIdentifier('do');
    final body = <Statement>[_parseStatement()];
    _expectIdentifier('while');
    _expectPunct('(');
    final condition = _parseExpression();
    _expectPunct(')');
    _eatSemicolon();
    return DoWhileStatement(
      body: body,
      condition: condition,
      span: _spanFrom(start),
    );
  }

  Statement _parseTry() {
    final start = _peek();
    _expectIdentifier('try');
    final body = _parseBlock();
    String? catchParam;
    SourceSpan? catchParamSpan;
    List<Statement>? catchBody;
    List<Statement>? finallyBody;

    if (_atIdentifier('catch')) {
      _advance();
      if (_atPunct('(')) {
        _advance();
        final binding = _expect(TokenType.identifier, 'catch binding');
        catchParam = binding.value;
        catchParamSpan = _spanOf(binding);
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
      catchParamSpan: catchParamSpan,
      catchBody: catchBody,
      finallyBody: finallyBody,
      span: _spanFrom(start),
    );
  }

  void _eatSemicolon() {
    if (_atPunct(';')) _advance();
  }

  Statement _parseImport() {
    final start = _peek();
    _expectIdentifier('import');
    Token? defaultName;
    final named = <String, String>{};
    final namedSpans = <String, SourceSpan>{};
    final Token source;

    final first = _peek();
    if (first.type == TokenType.string) {
      source = _advance();
    } else {
      if (first.type == TokenType.identifier && !first.isIdentifier('from')) {
        defaultName = _advance();
      }
      if (_atPunct(',')) {
        _advance();
        _parseNamedImports(named, namedSpans);
      } else if (_atPunct('{')) {
        _parseNamedImports(named, namedSpans);
      }
      _expectIdentifier('from');
      source = _expect(TokenType.string, 'module specifier');
    }
    _eatSemicolon();
    return ImportStatement(
      source: source.value,
      sourceSpan: _spanOf(source),
      defaultName: defaultName?.value,
      defaultNameSpan: defaultName == null ? null : _spanOf(defaultName),
      named: named,
      namedSpans: namedSpans,
      span: _spanFrom(start),
    );
  }

  void _parseNamedImports(
    Map<String, String> named,
    Map<String, SourceSpan> spans,
  ) {
    _expectPunct('{');
    while (!_atPunct('}')) {
      final importedToken = _expect(TokenType.identifier, 'import name');
      final imported = importedToken.value;
      var local = imported;
      if (_atIdentifier('as')) {
        _advance();
        local = _expect(TokenType.identifier, 'local name').value;
      }
      named[local] = imported;
      if (_spanFrom(importedToken) case final span?) spans[local] = span;
      _separator();
    }
    _expectPunct('}');
  }

  Statement _parseExport() {
    final exportToken = _expectIdentifier('export');
    // `export const route = '/x';` / `export function page() {}` — the
    // binding lands in the module scope like any other declaration (named
    // imports read the module scope); only `export default` picks the page
    // entry point. Duplicates of either kind are rejected here so a module
    // can never export the same name (or a second default) twice.
    final token = _peek();
    if (token.type == TokenType.identifier) {
      switch (token.value) {
        case 'const':
        case 'let':
        case 'var':
          final declaration =
              _parseVariableDeclaration() as VariableDeclaration;
          if (declaration.name case final name?) {
            _claimExport(name, exportToken);
          } else if (declaration.pattern case final bindings?) {
            // Destructured exports claim every binding they introduce.
            for (final binding in bindings) {
              _claimExport(binding.name, exportToken);
            }
          }
          return declaration;
        case 'function':
          final declaration =
              _parseFunctionDeclaration() as FunctionDeclaration;
          _claimExport(declaration.name, exportToken);
          return declaration;
      }
    }
    if (token.isPunct('*')) {
      throw ParseException(
        '"export *" is not supported: name what is exported, as in '
        "export { a, b } from './b.lah'",
        token.line,
        token.column,
      );
    }
    _expectIdentifier('default');
    _claimDefault(exportToken);
    if (_atIdentifier('function')) return _parseDefaultFunction(exportToken);
    final expression = _parseExpression();
    _eatSemicolon();
    return ExportDefaultStatement(expression, span: _spanFrom(exportToken));
  }

  /// `export default function App() {}` is `function App() {}` and
  /// `export default App;`. Without a name it is an arrow function.
  Statement _parseDefaultFunction(Token exportToken) {
    if (_peek(1).isPunct('(')) {
      final start = _advance();
      final function = ArrowFunctionExpression(
        _parseParams(),
        _parseBlock(),
        isExpressionBody: false,
        span: _spanFrom(start),
      );
      return ExportDefaultStatement(function, span: _spanFrom(exportToken));
    }
    final declaration = _parseFunctionDeclaration() as FunctionDeclaration;
    _atEnd.add(
      ExportDefaultStatement(
        // Written only once, so this use of the name has no place of its own.
        IdentifierExpression(declaration.name),
        span: declaration.span,
      ),
    );
    return declaration;
  }

  /// `export { a, b as c, d as default };`
  ///
  /// Whatever a module declares can be imported, so this only matters for
  /// names that change. With `from './b.lah'` it is the import that is returned.
  Statement? _parseExportList() {
    final exportToken = _advance();
    _expectPunct('{');
    final names = <(Token, Token)>[];
    while (!_atPunct('}')) {
      final token = _expect(TokenType.identifier, 'name to export');
      var name = token;
      if (_atIdentifier('as')) {
        _advance();
        name = _expect(TokenType.identifier, 'exported name');
      }
      names.add((token, name));
      _separator();
    }
    _expectPunct('}');
    if (_atIdentifier('from')) return _parseExportFrom(exportToken, names);

    for (final (token, name) in names) {
      final local = IdentifierExpression(token.value, span: _spanOf(token));
      // Up to the new name, as it is written.
      final span = _spanRange(token.start, name.end);
      exportedLocals.add((token.value, local.span));
      if (name.value == 'default') {
        _claimDefault(exportToken);
        _atEnd.add(ExportDefaultStatement(local, span: span));
      } else {
        _claimExport(name.value, exportToken);
        if (name.value != token.value) {
          _atEnd.add(
            VariableDeclaration(
              name: name.value,
              nameSpan: _spanOf(name),
              initializer: local,
              isConstant: true,
              span: span,
            ),
          );
        }
      }
    }
    _eatSemicolon();
    return null;
  }

  /// The rest of `export { a, b as c } from './b.lah';`.
  Statement _parseExportFrom(Token exportToken, List<(Token, Token)> names) {
    _expectIdentifier('from');
    final source = _expect(TokenType.string, 'module specifier');
    _eatSemicolon();
    final named = <String, String>{};
    final spans = <String, SourceSpan>{};
    for (final (token, name) in names) {
      if (name.value == 'default') {
        _claimDefault(exportToken);
        // No other name can be this one.
        _atEnd.add(
          const ExportDefaultStatement(IdentifierExpression('default')),
        );
      } else {
        _claimExport(name.value, exportToken);
      }
      named[name.value] = token.value;
      if (_spanRange(token.start, name.end) case final span?)
        spans[name.value] = span;
    }
    return ImportStatement(
      source: source.value,
      sourceSpan: _spanOf(source),
      named: named,
      namedSpans: spans,
      isExport: true,
      span: _spanFrom(exportToken),
    );
  }

  void _claimDefault(Token exportToken) {
    if (_hasDefaultExport) {
      throw ParseException(
        'duplicate export: "export default" already declared in this module',
        exportToken.line,
        exportToken.column,
      );
    }
    _hasDefaultExport = true;
  }

  /// Records a named export, rejecting a second export of [name].
  void _claimExport(String name, Token exportToken) {
    if (!_exportedNames.add(name)) {
      throw ParseException(
        'duplicate export: "$name" is already exported in this module',
        exportToken.line,
        exportToken.column,
      );
    }
  }

  Statement _parseFunctionDeclaration() {
    final start = _peek();
    _expectIdentifier('function');
    final name = _expect(TokenType.identifier, 'function name');
    final params = _parseParams();
    final body = _parseBlock();
    return FunctionDeclaration(
      name: name.value,
      nameSpan: _spanOf(name),
      params: params,
      body: body,
      span: _spanFrom(start),
    );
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
        _advance();
        params.add(
          Param(
            token.value,
            argIndex: argIndex,
            rest: rest,
            span: _spanOf(token),
          ),
        );
        argIndex++;
      } else if (token.isPunct('{')) {
        // Destructured object pattern: { a, b: c, size = 'big', ...rest }
        params.addAll(_patternParams(_parseObjectPattern(), argIndex++));
      } else if (token.isPunct('[')) {
        // Destructured array pattern: [a, b]
        params.addAll(_patternParams(_parseArrayPattern(), argIndex++));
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
            binding: existing.binding,
            span: existing.span,
          );
        }
      }
      _separator();
    }
    _expectPunct(')');
    return params;
  }

  /// The names a destructuring parameter binds.
  static Iterable<Param> _patternParams(List<Binding> pattern, int argIndex) =>
      pattern.map(
        (binding) => Param(
          binding.name,
          destructured: true,
          argIndex: argIndex,
          binding: binding,
          span: binding.span,
        ),
      );

  /// `...rest` at the end of a pattern.
  Binding _parseRest(String close, {int? index, required Set<String> taken}) {
    _advance(); // ...
    final name = _expect(TokenType.identifier, 'binding name');
    final token = _peek();
    if (!token.isPunct(close)) {
      throw ParseException(
        'a rest element must be the last one of its pattern',
        token.line,
        token.column,
      );
    }
    return Binding(name.value, index: index, rest: taken, span: _spanOf(name));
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
    final start = _peek();
    _advance(); // const | let | var
    Token? name;
    List<Binding>? pattern;
    if (_atPunct('[')) {
      pattern = _parseArrayPattern();
    } else if (_atPunct('{')) {
      pattern = _parseObjectPattern();
    } else {
      name = _expect(TokenType.identifier, 'variable name');
    }
    _expectPunct('=');
    final initializer = _parseExpression();
    if (requireSemicolon) _eatSemicolon();
    return VariableDeclaration(
      name: name?.value,
      nameSpan: name == null ? null : _spanOf(name),
      pattern: pattern,
      initializer: initializer,
      isConstant: start.value == 'const',
      span: _spanFrom(start),
    );
  }

  /// Steps over the comma after an item, or notes that there is none although
  /// another item follows.
  void _separator() {
    if (_atPunct(',')) {
      _advance();
      return;
    }
    final next = _peek();
    if (_atEof || next.isPunct(')') || next.isPunct(']') || next.isPunct('}')) {
      return;
    }
    if (_spanOf(next) case final span?) missingCommas.add(span);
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
      if (_atPunct('...')) {
        bindings.add(_parseRest(']', index: index, taken: const {}));
        break;
      }
      final token = _expect(TokenType.identifier, 'binding name');
      Expression? defaultValue;
      if (_atPunct('=')) {
        _advance();
        defaultValue = _parseExpression();
      }
      bindings.add(
        Binding(
          token.value,
          index: index,
          defaultValue: defaultValue,
          span: _spanOf(token),
        ),
      );
      index++;
      _separator();
    }
    _expectPunct(']');
    return bindings;
  }

  /// `const {x, y: z = 1, ...rest} = obj` — flat object patterns.
  List<Binding> _parseObjectPattern() {
    _expectPunct('{');
    final bindings = <Binding>[];
    while (!_atPunct('}')) {
      if (_atPunct('...')) {
        bindings.add(
          _parseRest(
            '}',
            taken: {for (final binding in bindings) binding.key!},
          ),
        );
        break;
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
      var nameToken = keyToken;
      if (_atPunct(':')) {
        _advance();
        nameToken = _expect(TokenType.identifier, 'binding name');
        name = nameToken.value;
      }
      Expression? defaultValue;
      if (_atPunct('=')) {
        _advance();
        defaultValue = _parseExpression();
      }
      bindings.add(
        Binding(
          name,
          key: key,
          defaultValue: defaultValue,
          span: _spanOf(nameToken),
        ),
      );
      _separator();
    }
    _expectPunct('}');
    return bindings;
  }

  Statement _parseReturn() {
    final start = _peek();
    _expectIdentifier('return');
    Expression? expression;
    if (!_atEofOrPunct(';') && !_atPunct('}')) {
      expression = _parseExpression();
    }
    _eatSemicolon();
    return ReturnStatement(expression, span: _spanFrom(start));
  }

  Statement _parseIf() {
    final start = _peek();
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
      span: _spanFrom(start),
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
    '**=',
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
      return AssignmentExpression(
        target,
        token.value,
        value,
        span: _spanThrough(target),
      );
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
      return ConditionalExpression(
        condition,
        consequent,
        alternate,
        span: _spanThrough(condition),
      );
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
    ['**'],
  ];

  Expression _parseBinary(int level) {
    if (level >= _binaryLevels.length) return _parseUnary();
    final start = _peek();
    var left = _parseBinary(level + 1);
    while (true) {
      final token = _peek();
      if (token.type != TokenType.punct ||
          !_binaryLevels[level].contains(token.value)) {
        break;
      }
      _advance();
      final isPower = token.value == '**';
      if (isPower &&
          (const {'-', '+', '!'}.contains(start.value) &&
                  start.type == TokenType.punct ||
              start.isIdentifier('typeof'))) {
        throw ParseException(
          'expected parentheses before "**": (${start.value}a) ** b, or '
          '${start.value}(a ** b)',
          start.line,
          start.column,
        );
      }
      // `2 ** 3 ** 2` is `2 ** (3 ** 2)`, and the only one of its kind.
      final right = _parseBinary(isPower ? level : level + 1);
      if (token.value == '&&' || token.value == '||' || token.value == '??') {
        left = LogicalExpression(
          token.value,
          left,
          right,
          span: _spanThrough(left),
        );
      } else {
        left = BinaryExpression(
          token.value,
          left,
          right,
          span: _spanThrough(left),
        );
      }
    }
    return left;
  }

  Expression _parseUnary() {
    final token = _peek();
    if (token.isPunct('!') || token.isPunct('-') || token.isPunct('+')) {
      _advance();
      return UnaryExpression(
        token.value,
        _parseUnary(),
        span: _spanFrom(token),
      );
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
      return UpdateExpression(
        operand,
        token.value,
        prefix: true,
        span: _spanFrom(token),
      );
    }
    if (token.isIdentifier('typeof')) {
      _advance();
      return UnaryExpression('typeof', _parseUnary(), span: _spanFrom(token));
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
        final spreadToken = _advance();
        arguments.add(
          SpreadExpression(_parseExpression(), span: _spanFrom(spreadToken)),
        );
      } else {
        arguments.add(_parseExpression());
      }
      _separator();
    }
    _expectPunct(')');
    return CallExpression(
      callee,
      arguments,
      optional: optional,
      span: _spanThrough(callee),
    );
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
        return UpdateExpression(
          expression,
          token.value,
          span: _spanThrough(expression),
        );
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
            span: _spanThrough(expression),
          );
          continue;
        }
        final name = _expect(TokenType.identifier, 'property name');
        expression = MemberExpression(
          expression,
          LiteralExpression(name.value, span: _spanFrom(name)),
          optional: optional,
          span: _spanThrough(expression),
        );
        continue;
      }
      if (_atPunct('[')) {
        _advance();
        final index = _parseExpression();
        _expectPunct(']');
        expression = MemberExpression(
          expression,
          index,
          computed: true,
          span: _spanThrough(expression),
        );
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
          _parseTemplate(template),
        ], span: _spanThrough(expression));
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
      final value = Lexer.numberOf(token.value);
      if (value == null) {
        throw ParseException(
          'invalid number "${token.value}"',
          token.line,
          token.column,
        );
      }
      return LiteralExpression(value, span: _spanFrom(token));
    }
    if (token.type == TokenType.string) {
      _advance();
      return LiteralExpression(token.value, span: _spanFrom(token));
    }
    if (token.type == TokenType.template) {
      _advance();
      return _parseTemplate(token);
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
      return JsxExpression(element, span: element.span);
    }
    if (token.type == TokenType.identifier) {
      switch (token.value) {
        case 'true':
          _advance();
          return LiteralExpression(true, span: _spanFrom(token));
        case 'false':
          _advance();
          return LiteralExpression(false, span: _spanFrom(token));
        case 'null':
          _advance();
          return LiteralExpression(null, span: _spanFrom(token));
        case 'undefined':
          _advance();
          return LiteralExpression(null, span: _spanFrom(token));
        case 'await':
          throw ParseException(
            'await is not supported: async data enters JSX through '
            'globals/props and is resolved by renderModuleAsync',
            token.line,
            token.column,
          );
        case 'new':
          throw ParseException(
            '"new" is not supported: throw a text, and create other objects '
            'in Dart',
            token.line,
            token.column,
          );
        case 'switch':
          throw ParseException(
            '"switch" is not supported: use "if" or "? :"',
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
        _advance();
        return _parseArrowWithParams([
          Param(token.value, span: _spanOf(token)),
        ], start: token);
      }
      _advance();
      return IdentifierExpression(token.value, span: _spanFrom(token));
    }

    throw ParseException(
      'unexpected "${token.value}"',
      token.line,
      token.column,
    );
  }

  /// True when the token stream ahead looks like `(a, { b }) =>`.
  bool _isArrowAhead() {
    var depth = 0;
    for (var index = 0; ; index++) {
      final token = _peek(index);
      if (token.type == TokenType.eof) return false;
      if (token.isPunct('(') || token.isPunct('{') || token.isPunct('[')) {
        depth++;
      } else if (token.isPunct(')') ||
          token.isPunct('}') ||
          token.isPunct(']')) {
        if (--depth == 0) return _peek(index + 1).isPunct('=>');
      } else if (token.isPunct('<')) {
        // Markup, whose text is not made of tokens: no parameter list.
        final before = _peek(index - 1);
        if (before.type == TokenType.punct &&
            !before.isPunct(')') &&
            !before.isPunct(']')) {
          return false;
        }
      }
    }
  }

  Expression _parseParenArrow() {
    final open = _peek();
    return _parseArrowWithParams(_parseParams(), start: open);
  }

  Expression _parseArrowWithParams(List<Param> params, {required Token start}) {
    _expectPunct('=>');
    if (_atPunct('{')) {
      final body = _parseBlock();
      return ArrowFunctionExpression(
        params,
        body,
        isExpressionBody: false,
        span: _spanFrom(start),
      );
    }
    final body = _parseExpression();
    return ArrowFunctionExpression(
      params,
      body,
      isExpressionBody: true,
      span: _spanFrom(start),
    );
  }

  Expression _parseArrayLiteral() {
    final open = _expectPunct('[');
    final elements = <Expression>[];
    while (!_atPunct(']')) {
      if (_atPunct('...')) {
        final spreadToken = _advance();
        elements.add(
          SpreadExpression(_parseExpression(), span: _spanFrom(spreadToken)),
        );
      } else {
        elements.add(_parseExpression());
      }
      _separator();
    }
    _expectPunct(']');
    return ArrayExpression(elements, span: _spanFrom(open));
  }

  Expression _parseObjectLiteral() {
    final open = _expectPunct('{');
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
          if (computed is! LiteralExpression) {
            _expectPunct(':');
            spreads.add(
              ComputedPropertyExpression(
                computed,
                _parseExpression(),
                span: _spanFrom(keyToken),
              ),
            );
            _separator();
            continue;
          }
          key = '${computed.value}';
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
          properties[key] = IdentifierExpression(
            key,
            span: _spanFrom(keyToken),
          );
        } else {
          final bad = _peek();
          throw ParseException(
            'expected ":" after object key "$key"',
            bad.line,
            bad.column,
          );
        }
      }
      _separator();
    }
    _expectPunct('}');
    final objectSpan = _spanFrom(open);
    final object = ObjectExpression(properties, span: objectSpan);
    return spreads.isEmpty
        ? object
        : ObjectWithSpreads(object, spreads, span: objectSpan);
  }

  bool _atSpread() => _atPunct('...');

  /// Parses the template literal [token], whose value is what was written
  /// between the backticks.
  Expression _parseTemplate(Token token) {
    final raw = token.value;
    final parts = <Object>[];
    var text = 0;
    var index = 0;
    while (index < raw.length) {
      if (raw[index] == r'\') {
        index += 2;
        continue;
      }
      if (!raw.startsWith(r'${', index)) {
        index++;
        continue;
      }
      final end = Lexer.substitutionEnd(raw, index + 2);
      parts
        ..add(Lexer.unescape(raw.substring(text, index)))
        ..add(_parseInterpolation(token, index + 2, end));
      text = index = end + 1;
    }
    parts.add(Lexer.unescape(raw.substring(text)));
    return TemplateExpression(parts, span: _spanFrom(token));
  }

  /// Parses the expression from [from] to [to] in the template literal
  /// [token]. The nested parser reads it in place, so its positions are those
  /// of the module.
  Expression _parseInterpolation(Token token, int from, int to) {
    final base = token.start + 1;
    final nested =
        Parser(
            source.substring(0, base + to),
            collectSpans: _collectSpans,
            file: file,
            mapping: mapping,
          )
          .._nested = true
          .._lexer.seekToken(token)
          .._seek(base + from);
    final expression = nested.parseSingleExpression();
    missingCommas.addAll(nested.missingCommas);
    return expression;
  }

  // -------------------------------------------------------------------------
  // JSX
  // -------------------------------------------------------------------------

  JsxNode _parseJsxNode() {
    final open = _expectPunct('<');
    if (_atPunct('>')) {
      _advance();
      return JsxFragmentNode(_parseJsxChildren('</>'), span: _spanFrom(open));
    }

    final nameStart = _peek().start;
    final name = _readJsxName();
    final nameSpan = _spanRange(nameStart, _lastEnd);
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
        attributes.add(
          JsxSpreadAttributeNode(expression, span: _spanFrom(token)),
        );
        continue;
      }
      if (token.type == TokenType.identifier) {
        final attributeName = _readJsxAttributeName();
        Expression? value;
        if (_atPunct('=')) {
          _advance();
          value = _parseJsxAttributeValue();
        }
        attributes.add(
          JsxNameAttribute(attributeName, value, span: _spanFrom(token)),
        );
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
        nameSpan: nameSpan,
        attributes: attributes,
        children: const [],
        selfClosing: true,
        span: _spanFrom(open),
      );
    }

    return JsxElementNode(
      name: name,
      nameSpan: nameSpan,
      attributes: attributes,
      children: _parseJsxChildren('</$name>'),
      span: _spanFrom(open),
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
      return LiteralExpression(
        _attributeText(source.substring(token.start, token.end)),
        span: _spanFrom(token),
      );
    }
    if (token.isPunct('{')) {
      _advance();
      if (_atPunct('}')) {
        _advance();
        return LiteralExpression(null, span: _spanFrom(token));
      }
      final expression = _parseExpression();
      _expectPunct('}');
      return expression;
    }
    if (token.isPunct('<')) {
      final element = _parseJsxNode();
      return JsxExpression(element, span: element.span);
    }
    throw ParseException(
      'unsupported JSX attribute value "${token.value}"',
      token.line,
      token.column,
    );
  }

  /// The value of the attribute [quoted]. This is markup, not a string of the
  /// language: entities count, and a backslash is a backslash. Only before a
  /// quote it is not, which JSX does not have.
  static String _attributeText(String quoted) => decodeEntities(
    quoted
        .substring(1, quoted.length - 1)
        .replaceAll('\\${quoted[0]}', quoted[0]),
  );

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
        final textSpan = _spanRange(offset, end);
        _seek(end);
        offset = end;
        final text = decodeEntities(_normalizeJsxText(raw));
        if (text.isNotEmpty) {
          children.add(JsxTextNode(text, span: textSpan));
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
        final brace = token;
        _advance();
        if (_atPunct('}')) {
          _advance();
          children.add(
            JsxExpressionContainerNode(null, span: _spanFrom(brace)),
          );
        } else if (_atPunct('...')) {
          _advance();
          final expression = _parseExpression();
          _expectPunct('}');
          children.add(
            JsxExpressionContainerNode(
              expression,
              spread: true,
              span: _spanFrom(brace),
            ),
          );
        } else {
          final expression = _parseExpression();
          _expectPunct('}');
          children.add(
            JsxExpressionContainerNode(expression, span: _spanFrom(brace)),
          );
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

  /// Applies the JSX text rules: line breaks and the indentation around them
  /// become single spaces, or nothing at either end. Spaces next to a tag on
  /// the same line stay, and single-line text is preserved verbatim.
  String _normalizeJsxText(String raw) {
    if (!raw.contains('\n')) return raw;
    final lines = raw.split('\n');
    return [
      lines.first.trimRight(),
      for (final line in lines.sublist(1, lines.length - 1)) line.trim(),
      lines.last.trimLeft(),
    ].where((line) => line.isNotEmpty).join(' ');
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
