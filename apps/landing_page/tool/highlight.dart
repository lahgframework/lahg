import 'dart:convert';

const _escape = HtmlEscape(HtmlEscapeMode.element);

const _keywords = {
  'dart': {
    'abstract', 'as', 'async', 'await', 'base', 'bool', 'break', 'case',
    'catch', 'class', 'const', 'continue', 'default', 'do', 'double', 'else',
    'enum', 'export', 'extends', 'false', 'final', 'finally', 'for', 'get',
    'if', 'implements', 'import', 'in', 'int', 'interface', 'is', 'late',
    'new', 'null', 'on', 'override', 'required', 'return', 'sealed', 'show',
    'static', 'super', 'switch', 'this', 'throw', 'true', 'try', 'typedef',
    'var', 'void', 'when', 'while', 'with', 'yield', //
  },
  'lah': {
    'break', 'catch', 'const', 'continue', 'default', 'do', 'else', 'export',
    'false', 'finally', 'for', 'from', 'function', 'if', 'import', 'in',
    'let', 'null', 'of', 'return', 'throw', 'true', 'try', 'typeof', 'var',
    'while', //
  },
  'sql': {
    'CREATE', 'TABLE', 'INTEGER', 'PRIMARY', 'KEY', 'TEXT', 'NOT', 'NULL',
    'SELECT', 'FROM', 'WHERE', 'INSERT', 'INTO', 'VALUES', 'UPDATE', 'SET',
    'DELETE', 'ORDER', 'BY', 'AUTOINCREMENT', 'ALTER', 'ADD', 'COLUMN', //
  },
};

const _aliases = {
  'lahg': 'lah',
  'jsx': 'lah',
  'js': 'lah',
  'yml': 'yaml',
  'bash': 'console',
  'sh': 'console',
  'shell': 'console',
  'powershell': 'console',
  'dockerfile': 'console',
};

final _code = RegExp(
  r'''(?<c>//[^\n]*|/\*[\s\S]*?\*/|\{/\*[\s\S]*?\*/\})'''
  r"""|(?<s>r?'''[\s\S]*?'''|r?'(?:\\.|[^'\\\n])*'|r?"(?:\\.|[^"\\\n])*"|`(?:\\.|[^`\\])*`)"""
  r'''|(?<t></?[A-Za-z][\w.]*(?=[\s/>])|/>|(?<![=\s])>|(?<=\n\s*)>)'''
  r'''|(?<a>@\w+)'''
  r'''|(?<n>\b\d[\d_]*(?:\.\d+)?\b)'''
  r'''|(?<w>[A-Za-z_$][\w$]*)''',
);

/// The same with texts between tags, which are not code: they come first and
/// stay without a colour.
final _markup = RegExp(
  r'''(?<x>(?<=[^=\s]>)[^<>{}=;()]+(?=[<{])|(?<=\})[^<>{}=;()\n]+(?=</))|'''
  '${_code.pattern}',
);

final _config = RegExp(
  r'''(?<c>(?<=^|\s)#[^\n]*)'''
  r"""|(?<s>'[^'\n]*'|"[^"\n]*")"""
  r'''|(?<k>^[ \t]*[\w.-]+(?=:(?:\s|$)))''',
  multiLine: true,
);

/// Source code as HTML. Tokens are spans with the classes tok-c (comment),
/// tok-s (string), tok-n (number), tok-k (keyword), tok-t (tag), tok-y (type),
/// tok-f (function), tok-a (annotation). A language not known here is only
/// escaped.
String highlight(String source, String language) {
  final name = _aliases[language] ?? language;
  final RegExp pattern;
  if (_keywords.containsKey(name)) {
    pattern = name == 'lah' ? _markup : _code;
  } else if (name == 'yaml' || name == 'console') {
    pattern = _config;
  } else {
    return _escape.convert(source);
  }
  final keywords = _keywords[name] ?? const <String>{};
  final out = StringBuffer();
  var end = 0;
  for (final match in pattern.allMatches(source)) {
    out.write(_escape.convert(source.substring(end, match.start)));
    end = match.end;
    final text = match[0]!;
    String? token;
    for (final group in match.groupNames) {
      if (match.namedGroup(group) != null) token = group;
    }
    // Tags exist in .lah only; `List<int>` is not one.
    if (token == 't' && name != 'lah') token = null;
    if (token == 'k' && name != 'yaml' || token == 'x') token = null;
    if (token == 'w') {
      final rest = source.substring(match.end);
      token = keywords.contains(text)
          ? 'k'
          : RegExp(r'^[A-Z][a-zA-Z0-9]*$').hasMatch(text)
          ? 'y'
          : rest.startsWith('(')
          ? 'f'
          : null;
    }
    final escaped = _escape.convert(text);
    out.write(
      token == null ? escaped : '<span class="tok-$token">$escaped</span>',
    );
  }
  out.write(_escape.convert(source.substring(end)));
  return out.toString();
}
