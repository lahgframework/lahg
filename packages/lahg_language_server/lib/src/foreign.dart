/// Finding code of an application that is neither LAH nor Dart.
library;

import 'package:lahg_compiler/lahg_compiler.dart';

import 'module.dart';

// What to do instead of each kind.
const _rename =
    'run "lahg migrate", or rename it to .lah and adapt the imports; '
    'support for it ends with 2.0';
const _page =
    'run "lahg migrate", or write it as a .lah file; '
    'support for it ends with 2.0';
const _script =
    'use cycle.state, cycle.query or cycle.action, and Dart on the server; '
    'support for it ends with 2.0';
const _thirdParty =
    'LAHG can neither check it nor end what it starts; '
    'see "Scripts of others" in docs/language.md';

/// The warning for the file at [path] when its language is not one of an
/// application: `.html`, `.jsx`, and scripts, as in the folder for static
/// files. `null` for others; stylesheets are fine.
Diagnostic? foreignFile(String path) {
  final name = path.toLowerCase();
  if (name.endsWith('.jsx')) {
    return _warning(path, null, '.jsx files are deprecated', _rename);
  }
  if (name.endsWith('.html') || name.endsWith('.htm')) {
    return _warning(path, null, 'HTML files are deprecated', _page);
  }
  if (name.endsWith('.js') || name.endsWith('.mjs') || name.endsWith('.cjs')) {
    return _warning(
      path,
      null,
      'an application has no JavaScript of its own',
      _script,
    );
  }
  return null;
}

/// Those of [foreignScripts] that are of the application, not of another site.
Iterable<Diagnostic> ownScripts(String path, ModuleNames names) =>
    foreignScripts(path, names).where((found) => found.suggestion == _script);

/// The warnings for each `<script>` in the module at [path], and for each
/// attribute that is one.
///
/// One that holds data, such as `application/ld+json`, is no code.
Iterable<Diagnostic> foreignScripts(String path, ModuleNames names) sync* {
  for (final attribute in names.scriptAttributes) {
    yield _warning(
      path,
      attribute.span,
      'an application has no JavaScript of its own, as in ${attribute.name}="…"',
      _script,
    );
  }
  for (final element in names.scripts) {
    final attributes = {
      for (final attribute in element.attributes)
        if (attribute case JsxNameAttribute(:final name, :final value))
          name.toLowerCase(): value is LiteralExpression ? value.value : null,
    };
    if (attributes['type'] case final String type when _isData(type)) continue;
    final source = attributes['src'];
    if (source is String && _isElsewhere(source)) {
      yield _warning(
        path,
        element.nameSpan,
        'script of another site: $source',
        _thirdParty,
      );
    } else {
      yield _warning(
        path,
        element.nameSpan,
        'an application has no JavaScript of its own',
        _script,
      );
    }
  }
}

bool _isData(String type) {
  final name = type.trim().toLowerCase();
  return name.endsWith('json') || name == 'speculationrules';
}

bool _isElsewhere(String address) =>
    RegExp(r'^\s*(https?:)?//', caseSensitive: false).hasMatch(address);

Diagnostic _warning(
  String file,
  SourceSpan? span,
  String message,
  String suggestion,
) => Diagnostic(
  code: LahgErrorCodes.foreignCode,
  message: message,
  severity: DiagnosticSeverity.warning,
  file: file,
  line: span?.start.line,
  column: span?.start.column,
  span: span,
  suggestion: suggestion,
);
