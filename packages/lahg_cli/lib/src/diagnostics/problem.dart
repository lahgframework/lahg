/// Problems as people see them: in the terminal, the overlay and `--json`.
library;

import 'dart:convert';
import 'dart:io';

import 'package:lahg_compiler/lahg_compiler.dart';

import '../logging/logger.dart';

/// The stage a [Problem] comes from.
enum ProblemKind {
  lexer('Lexer error'),
  parser('Parser error'),
  module('Module error'),
  compile('Compile error'),
  runtime('Runtime error'),
  configuration('Configuration error'),
  warning('Warning');

  const ProblemKind(this.label);

  final String label;
}

/// One problem, with the source around it when its place is known.
class Problem {
  const Problem({
    required this.kind,
    required this.message,
    this.code,
    this.file,
    this.line,
    this.column,
    this.length = 1,
    this.excerpt = const [],
    this.suggestion,
  });

  /// A compiler [diagnostic]. [display] shortens its path; [read] gives the
  /// text of a file, the disk by default.
  factory Problem.of(
    Diagnostic diagnostic, {
    required String Function(String path) display,
    ProblemKind? kind,
  }) {
    final file = diagnostic.file;
    final line = diagnostic.line;
    final span = diagnostic.span;
    return Problem(
      kind: kind ?? _kindOf(diagnostic),
      code: diagnostic.code,
      message: diagnostic.message,
      file: file == null ? null : display(file),
      line: line,
      column: diagnostic.column,
      length: span == null || span.start.line != span.end.line
          ? 1
          : span.length,
      excerpt: file == null || line == null ? const [] : excerptOf(file, line),
      suggestion: diagnostic.suggestion,
    );
  }

  factory Problem.fromJson(Map<String, Object?> json) => Problem(
    kind: ProblemKind.values.byName(json['kind']! as String),
    message: json['message']! as String,
    code: json['code'] as String?,
    file: json['file'] as String?,
    line: json['line'] as int?,
    column: json['column'] as int?,
    length: json['length'] as int? ?? 1,
    excerpt: [
      for (final line in json['excerpt'] as List? ?? const [])
        ((line as List)[0] as int, line[1] as String),
    ],
    suggestion: json['suggestion'] as String?,
  );

  final ProblemKind kind;
  final String message;

  /// Stable identifier (`LAHG1009`), when it has one.
  final String? code;

  final String? file;

  /// 1-based position; `null` when it is not known. It is never guessed.
  final int? line;
  final int? column;

  /// Number of characters concerned, from [column] on.
  final int length;

  /// Lines around [line], with their numbers.
  final List<(int, String)> excerpt;

  final String? suggestion;

  bool get isError => kind != ProblemKind.warning;

  static ProblemKind _kindOf(Diagnostic diagnostic) {
    if (!diagnostic.isError) return ProblemKind.warning;
    return switch (diagnostic.code) {
      LahgErrorCodes.unterminatedString ||
      LahgErrorCodes.unterminatedTemplate ||
      LahgErrorCodes.unexpectedCharacter => ProblemKind.lexer,
      LahgErrorCodes.unexpectedClosingTag ||
      LahgErrorCodes.missingClosingTag ||
      LahgErrorCodes.unexpectedTokenInJsx ||
      LahgErrorCodes.unexpectedToken ||
      LahgErrorCodes.expectedToken ||
      LahgErrorCodes.duplicateExport ||
      LahgErrorCodes.unsupportedFeature => ProblemKind.parser,
      LahgErrorCodes.importNotFound ||
      LahgErrorCodes.exportNotFound ||
      LahgErrorCodes.missingDefaultExport => ProblemKind.module,
      _ => ProblemKind.runtime,
    };
  }

  /// Longest source line shown; a minified file has them by the megabyte.
  static const int _maxWidth = 200;

  /// The lines around [line] of the file at [path]; empty when it cannot be
  /// read.
  static List<(int, String)> excerptOf(
    String path,
    int line, {
    int context = 2,
  }) {
    final List<String> lines;
    try {
      lines = const LineSplitter().convert(File(path).readAsStringSync());
    } on FileSystemException {
      return const [];
    } on FormatException {
      return const [];
    }
    return [
      for (var n = line - context; n <= line + context; n++)
        if (n >= 1 && n <= lines.length)
          (
            n,
            lines[n - 1].length > _maxWidth
                ? '${lines[n - 1].substring(0, _maxWidth)}…'
                : lines[n - 1],
          ),
    ];
  }

  /// `views/index.lah:3:5`, as far as it is known.
  String? get location =>
      file == null ? null : [file, ?line, if (line != null) ?column].join(':');

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    'message': message,
    'code': ?code,
    'file': ?file,
    'line': ?line,
    'column': ?column,
    if (length != 1) 'length': length,
    if (excerpt.isNotEmpty)
      'excerpt': [
        for (final (number, text) in excerpt) [number, text],
      ],
    'suggestion': ?suggestion,
  };

  /// This problem as text of several lines.
  String describe() {
    final out = StringBuffer(
      '${kind.label}${code == null ? '' : ' $code'}: $message',
    );
    if (location case final location?) out.write('\n  at $location');
    final width = excerpt.isEmpty ? 0 : '${excerpt.last.$1}'.length;
    for (final (number, text) in excerpt) {
      final marker = number == line ? '>' : ' ';
      out.write('\n  $marker ${'$number'.padLeft(width)} | $text');
      final column = this.column;
      if (number != line || column == null || column > text.length + 1) {
        continue;
      }
      // Tabs are repeated, so the caret lines up however wide they are.
      final indent = text
          .substring(0, column - 1)
          .replaceAll(RegExp(r'[^\t]'), ' ');
      final room = text.length - column + 1;
      final carets = length > room ? room : length;
      out.write(
        '\n    ${' ' * width} | $indent${'^' * (carets < 1 ? 1 : carets)}',
      );
    }
    if (suggestion != null) out.write('\n  Hint: $suggestion');
    return out.toString();
  }

  /// Writes this problem at the level it deserves.
  void log(Logger logger) =>
      isError ? logger.error(describe()) : logger.warn(describe());

  @override
  bool operator ==(Object other) =>
      other is Problem && jsonEncode(toJson()) == jsonEncode(other.toJson());

  @override
  int get hashCode => Object.hash(kind, message, file, line, column);
}
