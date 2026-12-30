/// Checks whether this checkout can be released.
///
/// ```bash
/// dart run tools/check_release.dart                      # everything
/// dart run tools/check_release.dart --quick              # analysis and tests
/// dart run tools/check_release.dart --only lahg_server   # one package
/// dart run tools/check_release.dart --only tests --browsers firefox
/// ```
///
/// The exit code is 0 when everything passed, 1 when something failed, 2 for
/// wrong arguments and 3 when nothing failed but something could not be
/// checked here. Nothing is skipped without being named. Output of each step is
/// kept in `.dart_tool/check_release/`.
///
/// Needs only the Dart SDK. Test files are found by themselves: those that use
/// `package:test`, the ones for browsers, and programs that end with an exit
/// code.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

const String _usage = '''
usage: dart run tools/check_release.dart [options]

  --quick              only resolve, analyze, format and test
  --only <a,b>         only these steps (resolve, versions, format, analyze,
                       runtime, tests, build, sdk, audit) or packages
  --browsers <a,b>     browsers for the tests of the runtime: chrome (default),
                       firefox, safari
  --unreleased         changelogs may begin with "Unreleased", as between releases
  --jobs <n>           steps at the same time (default: a third of the cores)
  --help''';

const Set<String> _groups = {
  'resolve',
  'versions',
  'format',
  'analyze',
  'runtime',
  'tests',
  'build',
  'sdk',
  'audit',
};

/// Something to check. [run] answers what is wrong, or `null`.
class _Step {
  _Step(this.group, this.package, this.title, this.run);

  final String group;

  /// Name of the folder it is about, `null` for all of them.
  final String? package;
  final String title;
  final Future<_Outcome> Function(IOSink log) run;

  String get name => package == null ? title : '$package: $title';
}

enum _Status { passed, failed, notChecked }

typedef _Outcome = ({_Status status, String? detail});

const _Outcome _passed = (status: _Status.passed, detail: null);
_Outcome _failed(String detail) => (status: _Status.failed, detail: detail);
_Outcome _notChecked(String detail) =>
    (status: _Status.notChecked, detail: detail);

final String _dart = Platform.resolvedExecutable;

Future<void> main(List<String> arguments) async {
  final options = <String, String>{};
  for (var i = 0; i < arguments.length; i++) {
    final name = arguments[i];
    if (const {'--help', '--quick', '--unreleased'}.contains(name)) {
      options[name] = '';
    } else if (const {'--only', '--browsers', '--jobs'}.contains(name) &&
        i + 1 < arguments.length) {
      options[name] = arguments[++i];
    } else {
      stderr.writeln('unknown argument "$name"\n\n$_usage');
      exit(2);
    }
  }
  if (options.containsKey('--help')) {
    stdout.writeln(_usage);
    return;
  }

  // The folder above this file, so that it works from everywhere.
  final root = File.fromUri(Platform.script).parent.parent;
  final packages = _packagesOf(root);
  final only = options['--only']?.split(',').toSet();
  final known = {..._groups, ...packages.map(_nameOf)};
  final unknown = only?.difference(known) ?? const {};
  final jobs = int.tryParse(options['--jobs'] ?? '');
  if (unknown.isNotEmpty || options.containsKey('--jobs') && (jobs ?? 0) < 1) {
    stderr.writeln(
      unknown.isEmpty
          ? '--jobs needs a number'
          : 'unknown: ${unknown.join(', ')}; there are ${known.join(', ')}',
    );
    exit(2);
  }

  final browsers = (options['--browsers'] ?? 'chrome').split(',');
  final unreleased = options.containsKey('--unreleased');
  final steps = _stepsFor(root, packages, browsers, unreleased).where((step) {
    if (options.containsKey('--quick') &&
        const {'versions', 'build', 'sdk', 'audit'}.contains(step.group)) {
      return false;
    }
    if (only == null) return true;
    final groups = only.intersection(_groups);
    final names = only.difference(_groups);
    // What the wanted steps build on comes along.
    if (step.group == 'resolve') return true;
    if (step.group == 'runtime' &&
        (groups.isEmpty || groups.contains('tests'))) {
      return true;
    }
    return (groups.isEmpty || groups.contains(step.group)) &&
        (names.isEmpty || names.contains(step.package));
  }).toList();

  exitCode = await _runAll(
    root,
    steps,
    jobs ?? (Platform.numberOfProcessors ~/ 3).clamp(1, 6),
  );
}

List<Directory> _packagesOf(Directory root) =>
    [
          for (final parent in ['packages', 'examples', 'apps'])
            ...(Directory('${root.path}/$parent')
                .listSync()
                .whereType<Directory>()),
          for (final name in ['integration_test', 'benchmarks'])
            Directory('${root.path}/$name'),
        ]
        .where((folder) => File('${folder.path}/pubspec.yaml').existsSync())
        .toList()
      ..sort((a, b) => _nameOf(a).compareTo(_nameOf(b)));

String _nameOf(Directory folder) =>
    folder.uri.pathSegments.lastWhere((segment) => segment.isNotEmpty);

Future<int> _runAll(Directory root, List<_Step> steps, int jobs) async {
  final logs = Directory('${root.path}/.dart_tool/check_release');
  if (logs.existsSync()) logs.deleteSync(recursive: true);
  logs.createSync(recursive: true);
  final time = Stopwatch()..start();
  final results = <_Step, _Outcome>{};

  Future<void> run(_Step step) async {
    final started = time.elapsed;
    final file = File(
      '${logs.path}/${step.name.replaceAll(RegExp(r'[^A-Za-z0-9_.-]+'), '_')}'
      '.log',
    );
    final log = file.openWrite();
    _Outcome outcome;
    try {
      outcome = await step.run(log);
    } catch (error, stack) {
      log.writeln('$error\n$stack');
      outcome = _failed('$error');
    }
    await log.close();
    results[step] = outcome;
    final (:status, :detail) = outcome;
    final seconds = (time.elapsed - started).inSeconds;
    stdout.writeln(
      '${switch (status) {
        _Status.passed => 'ok    ',
        _Status.failed => 'FAILED',
        _Status.notChecked => 'NOT   ',
      }} ${step.name} (${seconds}s)${detail == null ? '' : ' — $detail'}',
    );
    if (status == _Status.failed) {
      final lines = file.readAsLinesSync();
      final from = lines.length > 40 ? lines.length - 40 : 0;
      stdout.writeln(lines.skip(from).map((line) => '    $line').join('\n'));
      stdout.writeln('    all of it: ${file.path}');
    }
  }

  // Dependencies first, then what tests share, then the rest side by side.
  for (final phase in [
    steps.where((step) => step.group == 'resolve'),
    steps.where((step) => step.group == 'runtime'),
    steps.where((step) => !const {'resolve', 'runtime'}.contains(step.group)),
  ]) {
    final waiting = phase.toList();
    final testing = <String>{};
    await Future.wait([
      for (var i = 0; i < jobs; i++)
        Future(() async {
          while (waiting.isNotEmpty) {
            // One package runs one kind of tests at a time: each prepares the
            // native libraries it needs in the same folder.
            final next = waiting.indexWhere(
              (step) =>
                  step.group != 'tests' || !testing.contains(step.package),
            );
            if (next < 0) {
              await Future<void>.delayed(const Duration(milliseconds: 200));
              continue;
            }
            final step = waiting.removeAt(next);
            final tests = step.group == 'tests';
            if (tests) testing.add(step.package!);
            await run(step);
            if (tests) testing.remove(step.package);
          }
        }),
    ]);
    if (results.values.any((e) => e.status == _Status.failed) &&
        phase.any((step) => step.group == 'resolve')) {
      break; // nothing else would say anything useful
    }
  }

  List<_Step> having(_Status status) => [
    for (final MapEntry(key: step, value: outcome) in results.entries)
      if (outcome.status == status) step,
  ];
  final failed = having(_Status.failed);
  final open = [
    ...having(_Status.notChecked),
    ...steps.where((step) => !results.containsKey(step)),
  ];
  stdout.writeln(
    '\n${having(_Status.passed).length} passed, ${failed.length} failed, '
    '${open.length} not checked, in ${time.elapsed.inMinutes} min '
    '${time.elapsed.inSeconds % 60} s',
  );
  for (final step in failed) {
    stdout.writeln('  failed: ${step.name}');
  }
  for (final step in open) {
    stdout.writeln(
      '  not checked: ${step.name}'
      '${results[step]?.detail == null ? '' : ' — ${results[step]!.detail}'}',
    );
  }
  return failed.isNotEmpty ? 1 : (open.isNotEmpty ? 3 : 0);
}

Iterable<_Step> _stepsFor(
  Directory root,
  List<Directory> packages,
  List<String> browsers,
  bool unreleased,
) sync* {
  for (final package in packages) {
    final name = _nameOf(package);
    yield _Step(
      'resolve',
      name,
      'dependencies',
      (log) => _run(log, package, [
        'pub',
        'get',
        // Exactly what was tested, for everything that has a lock file.
        if (File('${package.path}/pubspec.lock').existsSync())
          '--enforce-lockfile',
      ]),
    );
  }

  yield _Step('versions', null, 'versions agree', (log) async {
    final problems = _versionProblems(root, unreleased);
    problems.forEach(log.writeln);
    return problems.isEmpty ? _passed : _failed('${problems.length} problems');
  });
  yield _Step(
    'format',
    null,
    'formatting',
    (log) => _run(log, root, [
      'format',
      '--output=none',
      '--set-exit-if-changed',
      ...packages.map((package) => package.path),
      '${root.path}/tools/check_release.dart',
    ]),
  );
  for (final package in packages) {
    yield _Step(
      'analyze',
      _nameOf(package),
      'analysis',
      (log) => _run(log, package, ['analyze', '--fatal-infos']),
    );
  }

  final render = Directory('${root.path}/packages/lahg_render');
  yield _Step(
    'runtime',
    null,
    'browser runtime',
    (log) => _run(log, render, ['run', 'bin/build.dart']),
  );

  // The longest first, so that nothing long is left for the end.
  final bySize = {for (final package in packages) package: _testsOf(package)};
  final order = packages.toList()
    ..sort((a, b) => _weight(bySize[b]!).compareTo(_weight(bySize[a]!)));
  for (final package in order) {
    final name = _nameOf(package);
    final (:unit, :browser, :programs) = bySize[package]!;
    if (unit.isNotEmpty) {
      yield _Step('tests', name, 'tests', (log) async {
        final outcome = await _test(log, package, unit);
        if (outcome.status != _Status.passed) return outcome;
        final needed = switch (name) {
          'lahg_database_postgres' ||
          'lahg_db' ||
          'integration_test' => 'LAHG_TEST_POSTGRES_URL',
          _ => null,
        };
        return needed == null || Platform.environment.containsKey(needed)
            ? outcome
            : _notChecked('PostgreSQL: set $needed; everything else passed');
      });
    }
    if (programs.isNotEmpty) {
      yield _Step('tests', name, 'test programs', (log) async {
        for (final program in programs) {
          log.writeln('== $program');
          final outcome = await _run(log, package, ['run', program]);
          if (outcome.status != _Status.passed) return _failed(program);
        }
        return _passed;
      });
    }
    if (browser.isEmpty) continue;
    for (final engine in browsers) {
      yield _Step(
        'tests',
        name,
        'tests in $engine',
        (log) => _test(log, package, browser, platform: engine),
      );
    }
  }

  yield _Step(
    'build',
    null,
    'a production build is the same twice',
    (log) => _reproducible(root, log),
  );
  yield _Step(
    'sdk',
    null,
    'the SDK is the same twice',
    (log) => _sdk(root, log),
  );
  yield _Step(
    'audit',
    null,
    'known vulnerabilities',
    (log) => _audit(root, packages, log),
  );
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

typedef _Tests = ({
  List<String> unit,
  List<String> browser,
  List<String> programs,
});

int _weight(_Tests tests) =>
    tests.unit.length + tests.browser.length + tests.programs.length;

_Tests _testsOf(Directory package) {
  final folder = Directory('${package.path}/test');
  final tests = (unit: <String>[], browser: <String>[], programs: <String>[]);
  if (!folder.existsSync()) return tests;
  final files = folder.listSync(recursive: true).whereType<File>().toList()
    ..sort((a, b) => a.path.compareTo(b.path));
  for (final file in files) {
    if (!file.path.endsWith('.dart')) continue;
    final source = file.readAsStringSync();
    if (!RegExp(r'^\S.* main\(', multiLine: true).hasMatch(source)) continue;
    final path = file.path
        .substring(package.path.length + 1)
        .replaceAll(r'\', '/');
    if (!source.contains('package:test/test.dart')) {
      tests.programs.add(path);
    } else if (RegExp(
      "^@TestOn\\('(browser|chrome)'\\)",
      multiLine: true,
    ).hasMatch(source)) {
      tests.browser.add(path);
    } else {
      tests.unit.add(path);
    }
  }
  return tests;
}

/// `dart test`, saying how many tests were skipped and why.
Future<_Outcome> _test(
  StringSink log,
  Directory package,
  List<String> files, {
  String? platform,
}) async {
  // What fills the memory of a browser delays the tests beside it.
  final apart = files.where((file) => file.contains('leak')).toList();
  if (platform != null && apart.isNotEmpty && files.length > apart.length) {
    final rest = files.where((file) => !apart.contains(file)).toList();
    final outcome = await _test(log, package, rest, platform: platform);
    // Only Chrome collects garbage soon enough for them.
    return outcome.status != _Status.passed || platform != 'chrome'
        ? outcome
        : _test(log, package, apart, platform: platform);
  }
  if (platform != null && files.length > 1) {
    return _testInBrowsers(log, package, files, platform);
  }
  return _testTogether(log, package, files, platform);
}

/// Runs browser tests in several browsers at the same time, and in each of
/// them one file after another.
///
/// `dart test` loads files that run at the same time as frames of one tab.
/// These have the same `sessionStorage` and only one focus, and take both
/// from each other.
Future<_Outcome> _testInBrowsers(
  StringSink log,
  Directory package,
  List<String> files,
  String platform,
) async {
  final count = (Platform.numberOfProcessors ~/ 3).clamp(2, 4);
  final parts = [
    for (var i = 0; i < count && i < files.length; i++)
      [for (var j = i; j < files.length; j += count) files[j]],
  ];
  final results = await Future.wait([
    for (final part in parts)
      () async {
        final lines = StringBuffer();
        return (
          lines,
          await _testTogether(lines, package, part, platform, oneByOne: true),
        );
      }(),
  ]);
  // The end of the log is what is shown of a failure.
  final failed = results.where((r) => r.$2.status != _Status.passed);
  for (final (lines, _) in [
    ...results.where((r) => r.$2.status == _Status.passed),
    ...failed,
  ]) {
    log.write(lines);
  }
  if (failed.isNotEmpty) return failed.first.$2;
  final details = {for (final (_, outcome) in results) ?outcome.detail};
  return details.isEmpty
      ? _passed
      : (status: _Status.passed, detail: details.join('; '));
}

Future<_Outcome> _testTogether(
  StringSink log,
  Directory package,
  List<String> files,
  String? platform, {
  bool oneByOne = false,
}) async {
  final skipped = <String>{};
  final outcome = await _run(
    log,
    package,
    [
      'test',
      if (platform != null) ...['-p', platform],
      if (oneByOne) '--concurrency=1',
      '--reporter=expanded',
      ...files,
    ],
    onLine: (line) {
      if (line.contains('Skip:')) skipped.add(line.trim());
    },
  );
  if (outcome.status != _Status.passed || skipped.isEmpty) return outcome;
  return (status: _Status.passed, detail: skipped.join('; '));
}

// ---------------------------------------------------------------------------
// Versions
// ---------------------------------------------------------------------------

/// All packages have one version, and changelogs, constants and the release
/// notes know it.
///
/// With [unreleased], a changelog may begin with what the next version brings.
List<String> _versionProblems(Directory root, bool unreleased) {
  String read(String path) => File('${root.path}/$path').readAsStringSync();
  final problems = <String>[];
  final version = RegExp(
    r'^version: (\S+)',
    multiLine: true,
  ).firstMatch(read('packages/lahg_core/pubspec.yaml'))![1]!;

  final packages = Directory('${root.path}/packages');
  for (final package in packages.listSync().whereType<Directory>()) {
    final name = _nameOf(package);
    final pubspec = read('packages/$name/pubspec.yaml');
    if (!pubspec.contains(RegExp('^version: $version\$', multiLine: true))) {
      problems.add('$name: pubspec.yaml does not say $version');
    }
    final minor = version.split('.').take(2).join('.');
    for (final match in RegExp(
      r'^  (lahg_\w+):\s*\n(?:    .*\n)*?    version: (\S+)',
      multiLine: true,
    ).allMatches(pubspec)) {
      if (!match[2]!.startsWith('^$minor.')) {
        problems.add('$name: needs ${match[1]} ${match[2]}, not ^$version');
      }
    }
    final changelog = File('${package.path}/CHANGELOG.md');
    final latest = !changelog.existsSync()
        ? null
        : RegExp(r'^## (.+)$', multiLine: true)
              .allMatches(changelog.readAsStringSync())
              .map((match) => match[1])
              .where((heading) => !unreleased || heading != 'Unreleased')
              .firstOrNull;
    if (latest != version) {
      problems.add('$name: CHANGELOG.md begins with ${latest ?? 'nothing'}');
    }
  }
  for (final (path, constant) in [
    ('packages/lahg_core/lib/lahg_core.dart', 'lahgCoreVersion'),
    ('packages/lahg_compiler/lib/lahg_compiler.dart', 'lahgCompilerVersion'),
    ('packages/lahg_server/lib/src/security.dart', 'lahgServerVersion'),
    ('packages/lahg_cli/lib/src/version.dart', 'lahgCliVersion'),
    ('packages/lahg_language_server/lib/src/server.dart', 'this.version'),
  ]) {
    if (!read(path).contains("$constant = '$version'")) {
      problems.add('$constant is not $version');
    }
  }
  // The README lists releases only, never "Unreleased".
  final listed = RegExp(
    r'^### \[([^\]]+)\]',
    multiLine: true,
  ).firstMatch(read('README.md'))?[1];
  if (listed != version) {
    problems.add('README.md: the changelog begins with ${listed ?? 'nothing'}');
  }
  problems.addAll(_websiteVersionProblems(root, version));
  final notes = 'docs/release-notes-v$version.md';
  if (!File('${root.path}/$notes').existsSync()) problems.add('no $notes');
  return problems;
}

/// Where the website names another version of LAHG than [version]: in commands
/// that install it, and in its text. A plain "1.0.0", as in "since 1.0.0", is
/// history and may stay.
List<String> _websiteVersionProblems(Directory root, String version) {
  const content = 'apps/landing_page/content';
  final named = RegExp(
    r'(?:\bv|\blahg-sdk-|\bLAHG |\b[Vv]ersi )(\d+\.\d+\.\d+)\b',
  );
  final files = [
    File('${root.path}/$content/landing.json'),
    ...Directory('${root.path}/$content/docs').listSync().whereType<File>(),
  ]..sort((a, b) => a.path.compareTo(b.path));
  return [
    for (final file in files)
      for (final (index, line) in file.readAsLinesSync().indexed)
        if (named.allMatches(line).map((match) => match[1]!).toSet()
              ..remove(version)
            case final others when others.isNotEmpty)
          '${file.path.substring(root.path.length + 1).replaceAll(r'\', '/')}'
              ':${index + 1}: names ${others.join(', ')}',
  ];
}

// ---------------------------------------------------------------------------
// Production build
// ---------------------------------------------------------------------------

/// Builds `examples/library_app` twice from nothing and compares every file.
Future<_Outcome> _reproducible(Directory root, IOSink log) async {
  final app = Directory('${root.path}/examples/library_app');
  final outputs = ['build/check_1', 'build/check_2'];
  try {
    final files = <Map<String, List<int>>>[];
    for (final output in outputs) {
      final outcome = await _run(log, app, [
        'run',
        'lahg_cli:lahg',
        'build',
        '--strict',
        '--no-cache',
        '--out-dir',
        output,
      ]);
      if (outcome.status != _Status.passed) return outcome;
      final folder = Directory('${app.path}/$output');
      files.add({
        for (final file in folder.listSync(recursive: true).whereType<File>())
          file.path.substring(folder.path.length + 1): file.readAsBytesSync(),
      });
    }
    final [first, second] = files;
    final different = {
      for (final name in {...first.keys, ...second.keys})
        if (!_same(first[name], second[name])) name,
    };
    log.writeln('${first.length} files compared');
    different.forEach(log.writeln);
    return different.isEmpty && first.isNotEmpty
        ? _passed
        : _failed('different: ${different.join(', ')}');
  } finally {
    for (final output in outputs) {
      final folder = Directory('${app.path}/$output');
      if (folder.existsSync()) folder.deleteSync(recursive: true);
    }
  }
}

/// Packs the SDK of this platform twice; the archive stays in `build/sdk/`.
/// That it works is up to `integration_test/test/sdk_test.dart`.
Future<_Outcome> _sdk(Directory root, IOSink log) async {
  final kept = Directory('${root.path}/build/sdk');
  if (kept.existsSync()) kept.deleteSync(recursive: true);
  final again = Directory.systemTemp.createTempSync('lahg_sdk_again_');
  try {
    for (final out in [kept, again]) {
      final outcome = await _run(
        log,
        Directory('${root.path}/packages/lahg_cli'),
        ['run', 'tool/build_sdk.dart', '--out', out.absolute.path],
      );
      if (outcome.status != _Status.passed) return outcome;
    }
    final files = kept.listSync().whereType<File>().toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    for (final file in files) {
      final name = file.uri.pathSegments.last;
      final other = File('${again.path}/$name');
      if (!other.existsSync() ||
          !_same(file.readAsBytesSync(), other.readAsBytesSync())) {
        if (!name.endsWith('.tar.gz')) return _failed('$name differs');
        final first = await _unpack(file, again);
        final second = await _unpack(other, again);
        _explain(first, second, log);
        return Platform.isMacOS && _onlyTemporaryFolder(first, second)
            ? (
                status: _Status.passed,
                detail: 'but for a temporary folder Dart names in the program',
              )
            : _failed('$name differs');
      }
    }
    return files.length == 2
        ? _passed
        : _failed('expected an archive and its checksum');
  } finally {
    again.deleteSync(recursive: true);
  }
}

/// The files in [archive] by name, unpacked below [work].
Future<Map<String, List<int>>> _unpack(File archive, Directory work) async {
  final folder = work.createTempSync('unpacked_');
  archive.copySync('${folder.path}/archive');
  // A relative name: some programs take `C:` for the name of a computer.
  final result = await Process.run('tar', [
    '-xzf',
    'archive',
  ], workingDirectory: folder.path);
  if (result.exitCode != 0) throw StateError('tar: ${result.stderr}');
  return {
    for (final file in folder.listSync(recursive: true).whereType<File>())
      if (!file.path.endsWith('archive'))
        file.path
            .substring(folder.path.length + 1)
            .replaceAll(r'\', '/')
            .replaceFirst(RegExp('^[^/]*/'), ''): file
            .readAsBytesSync(),
  };
}

/// Whether two SDKs for macOS differ only in what Dart puts there: compiling
/// writes the random name of a temporary folder into the program, and its
/// signatures contain checksums of the pages with that name.
bool _onlyTemporaryFolder(
  Map<String, List<int>> first,
  Map<String, List<int>> second,
) {
  const program = 'bin/lahg', manifest = 'sdk.json';
  if (first.length != second.length) return false;
  for (final name in first.keys) {
    if (name == program || name == manifest) continue;
    if (!_same(first[name], second[name])) return false;
  }

  // The manifest: only the checksum of the program.
  String others(Map<String, List<int>> files) => utf8
      .decode(files[manifest]!)
      .replaceFirst(RegExp('"$program": "[0-9a-f]{64}"'), '');
  if (others(first) != others(second)) return false;

  final (one, two) = (first[program]!, second[program]!);
  if (one.length != two.length) return false;
  final folder = RegExp(r'/T/\w{6}/snapshot\.aot\x00');
  final names = folder.allMatches(latin1.decode(one)).toList();
  final same = folder.allMatches(latin1.decode(two)).map((e) => e.start);
  if (names.length != 1 || same.singleOrNull != names.single.start) {
    return false;
  }
  // One checksum in the signature of the compiled code, two in the one of the
  // program: SHA-256, 32 bytes each.
  var checksums = 0;
  for (var i = 0; i < one.length; i++) {
    if (one[i] == two[i]) continue;
    if (i >= names.single.start && i < names.single.end) continue;
    if (++checksums > 3) return false;
    i += 31;
  }
  return true;
}

/// Logs which files in two archives differ, where, and the texts only one has.
void _explain(
  Map<String, List<int>> first,
  Map<String, List<int>> second,
  IOSink log,
) {
  for (final name in {...first.keys, ...second.keys}) {
    final (one, two) = (first[name], second[name]);
    if (_same(one, two)) continue;
    log.writeln('$name: ${one?.length} and ${two?.length} bytes');
    if (one == null || two == null) continue;
    final at = [
      for (var i = 0; i < one.length && i < two.length; i++)
        if (one[i] != two[i]) i,
    ];
    log.writeln('  ${at.length} bytes differ, from ${at.firstOrNull}');
    // Where each run of differences begins; bytes close together are one run.
    final places = <int>[];
    var last = -100;
    for (final i in at) {
      if (i - last > 32) places.add(i);
      last = i;
    }
    String hex(List<int> bytes, int from) => bytes
        .skip(from)
        .take(16)
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join(' ');
    for (final i in places.take(6)) {
      log.writeln(
        '  at $i: ${hex(one, i)}\n  ${' ' * '$i'.length}    ${hex(two, i)}',
      );
    }
    Set<String> texts(List<int> bytes) => {
      for (final match in RegExp('[ -~]{8,}').allMatches(latin1.decode(bytes)))
        match[0]!,
    };
    final (these, those) = (texts(one), texts(two));
    for (final (sign, only) in [
      ('<', these.difference(those)),
      ('>', those.difference(these)),
    ]) {
      for (final text in only.take(6)) {
        final end = text.length < 160 ? text.length : 160;
        log.writeln('  $sign ${text.substring(0, end)}');
      }
    }
  }
}

bool _same(List<int>? a, List<int>? b) {
  if (a == null || b == null || a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

// ---------------------------------------------------------------------------
// Dependencies
// ---------------------------------------------------------------------------

/// Asks the OSV database about every version in the lock files. Only names and
/// versions of packages of pub.dev are sent.
Future<_Outcome> _audit(
  Directory root,
  List<Directory> packages,
  IOSink log,
) async {
  final used = <(String, String)>{};
  for (final package in packages) {
    final lock = File('${package.path}/pubspec.lock');
    if (!lock.existsSync()) continue;
    for (final match in RegExp(
      r'^  (\w+):\n(?:    .*\n)*?    source: (\w+)\n    version: "([^"]+)"',
      multiLine: true,
    ).allMatches(lock.readAsStringSync().replaceAll('\r\n', '\n'))) {
      if (match[2] == 'hosted') used.add((match[1]!, match[3]!));
    }
  }
  if (used.isEmpty) return _failed('no dependencies found in lock files');
  final list = used.toList();
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    final request = await client.postUrl(
      Uri.https('api.osv.dev', '/v1/querybatch'),
    );
    request.headers.contentType = ContentType.json;
    request.write(
      jsonEncode({
        'queries': [
          for (final (name, version) in list)
            {
              'package': {'name': name, 'ecosystem': 'Pub'},
              'version': version,
            },
        ],
      }),
    );
    final response = await request.close().timeout(const Duration(seconds: 30));
    final body = await utf8.decodeStream(response);
    if (response.statusCode != 200) {
      return _notChecked('api.osv.dev answered ${response.statusCode}');
    }
    final results = (jsonDecode(body) as Map)['results'] as List;
    final found = [
      for (final (i, result) in results.indexed)
        if ((result as Map)['vulns'] case final List<Object?> known
            when known.isNotEmpty)
          '${list[i].$1} ${list[i].$2}: '
              '${known.map((e) => (e! as Map)['id']).join(', ')}',
    ];
    log.writeln('${list.length} versions checked');
    found.forEach(log.writeln);
    return found.isEmpty
        ? (status: _Status.passed, detail: '${list.length} versions')
        : _failed(found.join('; '));
  } on IOException catch (error) {
    return _notChecked('api.osv.dev cannot be reached: $error');
  } on TimeoutException {
    return _notChecked('api.osv.dev does not answer');
  } finally {
    client.close(force: true);
  }
}

// ---------------------------------------------------------------------------
// Processes
// ---------------------------------------------------------------------------

Future<_Outcome> _run(
  StringSink log,
  Directory folder,
  List<String> arguments, {
  void Function(String line)? onLine,
}) async {
  log.writeln('> dart ${arguments.join(' ')}');
  final process = await Process.start(
    _dart,
    arguments,
    workingDirectory: folder.path,
  );
  await process.stdin.close();
  Future<void> copy(Stream<List<int>> output) => output
      .transform(const Utf8Decoder(allowMalformed: true))
      .transform(const LineSplitter())
      .forEach((line) {
        log.writeln(line);
        onLine?.call(line);
      });
  await Future.wait([copy(process.stdout), copy(process.stderr)]);
  final code = await process.exitCode;
  return code == 0 ? _passed : _failed('exit code $code');
}
