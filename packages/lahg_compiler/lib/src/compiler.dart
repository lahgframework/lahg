/// The `LahgCompiler` facade — a clean, simple entry point for compiling
/// `.lah` / `.jsx` source into HTML.
///
/// This is a thin wrapper around [LahgRuntime] that provides:
/// * `compile()` for JSX fragments and `compileDocument()` /
///   `compilePage()` for complete SSR documents,
/// * collected [Diagnostic] objects instead of thrown exceptions,
/// * generated CSS and the versioned hydration payload in one result,
/// * a success flag for quick checks.
///
/// ```dart
/// final compiler = LahgCompiler();
/// final result = compiler.compileDocument('''
///   function App() { return <h1>Hello LAHG</h1>; }
///   export default App;
/// ''', filename: 'index.lah');
///
/// if (result.success) {
///   print(result.html);        // complete <!DOCTYPE html> document
///   print(result.css);         // collected stylesheet body
///   print(result.hydration);   // versioned hydration payload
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

import 'compiler/compiler_options.dart';
import 'diagnostics/diagnostic.dart';
import 'jsx/interpreter.dart';
import 'jsx/lexer.dart';
import 'jsx/parser.dart';
import 'page.dart';
import 'rendering/hydration_serializer.dart';

export 'compiler/compiler_options.dart';

/// The result of a compilation: HTML + CSS + hydration + diagnostics.
///
/// The invariant of a failed compilation is strict: [html] and [css] are
/// empty strings, so a caller that checks [success] can never be misled by
/// partial output. [hydration] is `null` on failure; use
/// [hydrationOrEmpty] for a value that is never `null`.
class CompilationResult {
  const CompilationResult({
    required this.html,
    required this.diagnostics,
    required this.success,
    this.css = '',
    this.hydration,
    this.filename = CompilerOptions.defaultFilename,
  });

  /// The generated HTML (empty string when compilation failed).
  final String html;

  /// The collected stylesheet body (empty string when compilation failed).
  final String css;

  /// Versioned hydration payload, or `null` when compilation failed or
  /// hydration was disabled. [hydrationOrEmpty] is never `null`.
  final HydrationPayload? hydration;

  /// All diagnostics produced during compilation (errors and warnings).
  final List<Diagnostic> diagnostics;

  /// Whether compilation succeeded (no error-severity diagnostics, and no
  /// warnings when `warningsAsErrors` is set).
  final bool success;

  /// The filename reported in diagnostics.
  final String filename;

  /// The hydration payload, falling back to an empty (version-only)
  /// payload so consumers never special-case `null`.
  HydrationPayload get hydrationOrEmpty =>
      hydration ?? HydrationSerializer.empty();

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
      'css: ${css.length} chars, diagnostics: ${diagnostics.length})';
}

/// The compiler facade: source in, structured artifacts out.
///
/// Implements [FrameworkModule] from `package:lahg_core`: call
/// [initialize] before heavy use and [dispose] to release cached modules;
/// both are idempotent.
class LahgCompiler implements FrameworkModule {
  LahgCompiler({String? root, CompilerConfig? config, CompilerOptions? options})
    : _runtime = LahgRuntime(root: root ?? Directory.current.path),
      _config = config ?? const CompilerConfig(),
      _options = options ?? const CompilerOptions() {
    _config.validate();
    _options.validate();
  }

  final LahgRuntime _runtime;
  final CompilerConfig _config;
  final CompilerOptions _options;

  bool _initialized = false;
  bool _disposed = false;

  /// Configuration this compiler was built with.
  CompilerConfig get config => _config;

  /// Default options this compiler was built with; per-call [options]
  /// override them field by field through [optionsFor].
  CompilerOptions get options => _options;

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

  // -------------------------------------------------------------------------
  // Compilation entry points
  // -------------------------------------------------------------------------

  /// Compiles a JSX/LAHG snippet into HTML.
  ///
  /// The default output is the rendered *fragment* (backward compatible).
  /// Pass `options: CompilerOptions(asDocument: true)` — or call
  /// [compileDocument] — to wrap the result in a complete HTML document.
  ///
  /// On success, [CompilationResult.html] contains the rendered HTML and
  /// [CompilationResult.success] is `true`. On failure, [CompilationResult.html]
  /// is empty and [CompilationResult.diagnostics] contains structured errors.
  CompilationResult compile(
    String source, {
    String? filename,
    Map<Object?, Object?>? globals,
    CompilerOptions? options,
  }) {
    final resolved = optionsFor(options, filename: filename);
    try {
      if (resolved.asDocument) {
        return _compileDocument(source, resolved, globals ?? const {});
      }
      final result = _runtime.renderJsxResult(
        source,
        globals: globals ?? const {},
      );
      return _success(
        html: result.html,
        css: result.css,
        hydration: resolved.emitHydration ? result.hydration : null,
        warnings: result.warnings,
        options: resolved,
      );
    } on LexerException catch (e) {
      return _failure(_lexerDiagnostic(e, resolved), resolved);
    } on ParseException catch (e) {
      return _failure(_parseDiagnostic(e, resolved), resolved);
    } on LahgException catch (e) {
      return _failure(_runtimeDiagnostic(e, resolved), resolved);
    }
  }

  /// Compiles a source file into a rendered fragment (see [compile] for
  /// the document variant, [compilePage]).
  CompilationResult compileFile(
    File file, {
    Map<Object?, Object?>? globals,
    CompilerOptions? options,
  }) {
    if (!file.existsSync()) {
      return _failure(
        Diagnostic(
          code: LahgErrorCodes.importNotFound,
          message: 'File not found: ${file.path}',
          severity: DiagnosticSeverity.error,
          file: file.path,
          suggestion: 'check the path, or create the file first',
        ),
        optionsFor(options, filename: file.path),
      );
    }
    return compile(
      file.readAsStringSync(),
      filename: file.path,
      globals: globals,
      options: options,
    );
  }

  /// Compiles a complete `.lah` page module into a full HTML document:
  /// DOCTYPE, `<head>` (charset, viewport, hoisted title/meta/link, CSS),
  /// `<body>` with the rendered component, the hydration payload and —
  /// when `runtimeScriptUrl` is set — the runtime `<script defer>` tag.
  ///
  /// [source] must be a module with a default export:
  ///
  /// ```dart
  /// compiler.compileDocument('''
  ///   function App() { return <h1>Hello</h1>; }
  ///   export default App;
  /// ''', filename: 'index.lah');
  /// ```
  CompilationResult compileDocument(
    String source, {
    String? filename,
    Map<Object?, Object?>? globals,
    Map<Object?, Object?>? props,
    CompilerOptions? options,
  }) {
    final resolved = optionsFor(options, filename: filename);
    try {
      return _compileDocument(
        source,
        resolved,
        globals ?? const {},
        props: props ?? const {},
      );
    } on LexerException catch (e) {
      return _failure(_lexerDiagnostic(e, resolved), resolved);
    } on ParseException catch (e) {
      return _failure(_parseDiagnostic(e, resolved), resolved);
    } on LahgException catch (e) {
      return _failure(_runtimeDiagnostic(e, resolved), resolved);
    }
  }

  /// Compiles the `.lah` file at [file] into a complete HTML document —
  /// the file-backed counterpart of [compileDocument].
  CompilationResult compilePage(
    File file, {
    Map<Object?, Object?>? props,
    Map<Object?, Object?>? globals,
    CompilerOptions? options,
  }) {
    final resolved = optionsFor(options, filename: file.path);
    if (!file.existsSync()) {
      return _failure(
        Diagnostic(
          code: LahgErrorCodes.importNotFound,
          message: 'File not found: ${file.path}',
          severity: DiagnosticSeverity.error,
          file: file.path,
          suggestion: 'check the path, or create the file first',
        ),
        resolved,
      );
    }
    try {
      final page = _pageCompiler(resolved);
      final result = page.renderResult(
        file,
        props: props ?? const {},
        globals: globals ?? const {},
      );
      return _success(
        html: result.html,
        css: result.css,
        hydration: resolved.emitHydration ? result.hydration : null,
        warnings: result.warnings,
        options: resolved,
      );
    } on LexerException catch (e) {
      return _failure(_lexerDiagnostic(e, resolved), resolved);
    } on ParseException catch (e) {
      return _failure(_parseDiagnostic(e, resolved), resolved);
    } on LahgException catch (e) {
      return _failure(_runtimeDiagnostic(e, resolved), resolved);
    }
  }

  // -------------------------------------------------------------------------
  // Internals
  // -------------------------------------------------------------------------

  /// Resolves the effective options for one call: [overrides] replace the
  /// compiler-wide defaults field-for-field (pass a complete set when you
  /// use this), and an explicit [filename] argument always wins last.
  CompilerOptions optionsFor(CompilerOptions? overrides, {String? filename}) {
    var merged = overrides ?? _options;
    if (filename != null) merged = merged.copyWith(filename: filename);
    merged.validate();
    return merged;
  }

  CompilationResult _compileDocument(
    String source,
    CompilerOptions resolved,
    Map<Object?, Object?> globals, {
    Map<Object?, Object?> props = const {},
  }) {
    final page = _pageCompiler(resolved);
    final result = page.renderSource(
      source,
      filename: resolved.filename,
      props: props,
      globals: globals,
    );
    return _success(
      html: result.html,
      css: result.css,
      hydration: resolved.emitHydration ? result.hydration : null,
      warnings: result.warnings,
      options: resolved,
    );
  }

  PageCompiler _pageCompiler(CompilerOptions resolved) => PageCompiler(
    runtime: _runtime,
    lang: resolved.lang,
    runtimeScriptUrl: resolved.runtimeScriptUrl,
    embedHydration: resolved.emitHydration,
    titleOverride: resolved.title,
    meta: resolved.meta,
    link: resolved.link,
  );

  CompilationResult _success({
    required String html,
    required String css,
    required HydrationPayload? hydration,
    required List<String> warnings,
    required CompilerOptions options,
  }) {
    final diagnostics = <Diagnostic>[
      for (final warning in warnings) _warningDiagnostic(warning, options),
    ];
    final failed =
        diagnostics.any((d) => d.isError) ||
        (options.warningsAsErrors && diagnostics.isNotEmpty);
    if (failed) {
      // Strict mode: a warning failed the build, so no output ships.
      return CompilationResult(
        html: '',
        css: '',
        hydration: null,
        diagnostics: diagnostics,
        success: false,
        filename: options.filename,
      );
    }
    return CompilationResult(
      html: html,
      css: css,
      hydration: hydration,
      diagnostics: diagnostics,
      success: true,
      filename: options.filename,
    );
  }

  CompilationResult _failure(Diagnostic diagnostic, CompilerOptions options) =>
      CompilationResult(
        html: '',
        css: '',
        hydration: null,
        diagnostics: [diagnostic],
        success: false,
        filename: options.filename,
      );

  /// Maps a render warning to its structured form. Warnings are text today,
  /// so they are classified by content into the two warning codes.
  Diagnostic _warningDiagnostic(String message, CompilerOptions options) {
    final code = message.contains('not JSON-serializable')
        ? LahgErrorCodes.unserializableState
        : LahgErrorCodes.nonAnalyzableHandler;
    return Diagnostic(
      code: code,
      message: message,
      severity: DiagnosticSeverity.warning,
      file: options.filename,
    );
  }

  /// Converts a [LexerException] into a structured [Diagnostic].
  Diagnostic _lexerDiagnostic(LexerException e, CompilerOptions options) {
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
      file: options.filename,
      suggestion: switch (code) {
        LahgErrorCodes.unterminatedString =>
          'close the string with a matching quote',
        LahgErrorCodes.unterminatedTemplate =>
          'close the template literal with a backtick',
        _ => 'remove the unexpected character',
      },
    );
  }

  /// Converts a [ParseException] into a structured [Diagnostic].
  Diagnostic _parseDiagnostic(ParseException e, CompilerOptions options) {
    String code;
    String? expected;
    String? received;
    String? suggestion;

    if (e.message.contains('duplicate export')) {
      code = LahgErrorCodes.duplicateExport;
      suggestion = 'remove the second export of the same name';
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
    } else if (e.message.contains('missing closing tag')) {
      code = LahgErrorCodes.missingClosingTag;
      expected = e.message.replaceFirst('missing closing tag ', '');
      suggestion = 'add a closing tag </$expected>';
    } else if (e.message.contains('unexpected closing tag')) {
      code = LahgErrorCodes.unexpectedClosingTag;
      received = e.message.replaceFirst('unexpected closing tag, ', '');
      suggestion = 'check that opening and closing tags match';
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
      file: options.filename,
      expected: expected,
      received: received,
      suggestion: suggestion,
    );
  }

  /// Converts a [LahgException] into a structured [Diagnostic].
  Diagnostic _runtimeDiagnostic(LahgException e, CompilerOptions options) {
    String code;
    String? suggestion;
    if (e.message.contains('duplicate export')) {
      code = LahgErrorCodes.duplicateExport;
      suggestion = 'remove the second export of the same name';
    } else if (e.message.contains('undefined variable')) {
      code = LahgErrorCodes.undefinedVariable;
      suggestion = 'declare the variable before using it';
    } else if (e.message.contains('not a function')) {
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
      file: options.filename,
      suggestion: suggestion,
    );
  }
}
