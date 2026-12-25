/// Taking measurements and describing them.
library;

import 'dart:async';
import 'dart:math';

/// One measured quantity.
class Metric {
  const Metric(
    this.name,
    this.value,
    this.unit, {
    this.noise = 0,
    this.higherIsBetter = false,
    this.details = const {},
  });

  Metric.fromJson(this.name, Map<String, Object?> json)
    : value = (json['value']! as num).toDouble(),
      unit = json['unit']! as String,
      noise = (json['noise'] as num? ?? 0).toDouble(),
      higherIsBetter = json['higherIsBetter'] as bool? ?? false,
      details = (json['details'] as Map?)?.cast<String, num>() ?? const {};

  /// `suite.what`, e.g. `ssr.static`.
  final String name;
  final double value;
  final String unit;

  /// Spread of the samples relative to [value]: 0.05 is five percent.
  final double noise;
  final bool higherIsBetter;

  /// Further numbers of the same measurement (`p95`, ...).
  final Map<String, num> details;

  Map<String, Object?> toJson() => {
    'value': _round(value),
    'unit': unit,
    'noise': _round(noise),
    if (higherIsBetter) 'higherIsBetter': true,
    if (details.isNotEmpty)
      'details': {
        for (final MapEntry(:key, :value) in details.entries)
          key: value is int ? value : _round(value.toDouble()),
      },
  };
}

double _round(double value) => (value * 10000).roundToDouble() / 10000;

/// The [q]-quantile of [sorted].
double quantile(List<double> sorted, double q) {
  if (sorted.isEmpty) return double.nan;
  final position = (sorted.length - 1) * q;
  final low = position.floor();
  final high = position.ceil();
  return sorted[low] + (sorted[high] - sorted[low]) * (position - low);
}

/// Describes [samples] by their median. The noise is the median distance from
/// it, which one interrupted sample does not move.
Metric summarize(String name, List<double> samples, String unit) {
  final sorted = [...samples]..sort();
  final median = quantile(sorted, 0.5);
  final distances = [for (final s in sorted) (s - median).abs()]..sort();
  return Metric(
    name,
    median,
    unit,
    noise: median == 0 ? 0 : quantile(distances, 0.5) / median,
    details: {
      'min': sorted.first,
      'p95': quantile(sorted, 0.95),
      'samples': sorted.length,
    },
  );
}

/// Microseconds one call of [body] takes.
///
/// Calls are grouped into samples of at least [sampleTime], after a warm-up.
Future<Metric> timePerCall(
  String name,
  FutureOr<void> Function() body, {
  int samples = 15,
  Duration sampleTime = const Duration(milliseconds: 60),
  Duration warmUp = const Duration(milliseconds: 300),
}) async {
  final clock = Stopwatch()..start();
  var calls = 0;
  while (clock.elapsed < warmUp || calls == 0) {
    await body();
    calls++;
  }
  final perSample = max(
    1,
    (sampleTime.inMicroseconds / (clock.elapsedMicroseconds / calls)).round(),
  );
  final taken = <double>[];
  for (var i = 0; i < samples; i++) {
    final watch = Stopwatch()..start();
    for (var call = 0; call < perSample; call++) {
      await body();
    }
    taken.add(watch.elapsedMicroseconds / perSample);
  }
  return summarize(name, taken, 'us');
}

/// Milliseconds [body] takes when it can only run once per [prepare].
Future<Metric> timeOnce<T>(
  String name,
  FutureOr<T> Function() prepare,
  FutureOr<void> Function(T prepared) body, {
  int samples = 9,
}) async {
  final taken = <double>[];
  for (var i = 0; i <= samples; i++) {
    final prepared = await prepare();
    final watch = Stopwatch()..start();
    await body(prepared);
    // The first one warms up.
    if (i > 0) taken.add(watch.elapsedMicroseconds / 1000);
  }
  return summarize(name, taken, 'ms');
}
