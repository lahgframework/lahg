/// Making stylesheets smaller without changing what they mean, and
/// rewriting the addresses in them.
library;

/// [css] without what a browser skips: comments (except `/*! … */`),
/// optional white space and semicolons, rules without content, and a
/// declaration that the same block repeats word for word further down.
///
/// Selectors, values, custom properties and the order of rules stay as they
/// are. Text whose braces do not match up is returned unchanged.
String minifyCss(String css) {
  try {
    final minifier = _Minifier(css);
    final result = minifier.sheet();
    return result.length < css.length ? result : css;
  } on _Malformed {
    return css;
  }
}

/// [css] with the target of every `url(…)` and `@import "…"` replaced by
/// what [replace] makes of it; `null` keeps it.
String rewriteCssUrls(String css, String? Function(String url) replace) {
  if (!css.contains(_mayHaveUrl)) return css;
  final scanner = _Scanner(css);
  final out = StringBuffer();
  var afterImport = false;
  while (!scanner.atEnd) {
    final token = scanner.next();
    var text = token.text;
    if (token.kind == _Kind.url) {
      text = _replaceUrl(text, replace);
    } else if (token.kind == _Kind.string && afterImport) {
      final url = replace(text.substring(1, text.length - 1));
      if (url != null) text = _quote(url);
    }
    if (token.kind != _Kind.space && token.kind != _Kind.comment) {
      afterImport = text.toLowerCase() == '@import';
    }
    out.write(text);
  }
  return '$out';
}

final RegExp _mayHaveUrl = RegExp(r'url\(|@import', caseSensitive: false);
final RegExp _urlToken = RegExp(
  r'''^url\(\s*(?:"([^"\\]*)"|'([^'\\]*)'|([^\s"'()\\]*))\s*\)$''',
  caseSensitive: false,
);

String _replaceUrl(String token, String? Function(String url) replace) {
  final match = _urlToken.firstMatch(token);
  if (match == null) return token; // escaped or malformed
  final url = replace(match[1] ?? match[2] ?? match[3]!);
  return url == null ? token : 'url(${_quote(url)})';
}

String _quote(String url) =>
    '"${url.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}"';

enum _Kind { space, comment, string, url, word, mark }

typedef _Token = ({_Kind kind, String text});

class _Malformed implements Exception {
  const _Malformed();
}

/// Splits a stylesheet into tokens whose texts add up to it.
class _Scanner {
  _Scanner(this.source);

  final String source;
  int at = 0;

  bool get atEnd => at >= source.length;

  static final RegExp _space = RegExp(r'[ \t\r\n\f]+');

  /// Names, numbers, `@media`, `#id`, `--x`, `50%`, escapes included. A
  /// hexadecimal escape takes the white space that ends it along.
  static final RegExp _word = RegExp(
    r'(?:[@#]?(?:[-\w.%]|[^\x00-\x7f]|'
    r'\\(?:[0-9a-fA-F]{1,6}(?:\r\n|[ \t\r\n\f])?|[^\r\n\f0-9a-fA-F])))+',
  );
  static final RegExp _url = RegExp(
    r'''url\(\s*(?:"(?:[^"\\\r\n]|\\[^])*"|'(?:[^'\\\r\n]|\\[^])*'|'''
    r'''(?:[^"'()\\\s]|\\[^])*)\s*\)''',
    caseSensitive: false,
  );

  _Token next() {
    final start = at;
    final char = source[at];
    _Token take(_Kind kind, int end) {
      at = end;
      return (kind: kind, text: source.substring(start, end));
    }

    if (_space.matchAsPrefix(source, at) case final match?) {
      return take(_Kind.space, match.end);
    }
    if (source.startsWith('/*', at)) {
      final end = source.indexOf('*/', at + 2);
      return take(_Kind.comment, end < 0 ? source.length : end + 2);
    }
    if (char == '"' || char == "'") return take(_Kind.string, _stringEnd(char));
    if (_url.matchAsPrefix(source, at) case final match?) {
      return take(_Kind.url, match.end);
    }
    if (_word.matchAsPrefix(source, at) case final match?) {
      return take(_Kind.word, match.end);
    }
    return take(_Kind.mark, at + 1);
  }

  int _stringEnd(String quote) {
    for (var i = at + 1; i < source.length; i++) {
      final char = source[i];
      if (char == r'\') {
        i++;
      } else if (char == quote) {
        return i + 1;
      } else if (char == '\n') {
        return i; // unterminated: it ends with the line
      }
    }
    return source.length;
  }
}

/// What ended a run of tokens.
enum _End { open, close, semicolon, sheet }

class _Minifier {
  _Minifier(String css) : _scanner = _Scanner(css);

  final _Scanner _scanner;

  String sheet() {
    final out = StringBuffer();
    if (_block(out) != _End.sheet) throw const _Malformed();
    return '$out';
  }

  /// Writes the content of a block — or the sheet — up to its end.
  _End _block(StringBuffer out) {
    final items = <String>[];
    // Where each declaration was written last.
    final declarations = <String, int>{};
    while (true) {
      final (tokens, end) = _run();
      final text = _hasContent(tokens) ? null : _kept(tokens);
      if (end == _End.open) {
        final head = _prelude(tokens);
        final body = StringBuffer();
        if (_block(body) != _End.close) throw const _Malformed();
        // An empty at-rule can still have a meaning: `@layer a {}`.
        if (body.isNotEmpty || head.startsWith('@')) {
          items.add('$head{$body}');
        } else {
          items.addAll(_kept(tokens));
        }
        continue;
      }
      if (text != null) {
        items.addAll(text);
      } else {
        final declaration = _declaration(tokens);
        if (declarations[declaration] case final earlier?) {
          items[earlier] = '';
        }
        // Without its colon it is an at-rule, like `@layer a, b`.
        if (!declaration.startsWith('@')) {
          declarations[declaration] = items.length;
        }
        items.add('$declaration;');
      }
      if (end == _End.semicolon) continue;
      final result = items.join();
      out.write(
        end == _End.close && result.endsWith(';')
            ? result.substring(0, result.length - 1)
            : result,
      );
      return end;
    }
  }

  /// The tokens up to the next `;`, `{` or `}` outside of parentheses. The
  /// braces inside the value of a custom property belong to the value.
  (List<_Token>, _End) _run() {
    final tokens = <_Token>[];
    var depth = 0;
    var braces = 0;
    var custom = false;
    while (!_scanner.atEnd) {
      final token = _scanner.next();
      if (token.kind == _Kind.mark) {
        switch (token.text) {
          case '(' || '[':
            depth++;
          case ')' || ']':
            if (--depth < 0) throw const _Malformed();
          case ':' when depth == 0 && !custom:
            custom = _isCustom(tokens);
          case '{' when custom:
            braces++;
          case '}' when braces > 0:
            braces--;
          case '{' when depth == 0:
            return (tokens, _End.open);
          case '}' when depth == 0:
            return (tokens, _End.close);
          case ';' when depth == 0 && braces == 0:
            return (tokens, _End.semicolon);
          case '{' || '}':
            throw const _Malformed();
        }
      }
      tokens.add(token);
    }
    if (depth != 0 || braces != 0) throw const _Malformed();
    return (tokens, _End.sheet);
  }

  static bool _isCustom(List<_Token> tokens) {
    final words = tokens.where(_isContent);
    return words.length == 1 && words.first.text.startsWith('--');
  }

  static bool _isContent(_Token token) =>
      token.kind != _Kind.space && token.kind != _Kind.comment;

  static bool _hasContent(List<_Token> tokens) => tokens.any(_isContent);

  /// Comments that ask to stay, usually for a license.
  static List<String> _kept(List<_Token> tokens) => [
    for (final token in tokens)
      if (token.kind == _Kind.comment && token.text.startsWith('/*!'))
        token.text,
  ];

  /// What stands before a `{`.
  static String _prelude(List<_Token> tokens) {
    final isAtRule = tokens.where(_isContent).firstOrNull?.text.startsWith('@');
    return _write(
      tokens,
      isAtRule ?? false ? _tightInAtRule : _tightInSelector,
    );
  }

  static String _declaration(List<_Token> tokens) {
    final kept = _kept(tokens).join();
    final content = tokens.skipWhile((token) => !_isContent(token)).toList();
    if (content.first.text.startsWith('@')) {
      return '$kept${_write(content, _tightInAtRule, keep: false)}';
    }
    final colon = content.indexWhere((token) => token.text == ':');
    if (colon < 0) return '$kept${_write(content, _tightInValue, keep: false)}';
    final name = content
        .take(colon)
        .where(_isContent)
        .map((t) => t.text)
        .join();
    final value = content.skip(colon + 1).toList();
    if (name.startsWith('--')) {
      // Scripts can read it, so it stays word for word.
      final text = value.map((token) => token.text).join().trim();
      return '$kept$name:${text.isEmpty ? ' ' : text}';
    }
    return '$kept$name:${_write(value, _tightInValue, keep: false)}';
  }

  /// Joins [tokens]; white space becomes one space, or nothing next to a
  /// mark that [isTight] says does not need it.
  static String _write(
    List<_Token> tokens,
    bool Function(String mark, int depth, {required bool before}) isTight, {
    bool keep = true,
  }) {
    final out = StringBuffer();
    var last = '';
    var lastIsMark = false;
    var gap = false;
    var spaced = false;
    var depth = 0;
    for (final token in tokens) {
      if (token.kind == _Kind.space) {
        gap = spaced = true;
        continue;
      }
      if (token.kind == _Kind.comment) {
        if (keep && token.text.startsWith('/*!')) out.write(token.text);
        gap = true;
        continue;
      }
      final isMark = token.kind == _Kind.mark;
      if (token.text == ')' || token.text == ']') depth--;
      if (gap && last.isNotEmpty) {
        final tight =
            (isMark && isTight(token.text, depth, before: true)) ||
            (lastIsMark && isTight(last, depth, before: false));
        if (!tight) {
          // Without the comment two words would become one.
          out.write(spaced ? ' ' : '/**/');
        }
      }
      if (token.text == '(' || token.text == '[') depth++;
      out.write(token.text);
      last = token.text;
      lastIsMark = isMark;
      gap = spaced = false;
    }
    return '$out';
  }

  static bool _tightInValue(String mark, int depth, {required bool before}) =>
      switch (mark) {
        ',' => true,
        '(' => !before,
        ')' || '!' => before,
        _ => false,
      };

  static bool _tightInAtRule(String mark, int depth, {required bool before}) =>
      mark == ':' && depth > 0 && !before ||
      _tightInValue(mark, depth, before: before) && mark != '!';

  /// `a > b` needs no white space; `a :hover` and `a *` do, and so may
  /// anything in parentheses.
  static bool _tightInSelector(
    String mark,
    int depth, {
    required bool before,
  }) => switch (mark) {
    ',' => true,
    '>' || '~' || '+' => depth == 0,
    _ => false,
  };
}
