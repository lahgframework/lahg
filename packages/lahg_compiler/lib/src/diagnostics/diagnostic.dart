/// Structured diagnostics for the LAHG compiler.
///
/// Each diagnostic carries an error code, message, source location and
/// severity — the information a developer needs to fix the problem without
/// reading a stack trace.
library;

import '../shared/source_location.dart';

/// Severity of a [Diagnostic].
enum DiagnosticSeverity {
  /// The compilation can continue; the output may be imperfect.
  warning,

  /// The compilation cannot produce valid output.
  error,
}

/// A structured compiler diagnostic.
///
/// ```dart
/// final diagnostic = Diagnostic(
///   code: 'LAHG1001',
///   message: 'Unexpected closing tag',
///   severity: DiagnosticSeverity.error,
///   line: 8,
///   column: 5,
///   file: 'example.lah',
/// );
///
/// print(diagnostic);
/// // ERROR LAHG1001: Unexpected closing tag
/// //   at example.lah:8:5
/// ```
class Diagnostic {
  const Diagnostic({
    required this.code,
    required this.message,
    required this.severity,
    this.line,
    this.column,
    this.file,
    this.expected,
    this.received,
    this.span,
    this.suggestion,
  });

  /// Reads what [toJson] wrote.
  factory Diagnostic.fromJson(Map<String, Object?> json) => Diagnostic(
    code: json['code']! as String,
    message: json['message']! as String,
    severity: DiagnosticSeverity.values.byName(json['severity']! as String),
    line: json['line'] as int?,
    column: json['column'] as int?,
    file: json['file'] as String?,
    suggestion: json['suggestion'] as String?,
  );

  /// The problem and where it is, without its [span].
  Map<String, Object?> toJson() => {
    'code': code,
    'message': message,
    'severity': severity.name,
    'line': ?(line ?? span?.start.line),
    'column': ?(column ?? span?.start.column),
    'file': ?file,
    'suggestion': ?suggestion,
  };

  /// Machine-readable error code (e.g. `'LAHG1001'`).
  final String code;

  /// Human-readable description of the problem.
  final String message;

  /// Whether this is a warning or an error.
  final DiagnosticSeverity severity;

  /// 1-based line number, or `null` when not applicable.
  final int? line;

  /// 1-based column number, or `null` when not applicable.
  final int? column;

  /// Source file path, or `null` when not applicable.
  final String? file;

  /// What the parser expected (for mismatch errors).
  final String? expected;

  /// What the parser actually found (for mismatch errors).
  final String? received;

  /// Exact source range of the offending construct, when the stage that
  /// produced this diagnostic tracked offsets. [line]/[column] remain the
  /// primary location for stages that only know positions.
  final SourceSpan? span;

  /// Optional actionable hint ("add `export default App;`", ...).
  final String? suggestion;

  /// This diagnostic, reported under another name for the same file.
  Diagnostic withFile(String? file) => Diagnostic(
    code: code,
    message: message,
    severity: severity,
    line: line,
    column: column,
    file: file,
    expected: expected,
    received: received,
    span: span,
    suggestion: suggestion,
  );

  /// Whether this diagnostic blocks compilation.
  bool get isError => severity == DiagnosticSeverity.error;

  @override
  String toString() {
    final buffer = StringBuffer();
    buffer.write(severity == DiagnosticSeverity.error ? 'ERROR' : 'WARNING');
    buffer.write(' $code: $message');
    if (file != null || line != null || column != null) {
      buffer.write('\n  at ');
      if (file != null) buffer.write(file);
      if (line != null) {
        buffer.write(':$line');
        if (column != null) buffer.write(':$column');
      }
    }
    if (expected != null) buffer.write('\n  Expected: $expected');
    if (received != null) buffer.write('\n  Received: $received');
    if (suggestion != null) buffer.write('\n  Suggestion: $suggestion');
    return buffer.toString();
  }
}

// ---------------------------------------------------------------------------
// Error codes
// ---------------------------------------------------------------------------

/// Well-known LAHG compiler error codes.
///
/// Codes follow the pattern `LAHGnnnn` where `nnnn` is a 4-digit number.
/// Each code is stable across releases — messages may change, codes do not.
abstract final class LahgErrorCodes {
  /// Unexpected closing tag (`</section>` when `</div>` was expected).
  static const String unexpectedClosingTag = 'LAHG1001';

  /// Missing closing tag (EOF reached before `</div>`).
  static const String missingClosingTag = 'LAHG1002';

  /// Unexpected token in JSX children.
  static const String unexpectedTokenInJsx = 'LAHG1003';

  /// Unterminated string literal.
  static const String unterminatedString = 'LAHG1004';

  /// Unterminated template literal.
  static const String unterminatedTemplate = 'LAHG1005';

  /// Unexpected character during lexing.
  static const String unexpectedCharacter = 'LAHG1006';

  /// Unexpected token during parsing.
  static const String unexpectedToken = 'LAHG1007';

  /// Expected a specific token but found something else.
  static const String expectedToken = 'LAHG1008';

  /// Undefined variable at evaluation time.
  static const String undefinedVariable = 'LAHG1009';

  /// Calling a non-function value.
  static const String notAFunction = 'LAHG1010';

  /// Missing default export in a module.
  static const String missingDefaultExport = 'LAHG1011';

  /// Invalid assignment target.
  static const String invalidAssignmentTarget = 'LAHG1012';

  /// Unsupported language feature (await, async).
  static const String unsupportedFeature = 'LAHG1013';

  /// Missing imported file or package.
  static const String importNotFound = 'LAHG1014';

  /// Named export not found in imported module.
  static const String exportNotFound = 'LAHG1015';

  /// A module declares the same export (named or default) more than once.
  static const String duplicateExport = 'LAHG1016';

  /// A Dart function called from a page threw.
  static const String nativeError = 'LAHG1017';

  /// A method of `cycle` was given something it does not take.
  static const String invalidCycleCall = 'LAHG1018';

  /// An island state value could not be represented in JSON with its type
  /// intact and was degraded to a string.
  static const String unserializableState = 'LAHG2002';

  /// A warning: an import nothing uses.
  static const String unusedImport = 'LAHG2003';

  /// Code of an application that is neither LAH nor Dart, such as a script, a
  /// `.jsx` or an `.html` file. A warning for the script of another site.
  static const String foreignCode = 'LAHG2004';

  /// A warning: an attribute of an element that browsers do not know, such as
  /// `defaultValue`.
  static const String unknownAttribute = 'LAHG2005';

  /// A warning: an element or a component goes without an attribute that it
  /// needs, such as the `alt` of an `<img>`.
  static const String missingAttribute = 'LAHG2006';

  /// A warning: a server function of that name was not found, but one of a
  /// similar name.
  static const String unknownFunction = 'LAHG2007';

  /// A warning: no page of that address was found, but one of a similar
  /// address.
  static const String unknownPage = 'LAHG2008';

  /// A warning: a `const` is assigned to again.
  static const String constantAssigned = 'LAHG2009';

  /// A warning: two things of the same name are declared in one place.
  static const String duplicateName = 'LAHG2010';

  /// A warning: there is no comma between two items.
  static const String missingComma = 'LAHG2011';

  /// A warning: markup that is neither returned nor put anywhere.
  static const String unusedResult = 'LAHG2012';

  /// A case of `view` that there is not, or none for a failure.
  static const String incompleteView = 'LAHG2013';

  /// A warning: handler cannot be derived for the browser.
  static const String nonAnalyzableHandler = 'LAHG2001';
}
