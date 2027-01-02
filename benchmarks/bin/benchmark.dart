/// Runs the benchmarks.
///
/// ```bash
/// dart build cli --target bin/benchmark.dart --output build
/// build/bundle/bin/benchmark                  # everything
/// build/bundle/bin/benchmark ssr http         # some suites
/// build/bundle/bin/benchmark --json out.json  # machine-readable
/// build/bundle/bin/benchmark --baseline baselines/v2.4.0.json --threshold 15
/// ```
///
/// With `--baseline` the exit code is 1 when something got slower than the
/// threshold (percent, 10 by default) and the noise allow. Suites where that
/// seems so are run a second time first, and count only if it shows again.
///
/// The browser runtime (`--runtime`) and the lahg command (`--cli`) are looked
/// for from the `benchmarks` folder on.
library;

import 'dart:convert';
import 'dart:io';

import 'package:lahg_benchmarks/lahg_benchmarks.dart';

/// Options followed by a value.
const Set<String> _options = {
  '--json',
  '--baseline',
  '--threshold',
  '--runtime',
  '--cli',
};

Future<void> main(List<String> arguments) async {
  await _run(arguments);
  await stdout.flush();
  // Whatever a suite left open must not keep the process alive.
  exit(exitCode);
}

Future<void> _run(List<String> arguments) async {
  if (arguments case ['--serve', final folder, ...final rest]) {
    return serveFixture(
      folder,
      production: rest.contains('--production'),
      clientRuntime: rest.where((e) => !e.startsWith('--')).firstOrNull,
    );
  }
  String? option(String name) {
    final index = arguments.indexOf(name);
    return index < 0 || index + 1 == arguments.length
        ? null
        : arguments[index + 1];
  }

  final wanted = <String>{};
  for (var i = 0; i < arguments.length; i++) {
    if (_options.contains(arguments[i])) {
      i++;
    } else {
      wanted.add(arguments[i]);
    }
  }
  final runtime = File(
    option('--runtime') ?? '../packages/lahg_render/build/lahg.js',
  );
  final cli = File(option('--cli') ?? '../packages/lahg_cli/bin/lahg.dart');
  final suites = <String, Future<List<Metric>?> Function()>{
    'compiler': compilerSuite,
    'ssr': ssrSuite,
    'memory': memorySuite,
    'http': httpSuite,
    'production': productionSuite,
    'streaming': streamingSuite,
    'hydration': () async => !runtime.existsSync()
        ? null
        : [
            ...runtimeSize(runtime.path),
            ...?await hydrationSuite(runtime.absolute.path),
          ],
    'build': () async =>
        cli.existsSync() ? await buildSuite(cli.absolute.path) : null,
    'weight': () async =>
        cli.existsSync() ? await weightSuite(cli.absolute.path) : null,
  };
  final unknown = wanted.difference(suites.keys.toSet());
  if (unknown.isNotEmpty) {
    stderr.writeln(
      'unknown: ${unknown.join(', ')}; suites are ${suites.keys.join(', ')}',
    );
    exitCode = 64;
    return;
  }
  final threshold = double.tryParse(option('--threshold') ?? '10');
  if (threshold == null) {
    stderr.writeln('--threshold takes a number of percent');
    exitCode = 64;
    return;
  }

  // Which suite a metric came from.
  final origin = <String, String>{};
  Future<List<Metric>> measure(Iterable<String> names) async {
    final metrics = <Metric>[];
    for (final name in names) {
      final found = await suites[name]!();
      if (found == null) {
        stdout.writeln(
          '$name: skipped (needs ${name == 'build' || name == 'weight' ? 'a Dart SDK and the lahg command' : 'Chrome and a built runtime'})',
        );
        continue;
      }
      for (final metric in found) {
        origin[metric.name] = name;
        _print(metric);
      }
      metrics.addAll(found);
    }
    return metrics;
  }

  var report = Report(
    await measure([
      for (final name in suites.keys)
        if (wanted.isEmpty || wanted.contains(name)) name,
    ]),
  );
  final json = option('--json');
  final baseline = option('--baseline');
  if (baseline == null) {
    if (json != null) report.write(File(json));
    return;
  }

  final before = Report.read(File(baseline));
  if (jsonEncode(before.environment) != jsonEncode(report.environment)) {
    stdout.writeln(
      'warning: the baseline was taken elsewhere '
      '(${before.environment}, now ${report.environment})',
    );
  }
  List<Comparison> comparison() =>
      compare(before, report, threshold: threshold / 100);
  Iterable<Comparison> regressions() =>
      comparison().where((found) => found.verdict == Verdict.regressed);
  final suspects = {for (final found in regressions()) origin[found.name]!};
  if (suspects.isNotEmpty) {
    stdout.writeln(
      '\nslower than before, so once more: ${suspects.join(', ')}',
    );
    report = confirmed(report, Report(await measure(suspects)));
  }

  stdout.writeln('\ncompared with $baseline');
  for (final found in comparison()) {
    if (found.verdict == Verdict.missing) continue;
    final change = found.change;
    stdout.writeln(
      '${found.name.padRight(40)}'
      '${change == null ? '' : '${change > 0 ? '+' : ''}${(change * 100).toStringAsFixed(1)}%'.padLeft(9)}'
      '  ${found.verdict.name}',
    );
  }
  if (json != null) report.write(File(json), comparison: comparison());
  if (regressions().isNotEmpty) exitCode = 1;
}

void _print(Metric metric) => stdout.writeln(
  '${metric.name.padRight(40)}'
  '${metric.value.toStringAsFixed(2).padLeft(12)} ${metric.unit.padRight(6)}'
  ' ±${(metric.noise * 100).toStringAsFixed(1)}%  '
  '${metric.details.entries.map((e) => '${e.key} ${e.value is int ? e.value : e.value.toStringAsFixed(2)}').join('  ')}',
);
