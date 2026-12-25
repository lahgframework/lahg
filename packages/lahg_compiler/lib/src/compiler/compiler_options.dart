/// Compilation options for [LahgCompiler].
///
/// Options are immutable value types validated eagerly: an invalid option
/// set throws [ConfigurationError] before any source is read.
///
/// ```dart
/// final compiler = LahgCompiler(options: const CompilerOptions(
///   filename: 'index.lah',
///   emitHydration: true,
///   runtimeScriptUrl: '/_lahg/runtime.js',
/// ));
/// ```
library;

import 'package:lahg_core/lahg_core.dart';

/// Tunables for one compilation.
class CompilerOptions {
  const CompilerOptions({
    this.filename = '<source>',
    this.lang = 'en',
    this.asDocument = false,
    this.emitHydration = true,
    this.runtimeScriptUrl,
    this.warningsAsErrors = false,
    this.title,
    this.meta = const <String, String>{},
    this.link = const <String, String>{},
  });

  /// Default filename used when `compile()` is called without one.
  static const String defaultFilename = '<source>';

  /// Name reported in diagnostics for string sources.
  final String filename;

  /// Value of the generated `<html lang="...">` attribute.
  final String lang;

  /// Whether `compile()` wraps its output in a complete HTML document
  /// (DOCTYPE, `<html>`, `<head>`, `<body>`) instead of returning the
  /// rendered fragment. Default `false` keeps snippet compilation
  /// backward compatible; `compileDocument()` always assembles a
  /// document regardless of this flag.
  final bool asDocument;

  /// Whether [CompilationResult.hydration] is produced for interactive
  /// pages. Static pages still get an empty payload (schema version is
  /// always present) so consumers can rely on the shape.
  final bool emitHydration;

  /// URL of the browser runtime script, e.g. `'/_lahg/runtime.js'`.
  ///
  /// When set, page assembly emits `<script defer src="...">` before
  /// `</body>`. `null` (default) emits no script tag — the host server
  /// decides how the runtime is delivered.
  final String? runtimeScriptUrl;

  /// Treat warnings as errors: a result with any warning fails.
  final bool warningsAsErrors;

  /// Explicit `<title>`; when `null` the title hoisted from the component
  /// (or the filename) is used.
  final String? title;

  /// `<meta name content>` pairs injected into `<head>`.
  final Map<String, String> meta;

  /// `<link rel=stylesheet href>` pairs injected into `<head>`.
  final Map<String, String> link;

  /// Throws [ConfigurationError] when a value is out of range or
  /// inconsistent.
  void validate() {
    if (filename.trim().isEmpty) {
      throw ConfigurationError(
        'filename must not be empty',
        code: 'LAHG_CORE1130',
      );
    }
    if (lang.trim().isEmpty) {
      throw ConfigurationError('lang must not be empty', code: 'LAHG_CORE1131');
    }
    if (runtimeScriptUrl != null && runtimeScriptUrl!.trim().isEmpty) {
      throw ConfigurationError(
        'runtimeScriptUrl must not be empty when set',
        code: 'LAHG_CORE1132',
      );
    }
    if (title != null && title!.contains('</')) {
      // A title containing a closing tag could escape <title> and inject
      // markup into <head>.
      throw ConfigurationError(
        'title must not contain "</"',
        code: 'LAHG_CORE1133',
      );
    }
    for (final entry in meta.entries) {
      if (entry.key.trim().isEmpty || entry.value.contains('<')) {
        throw ConfigurationError(
          'invalid meta tag "${entry.key}"',
          code: 'LAHG_CORE1134',
        );
      }
    }
    for (final entry in link.entries) {
      if (entry.key.trim().isEmpty || !entry.value.endsWith('.css')) {
        throw ConfigurationError(
          'link href must point to a .css file, got "${entry.value}"',
          code: 'LAHG_CORE1135',
        );
      }
    }
  }

  /// Copy with overrides, then re-validated.
  CompilerOptions copyWith({
    String? filename,
    String? lang,
    bool? asDocument,
    bool? emitHydration,
    String? runtimeScriptUrl,
    bool? warningsAsErrors,
    String? title,
    Map<String, String>? meta,
    Map<String, String>? link,
  }) {
    final next = CompilerOptions(
      filename: filename ?? this.filename,
      lang: lang ?? this.lang,
      asDocument: asDocument ?? this.asDocument,
      emitHydration: emitHydration ?? this.emitHydration,
      runtimeScriptUrl: runtimeScriptUrl ?? this.runtimeScriptUrl,
      warningsAsErrors: warningsAsErrors ?? this.warningsAsErrors,
      title: title ?? this.title,
      meta: meta ?? this.meta,
      link: link ?? this.link,
    );
    next.validate();
    return next;
  }

  @override
  bool operator ==(Object other) =>
      other is CompilerOptions &&
      other.filename == filename &&
      other.lang == lang &&
      other.asDocument == asDocument &&
      other.emitHydration == emitHydration &&
      other.runtimeScriptUrl == runtimeScriptUrl &&
      other.warningsAsErrors == warningsAsErrors &&
      other.title == title;

  @override
  int get hashCode => Object.hash(
    filename,
    lang,
    asDocument,
    emitHydration,
    runtimeScriptUrl,
    warningsAsErrors,
    title,
  );
}
