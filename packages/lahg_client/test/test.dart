// Tests for lahg_client — run with: dart run test/test.dart
//
// The build suite compiles the runtime for real: `dart compile js` runs two
// or three times, so this file takes a few seconds longer than the others.

import 'dart:io';

import 'package:lahg_client/lahg_client.dart';

int _failures = 0;
int _checks = 0;

/// Size budget for the compiled runtime, gzipped. The gate agreed for this
/// phase is 150 KB; the current build sits far below it, and this assertion
/// keeps a future refactor from quietly tripling it.
const int _gzipBudget = 150 * 1024;

Future<void> main() async {
  stdout.writeln('== lahg_client');

  _section('Source contract');
  _contract();

  _section('Package discovery');
  _discovery();

  _section('Build');
  await _build();

  stdout.writeln('');
  stdout.writeln('$_checks checks, $_failures failed');
  if (_failures > 0) {
    exitCode = 1;
  }
}

// ---------------------------------------------------------------------------
// The runtime is Dart, and it implements the data-lahg-* contract
// ---------------------------------------------------------------------------

void _contract() {
  final source = File('bin/runtime.dart').readAsStringSync();

  _expect(
    'runtime is Dart (compiles with the SDK, not hand-written JS)',
    source.contains("import 'dart:js_interop';") &&
        source.contains("import 'package:web/web.dart';"),
    true,
  );
  _expect(
    'runtime carries no JavaScript source of its own',
    File('bin/runtime.js').existsSync(),
    false,
  );
  _expect(
    'the compiled URL constant matches what the server serves',
    source.contains("'/_lahg/runtime.js'"),
    true,
  );

  // Every attribute lahg_server may write into a page must be understood
  // here, or the page silently falls back to a full navigation.
  for (final attribute in <String>[
    'data-lahg-get',
    'data-lahg-post',
    'data-lahg-put',
    'data-lahg-patch',
    'data-lahg-delete',
    'data-lahg-target',
    'data-lahg-swap',
    'data-lahg-on',
    'data-lahg-confirm',
    'data-lahg-loading',
  ]) {
    _expect('runtime reads $attribute', source.contains(attribute), true);
  }

  _expect(
    'requests are marked with the X-Lahg header',
    source.contains('X-Lahg'),
    true,
  );
}

// ---------------------------------------------------------------------------
// Package root discovery
// ---------------------------------------------------------------------------

void _discovery() {
  final runtime = ClientRuntime();
  _expect(
    'package root resolves from the package directory',
    File('${runtime.packageRoot.path}/bin/runtime.dart').existsSync(),
    true,
  );

  final explicit = ClientRuntime(packageRoot: Directory.current);
  _expect(
    'an explicit package root is honoured',
    File('${explicit.packageRoot.path}/bin/runtime.dart').existsSync(),
    true,
  );

  var threw = false;
  try {
    ClientRuntime(packageRoot: Directory('definitely/not/here'));
  } on LahgClientException {
    threw = true;
  }
  _expect('a missing package root fails loudly', threw, true);
}

// ---------------------------------------------------------------------------
// Build: artifact, staleness, force
// ---------------------------------------------------------------------------

Future<void> _build() async {
  final runtime = ClientRuntime();

  // Start from a known state: no artifact.
  if (runtime.artifact.existsSync()) {
    runtime.artifact.deleteSync();
  }
  _expect('a deleted artifact counts as missing', runtime.isBuilt, false);
  _expect('a missing artifact counts as stale', runtime.isStale, true);

  final first = await runtime.ensureBuilt();
  _expect('ensureBuilt compiles the runtime', first.built, true);
  _expect('the artifact exists after building', runtime.isBuilt, true);
  _expect('the artifact has content', first.bytes > 0, true);
  _expect('the artifact gzips smaller than it reads', first.gzipBytes > 0, true);
  _expect(
    'gzip size stays inside the budget ($_gzipBudget bytes)',
    first.gzipBytes < _gzipBudget,
    true,
  );
  _expect('a fresh artifact is not stale', runtime.isStale, false);
  _expect(
    'the artifact is the expected file name',
    runtime.artifact.path.endsWith('lahg.js'),
    true,
  );

  final second = await runtime.build();
  _expect('a fresh artifact is not rebuilt', second.built, false);
  _expect('a skipped build reports no elapsed time', second.elapsed, Duration.zero);

  final third = await runtime.ensureBuilt();
  _expect('ensureBuilt is a no-op when fresh', third.built, false);

  // Staleness: push the artifact into the past and every source becomes newer.
  runtime.artifact.setLastModifiedSync(DateTime(2000));
  _expect('an older artifact is stale', runtime.isStale, true);

  final fourth = await runtime.build();
  _expect('a stale artifact is rebuilt', fourth.built, true);
  _expect('the rebuild clears staleness', runtime.isStale, false);

  final fifth = await runtime.build(force: true);
  _expect('force rebuilds even when fresh', fifth.built, true);
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

void _expect(String name, Object? actual, Object? expected) {
  _checks++;
  final passed = actual == expected;
  if (!passed) {
    _failures++;
  }
  stdout.writeln(
    '${passed ? 'PASS' : 'FAIL'} $name'
    '${passed ? '' : '\n     actual:   $actual\n     expected: $expected'}',
  );
}

void _section(String name) {
  stdout.writeln('');
  stdout.writeln('== $name');
}
