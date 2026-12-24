/// The `LahgCompiler` facade — a clean, simple entry point for compiling
/// `.lah` / `.jsx` source into HTML.
///
/// This is a thin wrapper around [LahgRuntime] that provides:
/// * a `compile()` method returning a structured [CompilationResult],
/// * collected [Diagnostic] objects instead of thrown exceptions,
/// * a success flag for quick checks.
///
/// ```dart
/// final compiler = LahgCompiler();
/// final result = compiler.compile('''
///   <div class="container">
///     <h1>Hello LAHG</h1>
///   </div>
/// ''');
///
/// if (result.success) {
///   print(result.html);
/// } else {
///   for (final diagnostic in result.diagnostics) {
///     print(diagnostic);
///   }
/// }
/// ```
///
/// For advanced use (modules, CSS, islands, async), use [LahgRuntime]
/// directly — this facade is the "I just need HTML" entry point.
library;

import 'dart:io';

import 'package:lahg_core/lahg_core.dart';

import 'diagnostics/diagnostic.dart';
import 'jsx/interpreter.dart';
import 'jsx/lexer.dart';
import 'jsx/parser.dart';

/// The result of a compilation: HTML output + diagnostics + success flag.
class CompilationResult {
  const CompilationResult({
    required this.html,
    required this.diagnostics,
    required this.success,
  });

  /// The generated HTML (empty string when compilation failed).
  final String html;

  /// All diagnostics produced during compilation (errors and warnings).
  final List<Diagnostic> diagnostics;

  /// Whether compilation succeeded (no error-severity diagnostics).
  final bool success;

  /// Only the error-severity diagnostics.
  List<Diagnostic> get errors =>
      diagnostics.where((d) => d.severity == DiagnosticSeverity.error).toList();

  /// Only the warning-severity diagnostics.
  List<Diagnostic> get warnings => diagnostics
      .where((d) => d.severity == DiagnosticSeverity.warning)
      .toList();

  @override
  String toString() =>
      'CompilationResult(success: $success, html: ${html.length} chars, '
      'diagnostics: ${diagnostics.length})';
}

/// A simple compiler facade for Phase 01: source in, HTML out.
///
/// Wraps [LahgRuntime] and converts exceptions into structured
/// [Diagnostic] objects so callers can inspect errors without try/catch.
///
/// Implements [FrameworkModule] from `package:lahg_core`: call
/// [initialize] before heavy use and [dispose] to release cached modules;
/// both are idempotent.
class LahgCompiler implements FrameworkModule {
  LahgCompiler({String? root, CompilerConfig? config})
    : _runtime = LahgRuntime(root: root ?? Directory.current.path),
      _config = config ?? const CompilerConfig() {
    _config.validate();
  }

  final LahgRuntime _runtime;
  final CompilerConfig _config;

  bool _initialized = false;
  bool _disposed = false;

  /// Configuration this compiler was built with.
  CompilerConfig get config => _config;

  /// The underlying runtime, for advanced use (modules, CSS, islands).
  LahgRuntime get runtime => _runtime;

  @override
  bool get isInitialized => _initialized;

  @override
  Future<void> initialize() async {
    if (_disposed) {
      throw LifecycleError(
        'cannot initialize a disposed LahgCompiler',
        code: 'LAHG_CORE1301',
      );
    }
    _initialized = true;
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    _initialized = false;
  }

  /// Compiles a JSX/LAHG snippet into HTML.
  ///
  /// On success, [CompilationResult.html] contains the rendered HTML and
  /// [CompilationResult.success] is `true`. On failure, [CompilationResult.html]
  /// is empty and [CompilationResult.diagnostics] contains structured errors.
  CompilationResult compile(String source, {Map<Object?, Object?>? globals}) {
    final diagnostics = <Diagnostic>[];
    try {
      final html = _runtime.renderJsx(source, globals: globals ?? const {});
      return CompilationResult(
        html: html,
        diagnostics: diagnostics,
        success: true,
      );
    } on LexerException catch (e) {
      diagnostics.add(_lexerDiagnostic(e));
    } on ParseException catch (e) {
      diagnostics.add(_parseDiagnostic(e));
    } on LahgException catch (e) {
      diagnostics.add(_runtimeDiagnostic(e));
    }
    return CompilationResult(
      html: '',
      diagnostics: diagnostics,
      success: false,
    );
  }

  /// Compiles a source file into HTML.
  CompilationResult compileFile(File file, {Map<Object?, Object?>? globals}) {
    if (!file.existsSync()) {
      return CompilationResult(
        html: '',
        diagnostics: [
          Diagnostic(
            code: LahgErrorCodes.importNotFound,
            message: 'File not found: ${file.path}',
            severity: DiagnosticSeverity.error,
            file: file.path,
          ),
        ],
        success: false,
      );
    }
    return compile(file.readAsStringSync(), globals: globals);
  }

  /// Converts a [LexerException] into a structured [Diagnostic].
  Diagnostic _lexerDiagnostic(LexerException e) {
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
    );
  }

  /// Converts a [ParseException] into a structured [Diagnostic].
  Diagnostic _parseDiagnostic(ParseException e) {
    String code;
    String? expected;
    String? received;

    if (e.message.contains('expected')) {
      code = LahgErrorCodes.expectedToken;
      // Extract "expected X, found Y" if present.
      final match = RegExp(r'expected "(.+?)", found "(.+?)"')
          .firstMatch(e.message);
      if (match != null) {
        expected = match.group(1);
        received = match.group(2);
      }
    } else if (e.message.contains('missing closing tag')) {
      code = LahgErrorCodes.missingClosingTag;
      expected = e.message.replaceFirst('missing closing tag ', '');
    } else if (e.message.contains('unexpected closing tag')) {
      code = LahgErrorCodes.unexpectedClosingTag;
      received = e.message.replaceFirst('unexpected closing tag, ', '');
    } else if (e.message.contains('unexpected')) {
      code = LahgErrorCodes.unexpectedToken;
      received = e.message.replaceFirst('unexpected ', '');
    } else {
      code = LahgErrorCodes.unexpectedToken;
    }

    return Diagnostic(
      code: code,
      message: e.message,
      severity: DiagnosticSeverity.error,
      line: e.line,
      column: e.column,
      expected: expected,
      received: received,
    );
  }

  /// Converts a [LahgException] into a structured [Diagnostic].
  Diagnostic _runtimeDiagnostic(LahgException e) {
    String code;
    if (e.message.contains('undefined variable')) {
      code = LahgErrorCodes.undefinedVariable;
    } else if (e.message.contains('not a function')) {
      code = LahgErrorCodes.notAFunction;
    } else if (e.message.contains('default export')) {
      code = LahgErrorCodes.missingDefaultExport;
    } else if (e.message.contains('await') || e.message.contains('async')) {
      code = LahgErrorCodes.unsupportedFeature;
    } else {
      code = LahgErrorCodes.unexpectedToken;
    }
    return Diagnostic(
      code: code,
      message: e.message,
      severity: DiagnosticSeverity.error,
    );
  }
}
