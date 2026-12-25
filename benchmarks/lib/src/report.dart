/// Results of a run, and what changed since another one.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'measure.dart';

/// The results of one run and the machine they were taken on.
class Report {
  Report(this.metrics, {Map<String, Object?>? environment})
    : environment = environment ?? currentEnvironment();

  factory Report.read(File file) {
    final json = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
    if (json['format'] != format) {
      throw FormatException('${file.path} is not a benchmark report');
    }
    return Report([
      for (final MapEntry(:key, :value)
          in (json['metrics']! as Map<String, Object?>).entries)
        Metric.fromJson(key, value! as Map<String, Object?>),
    ], environment: json['environment']! as Map<String, Object?>);
  }

  static const int format = 1;

  final List<Metric> metrics;
  final Map<String, Object?> environment;

  static Map<String, Object?> currentEnvironment() => {
    'dart': Platform.version.split(' ').first,
    'os': Platform.operatingSystem,
    'processors': Platform.numberOfProcessors,
    'compiled': const bool.fromEnvironment('dart.vm.product'),
  };

  Map<String, Object?> toJson() => {
    'format': format,
    'environment': environment,
    'metrics': {for (final metric in metrics) metric.name: metric.toJson()},
  };

  /// Writes the report, with what [comparison] found if there was one.
  void write(File file, {List<Comparison>? comparison}) {
    file.parent.createSync(recursive: true);
    final json = {
      ...toJson(),
      if (comparison != null)
        'comparison': [for (final found in comparison) found.toJson()],
    };
    file.writeAsStringSync(
      '${const JsonEncoder.withIndent('  ').convert(json)}\n',
    );
  }
}

/// What became of one metric.
enum Verdict { improved, regressed, unchanged, added, missing }

class Comparison {
  const Comparison(
    this.name,
    this.verdict, {
    this.before,
    this.after,
    this.change,
  });

  final String name;
  final Verdict verdict;
  final Metric? before;
  final Metric? after;

  /// Relative change of the value: 0.1 is ten percent more.
  final double? change;

  Map<String, Object?> toJson() => {
    'name': name,
    'verdict': verdict.name,
    'before': ?before?.value,
    'after': ?after?.value,
    'changePercent': ?change == null ? null : (change! * 1000).round() / 10,
  };
}

/// Sizes of files are the same in every run, so a smaller difference counts.
const double sizeThreshold = 0.02;

/// Compares [after] with [before].
///
/// A difference counts only beyond [threshold] *and* beyond three times the
/// noise of the two measurements together: a value that jumps around by ten
/// percent on its own says nothing at eleven. File sizes, in KiB, count from
/// [sizeThreshold] on.
List<Comparison> compare(
  Report before,
  Report after, {
  double threshold = 0.1,
}) {
  final old = {for (final metric in before.metrics) metric.name: metric};
  final result = <Comparison>[];
  for (final metric in after.metrics) {
    final previous = old.remove(metric.name);
    if (previous == null) {
      result.add(Comparison(metric.name, Verdict.added, after: metric));
      continue;
    }
    final change = previous.value == 0
        ? 0.0
        : (metric.value - previous.value) / previous.value;
    final limit = max(
      metric.unit == 'KiB' ? min(threshold, sizeThreshold) : threshold,
      3 * (previous.noise + metric.noise),
    );
    final better = metric.higherIsBetter ? change > 0 : change < 0;
    result.add(
      Comparison(
        metric.name,
        change.abs() <= limit
            ? Verdict.unchanged
            : better
            ? Verdict.improved
            : Verdict.regressed,
        before: previous,
        after: metric,
        change: change,
      ),
    );
  }
  for (final metric in old.values) {
    result.add(Comparison(metric.name, Verdict.missing, before: metric));
  }
  return result;
}

/// [first] with the metrics of [again], a second run of some suites, where
/// those are better.
///
/// Whatever else the computer does makes a measurement worse, never better, so
/// a regression is one only when it shows in both runs.
Report confirmed(Report first, Report again) {
  final second = {for (final metric in again.metrics) metric.name: metric};
  Metric better(Metric a, Metric? b) =>
      b == null || (a.higherIsBetter ? a.value >= b.value : a.value <= b.value)
      ? a
      : b;
  return Report([
    for (final metric in first.metrics) better(metric, second[metric.name]),
  ], environment: first.environment);
}
