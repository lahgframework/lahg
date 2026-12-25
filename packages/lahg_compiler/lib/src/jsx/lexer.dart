/// Tokenizer for the JS/JSX subset understood by lahg_compiler.
library;

enum TokenType {
  identifier,
  number,
  string,
  template, // template literal content (between backticks)
  punct, // operators & punctuation, value carries the lexeme
  eof,
}

class Token {
  Token(this.type, this.value, this.line, this.column, this.start, this.end);

  final TokenType type;
  final String value;
  final int line;
  final int column;

  /// Offset of the first character of this token in the source.
  final int start;

  /// Offset just past the last character of this token in the source.
  final int end;

  bool isPunct(String value) => type == TokenType.punct && this.value == value;

  bool isIdentifier(String value) =>
      type == TokenType.identifier && this.value == value;

  @override
  String toString() => 'Token($type, "$value" @$line:$column [$start,$end])';
}

class LexerException implements Exception {
  LexerException(this.message, this.line, this.column, {this.file});

  final String message;
  final int line;
  final int column;

  /// Path of the module this was found in, when the parser was told one.
  String? file;

  @override
  String toString() => 'Lexer error at $line:$column: $message';
}

/// Lexes JS/JSX source into a flat token list.
///
/// Whitespace is not preserved as tokens; instead every token carries source
/// offsets so the JSX parser can slice the original text when it needs exact
/// spacing (JSX text children, hyphenated tag names).
class Lexer {
  Lexer(this.source);

  final String source;
  int _index = 0;
  int _line = 1;
  int _column = 1;

  /// Current read offset in [source].
  int get offset => _index;

  /// Repositions the lexer at an absolute source offset.
  void seek(int offset) {
    _index = offset.clamp(0, source.length);
    _line = 1;
    _column = 1;
    for (var i = 0; i < _index; i++) {
      if (source[i] == '\n') {
        _line++;
        _column = 1;
      } else {
        _column++;
      }
    }
  }

  List<Token> tokenize() {
    final tokens = <Token>[];
    while (true) {
      final token = next();
      tokens.add(token);
      if (token.type == TokenType.eof) break;
    }
    return tokens;
  }

  /// Lexes the next token from the current offset.
  Token next() => _next();

  Token _next() {
    _skipTrivia();
    final start = _index;
    final startLine = _line;
    final startColumn = _column;
    if (start >= source.length) {
      return Token(TokenType.eof, '', startLine, startColumn, start, start);
    }

    final char = source[start];

    if (char == '"' || char == "'") {
      return _finish(
        TokenType.string,
        _readString(char),
        start,
        startLine,
        startColumn,
      );
    }
    if (char == '`') {
      return _finish(
        TokenType.template,
        _readTemplate(),
        start,
        startLine,
        startColumn,
      );
    }
    if (_isDigit(char) ||
        (char == '.' && _peek(1) != null && _isDigit(_peek(1)!))) {
      return _finish(
        TokenType.number,
        _readNumber(),
        start,
        startLine,
        startColumn,
      );
    }
    if (_isIdentifierStart(char)) {
      return _finish(
        TokenType.identifier,
        _readIdentifier(),
        start,
        startLine,
        startColumn,
      );
    }

    final operator = _readPunct();
    if (operator.isEmpty) {
      throw LexerException(
        'unexpected character "$char"',
        startLine,
        startColumn,
      );
    }
    return _finish(TokenType.punct, operator, start, startLine, startColumn);
  }

  Token _finish(TokenType type, String value, int start, int line, int column) {
    return Token(type, value, line, column, start, _index);
  }

  void _skipTrivia() {
    while (_index < source.length) {
      final char = source[_index];
      if (char == '\n' || char == ' ' || char == '\t' || char == '\r') {
        _advance();
        continue;
      }
      if (char == '/' && _peek(1) == '/') {
        while (_index < source.length && source[_index] != '\n') {
          _advance();
        }
        continue;
      }
      if (char == '/' && _peek(1) == '*') {
        _advance();
        _advance();
        while (_index < source.length) {
          if (source[_index] == '*' && _peek(1) == '/') {
            _advance();
            _advance();
            break;
          }
          _advance();
        }
        continue;
      }
      break;
    }
  }

  String _readString(String quote) {
    final line = _line, column = _column;
    final buffer = StringBuffer();
    _advance(); // opening quote
    while (_index < source.length) {
      final char = source[_index];
      if (char == '\\') {
        _advance();
        if (_index >= source.length) break;
        buffer.write(_escape(_advance()));
        continue;
      }
      if (char == quote) {
        _advance();
        return buffer.toString();
      }
      buffer.write(_advance());
    }
    throw LexerException('unterminated string', line, column);
  }

  String _readTemplate() {
    final line = _line, column = _column;
    final buffer = StringBuffer();
    _advance(); // opening backtick
    while (_index < source.length) {
      final char = source[_index];
      if (char == '\\') {
        _advance();
        if (_index >= source.length) break;
        buffer.write(_escape(_advance()));
        continue;
      }
      if (char == '`') {
        _advance();
        return buffer.toString();
      }
      buffer.write(_advance());
    }
    throw LexerException('unterminated template literal', line, column);
  }

  String _readNumber() {
    final buffer = StringBuffer();
    while (_index < source.length &&
        (_isDigit(source[_index]) ||
            source[_index] == '.' ||
            source[_index] == 'x' ||
            source[_index] == 'X' ||
            _isHex(source[_index]))) {
      buffer.write(_advance());
    }
    return buffer.toString();
  }

  String _readIdentifier() {
    final buffer = StringBuffer();
    while (_index < source.length && _isIdentifierPart(source[_index])) {
      buffer.write(_advance());
    }
    return buffer.toString();
  }

  String _readPunct() {
    const threeChar = ['===', '!==', '...', '??=', '&&=', '||='];
    for (final op in threeChar) {
      if (_startsWith(op)) {
        for (var i = 0; i < op.length; i++) {
          _advance();
        }
        return op;
      }
    }
    const twoChar = [
      '==',
      '!=',
      '<=',
      '>=',
      '&&',
      '||',
      '=>',
      '??',
      '+=',
      '-=',
      '*=',
      '/=',
      '%=',
      '++',
      '--',
    ];
    for (final op in twoChar) {
      if (_startsWith(op)) {
        for (var i = 0; i < op.length; i++) {
          _advance();
        }
        return op;
      }
    }
    // `?.` is optional chaining, but `a ? .5 : b` is a conditional with a
    // leading-dot number — only treat `?.` as one token when the dot is not
    // the start of a number.
    if (_startsWith('?.') && (_peek(2) == null || !_isDigit(_peek(2)!))) {
      _advance();
      _advance();
      return '?.';
    }
    const oneChar = '<>{}()[],.;:?+-*/%!=&|~';
    if (_index < source.length && oneChar.contains(source[_index])) {
      return _advance();
    }
    return '';
  }

  String _escape(String char) {
    switch (char) {
      case 'n':
        return '\n';
      case 't':
        return '\t';
      case 'r':
        return '\r';
      case '0':
        return '\0';
      default:
        return char;
    }
  }

  bool _startsWith(String value) {
    if (_index + value.length > source.length) return false;
    return source.substring(_index, _index + value.length) == value;
  }

  String _advance() {
    final char = source[_index];
    _index++;
    if (char == '\n') {
      _line++;
      _column = 1;
    } else {
      _column++;
    }
    return char;
  }

  String? _peek(int offset) {
    final target = _index + offset;
    if (target >= source.length) return null;
    return source[target];
  }

  static bool _isDigit(String char) {
    final code = char.codeUnitAt(0);
    return code >= 48 && code <= 57;
  }

  static bool _isHex(String char) {
    final code = char.codeUnitAt(0);
    return (code >= 97 && code <= 102) || (code >= 65 && code <= 70);
  }

  static bool _isIdentifierStart(String char) {
    final code = char.codeUnitAt(0);
    return (code >= 97 && code <= 122) ||
        (code >= 65 && code <= 90) ||
        char == '_' ||
        char == r'$';
  }

  static bool _isIdentifierPart(String char) =>
      _isIdentifierStart(char) || _isDigit(char);
}
