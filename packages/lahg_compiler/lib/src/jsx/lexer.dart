/// Tokenizer for the JS/JSX subset understood by lahg_compiler.
library;

/// The kinds of [Token].
enum TokenType {
  identifier,
  number,
  string,
  template, // template literal, as written between the backticks
  punct, // operators & punctuation, value carries the lexeme
  eof,
}

/// The smallest piece of source text with a meaning, and where it is.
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

/// Text that is no source code, such as a string without an end.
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
  ///
  /// Looks only at the text in between: the parser does this for every text
  /// between tags.
  void seek(int offset) {
    final target = offset.clamp(0, source.length);
    final forward = target >= _index;
    final (from, to) = forward ? (_index, target) : (target, _index);
    var breaks = 0;
    for (var i = from; i < to; i++) {
      if (source.codeUnitAt(i) == _newline) breaks++;
    }
    _line += forward ? breaks : -breaks;
    _index = target;
    _column = target == 0 ? 1 : target - source.lastIndexOf('\n', target - 1);
  }

  /// Continues where [token] begins.
  void seekToken(Token token) {
    _index = token.start;
    _line = token.line;
    _column = token.column;
  }

  static const int _newline = 0x0a;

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
        final line = _line, column = _column;
        final end = source.indexOf('*/', _index + 2);
        if (end < 0) throw LexerException('unterminated comment', line, column);
        seek(end + 2);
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
        final (text, end) = _readEscape(source, _index);
        buffer.write(text);
        seek(end);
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

  /// The text between the backticks as it was written: only the parser can
  /// tell the escapes of the text from those inside `${...}`.
  String _readTemplate() {
    final line = _line, column = _column;
    final start = _index + 1;
    final end = _templateEnd(source, start);
    if (end < 0) {
      throw LexerException('unterminated template literal', line, column);
    }
    seek(end + 1);
    return source.substring(start, end);
  }

  /// Index of the backtick that ends the template literal whose text begins at
  /// [start], or -1.
  static int _templateEnd(String source, int start) {
    var index = start;
    while (index < source.length) {
      switch (source[index]) {
        case '\\':
          index += 2;
        case '`':
          return index;
        case r'$' when index + 1 < source.length && source[index + 1] == '{':
          final end = substitutionEnd(source, index + 2);
          if (end < 0) return -1;
          index = end + 1;
        default:
          index++;
      }
    }
    return -1;
  }

  /// Index of the `}` that ends the `${...}` whose expression begins at
  /// [start], or -1.
  static int substitutionEnd(String source, int start) {
    var depth = 0;
    var index = start;
    while (index < source.length) {
      final char = source[index];
      switch (char) {
        case "'" || '"':
          index++;
          while (index < source.length && source[index] != char) {
            index += source[index] == '\\' ? 2 : 1;
          }
        case '`':
          index = _templateEnd(source, index + 1);
          if (index < 0) return -1;
        case '{':
          depth++;
        case '}':
          if (depth == 0) return index;
          depth--;
      }
      index++;
    }
    return -1;
  }

  /// [text], the literal part of a template, with its escapes resolved.
  static String unescape(String text) {
    var next = text.indexOf('\\');
    if (next < 0) return text;
    final buffer = StringBuffer();
    var copied = 0;
    while (next >= 0) {
      buffer.write(text.substring(copied, next));
      final (escaped, end) = _readEscape(text, next);
      buffer.write(escaped);
      copied = end;
      next = text.indexOf('\\', end);
    }
    return '$buffer${text.substring(copied)}';
  }

  /// What the escape sequence at [index], a backslash, stands for, and the
  /// index after it.
  static (String, int) _readEscape(String source, int index) {
    if (index + 1 >= source.length) return ('', source.length);
    final char = source[index + 1];
    final after = index + 2;
    switch (char) {
      case 'n':
        return ('\n', after);
      case 't':
        return ('\t', after);
      case 'r':
        return ('\r', after);
      case 'b':
        return ('\b', after);
      case 'f':
        return ('\f', after);
      case 'v':
        return ('\v', after);
      case '0':
        return ('\x00', after);
      case '\n':
        return ('', after); // the text continues on the next line
      case '\r':
        return ('', source.startsWith('\n', after) ? after + 1 : after);
      case 'x' || 'u':
        final match = _hexEscape.matchAsPrefix(source, index);
        if (match == null) break;
        final code = int.parse(match[1] ?? match[2] ?? match[3]!, radix: 16);
        if (code > 0x10ffff) break;
        return (String.fromCharCode(code), match.end);
    }
    return (char, after);
  }

  static final RegExp _hexEscape = RegExp(
    r'\\(?:x([0-9a-fA-F]{2})|u([0-9a-fA-F]{4})|u\{([0-9a-fA-F]{1,6})\})',
  );

  /// Everything that is written like a number. Letters that do not belong are
  /// part of it: `data-2x` is a fine name, and it is up to the parser to
  /// refuse `2x` as a value (see [numberOf]).
  String _readNumber() {
    final start = _index;
    void digits() {
      while (_index < source.length && _isIdentifierPart(source[_index])) {
        final exponent = source[_index] == 'e' || source[_index] == 'E';
        _advance();
        if (exponent &&
            _index + 1 < source.length &&
            (source[_index] == '-' || source[_index] == '+') &&
            _isDigit(source[_index + 1]) &&
            !source.startsWith(_prefix, start)) {
          _advance();
        }
      }
    }

    digits();
    final next = _peek(1);
    if (_index < source.length &&
        source[_index] == '.' &&
        (next == null || !_isIdentifierStart(next))) {
      _advance();
      digits();
    }
    return source.substring(start, _index);
  }

  static final RegExp _prefix = RegExp('0[xXoObB]');
  static final RegExp _decimal = RegExp(
    r'^(?:\d[\d_]*\.?[\d_]*|\.\d[\d_]*)(?:[eE][+-]?\d+)?$',
  );

  /// The value of the number token [text], or `null` when it is none.
  ///
  /// Whole numbers up to 2^53 are an `int`; above, JavaScript has only every
  /// second one, and so has this.
  static num? numberOf(String text) {
    final digits = text.replaceAll('_', '');
    if (text.startsWith(_prefix)) {
      return int.tryParse(
        digits.substring(2),
        radix: switch (digits[1]) {
          'x' || 'X' => 16,
          'o' || 'O' => 8,
          _ => 2,
        },
      );
    }
    if (!_decimal.hasMatch(text)) return null;
    final whole = int.tryParse(digits);
    if (whole != null && whole <= _maxExact) return whole;
    final value = double.tryParse(
      digits.endsWith('.') ? '${digits}0' : digits.replaceFirst('.e', '.0e'),
    );
    if (value == null || digits.contains('.')) return value;
    return value <= _maxExact && value == value.roundToDouble()
        ? value.toInt()
        : value;
  }

  static const int _maxExact = 9007199254740991;

  String _readIdentifier() {
    final buffer = StringBuffer();
    while (_index < source.length && _isIdentifierPart(source[_index])) {
      buffer.write(_advance());
    }
    return buffer.toString();
  }

  String _readPunct() {
    const threeChar = ['===', '!==', '...', '??=', '&&=', '||=', '**='];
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
      '**',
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
