/// The one mapping from the exceptions of the compiler's stages to structured
/// [Diagnostic]s, shared by `LahgCompiler`, the CLI, the development overlay
/// and the editor.
library;

import '../jsx/interpreter.dart'
    show LahgException, ModuleRejected, sourceSpanOf;
import '../jsx/lexer.dart' show LexerException;
import '../jsx/parser.dart' show ParseException;
import '../render/render_context.dart' show CycleUseException;
import 'diagnostic.dart';

/// [error] as a [Diagnostic], or `null` when it did not come from the
/// compiler and no `.lah` source location is known for it.
///
/// [file] is reported when the exception does not name a module itself.
Diagnostic? diagnosticOf(Object error, {String? file}) {
  switch (error) {
    case LexerException():
      return _lexerDiagnostic(error, file);
    case ParseException():
      return _parseDiagnostic(error, file);
    case ModuleRejected():
      return error.diagnostic;
    case LahgException():
      return _runtimeDiagnostic(error, file);
  }
  final span = sourceSpanOf(error);
  if (span == null) return null;
  return Diagnostic(
    code: LahgErrorCodes.nativeError,
    message: '$error',
    severity: DiagnosticSeverity.error,
    line: span.start.line,
    column: span.start.column,
    file: span.file ?? file,
    span: span,
  );
}

/// Converts a [LexerException] into a structured [Diagnostic].
Diagnostic _lexerDiagnostic(LexerException e, String? file) {
  final code = e.message.contains('unterminated string')
      ? LahgErrorCodes.unterminatedString
      : e.message.contains('unterminated template')
      ? LahgErrorCodes.unterminatedTemplate
      : LahgErrorCodes.unexpectedCharacter;
  return Diagnostic(
    code: code,
    message: e.message,
    severity: DiagnosticSeverity.error,
    line: e.line,
    column: e.column,
    file: e.file ?? file,
    suggestion: switch (code) {
      LahgErrorCodes.unterminatedString =>
        'close the string with a matching quote',
      LahgErrorCodes.unterminatedTemplate =>
        'close the template literal with a backtick',
      _ when e.message.contains('comment') => 'end the comment with */',
      _ => 'remove the unexpected character',
    },
  );
}

/// Converts a [ParseException] into a structured [Diagnostic].
Diagnostic _parseDiagnostic(ParseException e, String? file) {
  String code;
  String? expected;
  String? received;
  String? suggestion;

  if (e.message.contains('duplicate export')) {
    code = LahgErrorCodes.duplicateExport;
    suggestion = 'remove the second export of the same name';
  } else if (e.message.contains('missing closing tag')) {
    code = LahgErrorCodes.missingClosingTag;
    expected = e.message.replaceFirst('missing closing tag ', '');
    suggestion = 'add the closing tag $expected';
  } else if (e.message.contains('unexpected closing tag')) {
    code = LahgErrorCodes.unexpectedClosingTag;
    received = e.message.replaceFirst('unexpected closing tag, ', '');
    suggestion = 'check that opening and closing tags match';
  } else if (e.message.contains('unexpected')) {
    code = LahgErrorCodes.unexpectedToken;
    received = e.message.replaceFirst('unexpected ', '');
  } else if (e.message.contains('not supported')) {
    code = LahgErrorCodes.unsupportedFeature;
  } else if (e.message.contains('expected')) {
    code = LahgErrorCodes.expectedToken;
    // Extract "expected X, found Y" if present.
    final match = RegExp(r'expected "(.+?)", found "(.+?)"')
        .firstMatch(e.message);
    if (match != null) {
      expected = match.group(1);
      received = match.group(2);
    }
    suggestion = expected == null
        ? null
        : 'insert the missing "$expected" before "${received ?? ''}"';
  } else {
    code = LahgErrorCodes.unexpectedToken;
  }

  return Diagnostic(
    code: code,
    message: e.message,
    severity: DiagnosticSeverity.error,
    line: e.line,
    column: e.column,
    file: e.file ?? file,
    expected: expected,
    received: received,
    suggestion: suggestion,
  );
}

/// Converts a [LahgException] into a structured [Diagnostic].
Diagnostic _runtimeDiagnostic(LahgException e, String? file) {
  String code;
  String? suggestion;
  if (e is CycleUseException) {
    code = LahgErrorCodes.invalidCycleCall;
  } else if (e.message.contains('duplicate export')) {
    code = LahgErrorCodes.duplicateExport;
    suggestion = 'remove the second export of the same name';
  } else if (e.message.contains('undefined variable')) {
    code = LahgErrorCodes.undefinedVariable;
    suggestion = 'declare the variable before using it';
  } else if (e.message.contains('not a function') ||
      e.message.contains('has no method') ||
      e.message.contains('cannot call')) {
    code = LahgErrorCodes.notAFunction;
  } else if (e.message.contains('default export')) {
    code = LahgErrorCodes.missingDefaultExport;
    suggestion = 'add "export default <Component>;" to the module';
  } else if (e.message.contains('export')) {
    code = LahgErrorCodes.exportNotFound;
  } else if (e.message.contains('module not found') ||
      e.message.contains('stylesheet not found')) {
    code = LahgErrorCodes.importNotFound;
    suggestion = 'check the import path relative to the module file';
  } else if (e.message.contains('await') || e.message.contains('async')) {
    code = LahgErrorCodes.unsupportedFeature;
    suggestion = 'async/await is not part of the LAHG language subset';
  } else {
    code = LahgErrorCodes.unexpectedToken;
  }
  return Diagnostic(
    code: code,
    message: e.message,
    severity: DiagnosticSeverity.error,
    line: e.span?.start.line,
    column: e.span?.start.column,
    span: e.span,
    file: e.file ?? file,
    suggestion: suggestion,
  );
}
