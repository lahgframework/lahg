// Tests for the LahgCompiler facade and structured diagnostics.
// Run with: dart run test/compiler_test.dart

import 'dart:io';

import 'package:lahg_compiler/lahg_compiler.dart';

int _failures = 0;
int _checks = 0;

void main() {
  stdout.writeln('== LahgCompiler facade');

  _section('CompilationResult');
  _compilationResult();

  _section('LahgCompiler.compile');
  _compile();

  _section('LahgCompiler.compileFile');
  _compileFile();

  _section('Structured diagnostics');
  _diagnostics();

  _section('Error codes');
  _errorCodes();

  stdout.writeln('');
  stdout.writeln('$_checks checks, $_failures failed');
  if (_failures > 0) {
    exitCode = 1;
  }
}

// ---------------------------------------------------------------------------
// CompilationResult
// ---------------------------------------------------------------------------

void _compilationResult() {
  final success = CompilationResult(
    html: '<p>ok</p>',
    diagnostics: const [],
    success: true,
  );
  _expect('success result has html', success.html, '<p>ok</p>');
  _expect('success result has no errors', success.errors.isEmpty, true);
  _expect('success result has no warnings', success.warnings.isEmpty, true);

  final failure = CompilationResult(
    html: '',
    diagnostics: const [
      Diagnostic(
        code: 'LAHG1001',
        message: 'bad',
        severity: DiagnosticSeverity.error,
      ),
    ],
    success: false,
  );
  _expect('failure result has empty html', failure.html, '');
  _expect('failure result has one error', failure.errors.length, 1);
  _expect('failure result is not success', failure.success, false);
}

// ---------------------------------------------------------------------------
// LahgCompiler.compile
// ---------------------------------------------------------------------------

void _compile() {
  final compiler = LahgCompiler();

  final ok = compiler.compile('<div><h1>Hello</h1></div>');
  _expect('compiles valid source', ok.success, true);
  _expect('produces html', ok.html, '<div><h1>Hello</h1></div>');
  _expect('no diagnostics on success', ok.diagnostics.isEmpty, true);

  final withAttrs = compiler.compile('<p class="x" id="y">text</p>');
  _expect(
    'attributes are preserved',
    withAttrs.html,
    '<p class="x" id="y">text</p>',
  );

  final nested = compiler.compile('<a><b><c>deep</c></b></a>');
  _expect('nested elements work', nested.html, '<a><b><c>deep</c></b></a>');

  final selfClosing = compiler.compile('<><br /><img src="x.png" /></>');
  _expect(
    'self-closing elements work',
    selfClosing.html,
    '<br><img src="x.png">',
  );

  final text = compiler.compile('<p>hello & world</p>');
  _expect('text content is escaped', text.html, '<p>hello &amp; world</p>');

  // Error cases
  final unclosed = compiler.compile('<div>');
  _expect('unclosed element fails', unclosed.success, false);
  _expect('unclosed element has empty html', unclosed.html, '');
  _expect(
    'unclosed element has diagnostics',
    unclosed.diagnostics.isNotEmpty,
    true,
  );

  final mismatched = compiler.compile('<div></span>');
  _expect('mismatched tag fails', mismatched.success, false);
  _expect(
    'mismatched tag has diagnostics',
    mismatched.diagnostics.isNotEmpty,
    true,
  );

  final badString = compiler.compile("<p>{'abc}</p>");
  _expect('unterminated string fails', badString.success, false);

  final undefined = compiler.compile('<p>{nope}</p>');
  _expect('undefined variable fails', undefined.success, false);
}

// ---------------------------------------------------------------------------
// LahgCompiler.compileFile
// ---------------------------------------------------------------------------

void _compileFile() {
  final compiler = LahgCompiler();

  final missing = compiler.compileFile(File('does_not_exist.lah'));
  _expect('missing file fails', missing.success, false);
  _expect('missing file has diagnostic', missing.diagnostics.length, 1);
  _expect(
    'missing file diagnostic has code',
    missing.diagnostics.first.code,
    LahgErrorCodes.importNotFound,
  );

  // Write a temp file
  final temp = File('${Directory.systemTemp.path}/compiler_test.lah');
  temp.writeAsStringSync('<p>from file</p>');
  try {
    final fromFile = compiler.compileFile(temp);
    _expect('compiles file', fromFile.success, true);
    _expect('file content is rendered', fromFile.html, '<p>from file</p>');
  } finally {
    temp.deleteSync();
  }
}

// ---------------------------------------------------------------------------
// Structured diagnostics
// ---------------------------------------------------------------------------

void _diagnostics() {
  final compiler = LahgCompiler();

  // Parse error with expected/received
  final mismatch = compiler.compile('<div></span>');
  _expect('mismatch produces error diagnostic', mismatch.errors.length, 1);
  final diag = mismatch.errors.first;
  _expect('diagnostic has code', diag.code.isNotEmpty, true);
  _expect('diagnostic has message', diag.message.isNotEmpty, true);
  _expect('diagnostic is error', diag.isError, true);
  _expect('diagnostic has line', diag.line != null, true);
  _expect('diagnostic has column', diag.column != null, true);

  // Missing closing tag
  final missing = compiler.compile('<div><p>text</p>');
  _expect(
    'missing closing tag produces error',
    missing.errors.isNotEmpty,
    true,
  );
  _expect(
    'missing closing tag code is LAHG1002',
    missing.errors.first.code,
    LahgErrorCodes.missingClosingTag,
  );

  // Undefined variable
  final undef = compiler.compile('<p>{nope}</p>');
  _expect('undefined variable produces error', undef.errors.isNotEmpty, true);
  _expect(
    'undefined variable code is LAHG1009',
    undef.errors.first.code,
    LahgErrorCodes.undefinedVariable,
  );

  // Diagnostic toString
  const sample = Diagnostic(
    code: 'LAHG1001',
    message: 'Unexpected closing tag',
    severity: DiagnosticSeverity.error,
    line: 8,
    column: 5,
    file: 'example.lah',
    expected: '</div>',
    received: '</section>',
  );
  final str = sample.toString();
  _expect('toString contains ERROR', str.contains('ERROR'), true);
  _expect('toString contains code', str.contains('LAHG1001'), true);
  _expect(
    'toString contains message',
    str.contains('Unexpected closing tag'),
    true,
  );
  _expect('toString contains location', str.contains('example.lah:8:5'), true);
  _expect('toString contains expected', str.contains('Expected: </div>'), true);
  _expect(
    'toString contains received',
    str.contains('Received: </section>'),
    true,
  );

  const warning = Diagnostic(
    code: 'LAHG2001',
    message: 'Handler cannot be derived',
    severity: DiagnosticSeverity.warning,
  );
  _expect(
    'warning toString contains WARNING',
    warning.toString().contains('WARNING'),
    true,
  );
  _expect('warning is not error', warning.isError, false);
}

// ---------------------------------------------------------------------------
// Error codes
// ---------------------------------------------------------------------------

void _errorCodes() {
  _expect(
    'unexpectedClosingTag code',
    LahgErrorCodes.unexpectedClosingTag,
    'LAHG1001',
  );
  _expect(
    'missingClosingTag code',
    LahgErrorCodes.missingClosingTag,
    'LAHG1002',
  );
  _expect(
    'unexpectedTokenInJsx code',
    LahgErrorCodes.unexpectedTokenInJsx,
    'LAHG1003',
  );
  _expect(
    'unterminatedString code',
    LahgErrorCodes.unterminatedString,
    'LAHG1004',
  );
  _expect(
    'unterminatedTemplate code',
    LahgErrorCodes.unterminatedTemplate,
    'LAHG1005',
  );
  _expect(
    'unexpectedCharacter code',
    LahgErrorCodes.unexpectedCharacter,
    'LAHG1006',
  );
  _expect('unexpectedToken code', LahgErrorCodes.unexpectedToken, 'LAHG1007');
  _expect('expectedToken code', LahgErrorCodes.expectedToken, 'LAHG1008');
  _expect(
    'undefinedVariable code',
    LahgErrorCodes.undefinedVariable,
    'LAHG1009',
  );
  _expect('notAFunction code', LahgErrorCodes.notAFunction, 'LAHG1010');
  _expect(
    'missingDefaultExport code',
    LahgErrorCodes.missingDefaultExport,
    'LAHG1011',
  );
  _expect(
    'invalidAssignmentTarget code',
    LahgErrorCodes.invalidAssignmentTarget,
    'LAHG1012',
  );
  _expect(
    'unsupportedFeature code',
    LahgErrorCodes.unsupportedFeature,
    'LAHG1013',
  );
  _expect('importNotFound code', LahgErrorCodes.importNotFound, 'LAHG1014');
  _expect('exportNotFound code', LahgErrorCodes.exportNotFound, 'LAHG1015');
  _expect(
    'nonAnalyzableHandler code',
    LahgErrorCodes.nonAnalyzableHandler,
    'LAHG2001',
  );
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

void _section(String name) {
  stdout.writeln('');
  stdout.writeln('== $name');
}

void _expect(String name, Object? actual, Object? expected) {
  _checks++;
  final pass = _deepEquals(actual, expected);
  if (pass) {
    stdout.writeln('PASS $name');
  } else {
    _failures++;
    stdout.writeln('FAIL $name');
    stdout.writeln('  expected: $expected');
    stdout.writeln('  actual:   $actual');
  }
}

bool _deepEquals(Object? a, Object? b) {
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!_deepEquals(a[i], b[i])) return false;
    }
    return true;
  }
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final key in a.keys) {
      if (!b.containsKey(key)) return false;
      if (!_deepEquals(a[key], b[key])) return false;
    }
    return true;
  }
  return a == b;
}
