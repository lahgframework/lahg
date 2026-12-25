/// The arithmetic behind the numbers, and one small real run.
library;

import 'dart:convert';
import 'dart:io';

import 'package:lahg_benchmarks/lahg_benchmarks.dart';
import 'package:test/test.dart';

Report _report(List<Metric> metrics) => Report(metrics, environment: const {});

Verdict _verdict(Metric before, Metric after, {double threshold = 0.1}) =>
    compare(
      _report([before]),
      _report([after]),
      threshold: threshold,
    ).single.verdict;

void main() {
  test('quantiles lie between the samples', () {
    expect(quantile([1, 2, 3, 4], 0.5), 2.5);
    expect(quantile([1, 2, 3, 4], 0), 1);
    expect(quantile([1, 2, 3, 4], 1), 4);
    expect(quantile([7], 0.95), 7);
    expect(quantile([], 0.5), isNaN);
  });

  test('one interrupted sample changes neither the value nor the noise', () {
    final metric = summarize('a', [10, 11, 9, 10, 500], 'ms');
    expect(metric.value, 10);
    expect(metric.noise, closeTo(0.1, 1e-9));
    expect(metric.details['min'], 9);
    expect(metric.details['samples'], 5);
  });

  group('a comparison', () {
    test('counts what is beyond the threshold, in the right direction', () {
      const before = Metric('a', 100, 'ms');
      expect(_verdict(before, const Metric('a', 109, 'ms')), Verdict.unchanged);
      expect(_verdict(before, const Metric('a', 112, 'ms')), Verdict.regressed);
      expect(_verdict(before, const Metric('a', 88, 'ms')), Verdict.improved);
      expect(
        _verdict(before, const Metric('a', 112, 'ms'), threshold: 0.2),
        Verdict.unchanged,
      );
      const rate = Metric('a', 100, 'req/s', higherIsBetter: true);
      expect(
        _verdict(rate, const Metric('a', 80, 'req/s', higherIsBetter: true)),
        Verdict.regressed,
      );
    });

    test('does not mistake noise for a change', () {
      const before = Metric('a', 100, 'ms', noise: 0.04);
      expect(
        _verdict(before, const Metric('a', 120, 'ms', noise: 0.04)),
        Verdict.unchanged,
      );
      expect(
        _verdict(before, const Metric('a', 130, 'ms', noise: 0.04)),
        Verdict.regressed,
      );
    });

    test('is stricter with file sizes', () {
      const before = Metric('size', 100, 'KiB');
      expect(
        _verdict(before, const Metric('size', 101, 'KiB')),
        Verdict.unchanged,
      );
      expect(
        _verdict(before, const Metric('size', 103, 'KiB')),
        Verdict.regressed,
      );
    });

    test('names what is new and what is gone', () {
      final found = compare(
        _report([const Metric('old', 1, 'ms')]),
        _report([const Metric('new', 1, 'ms')]),
      );
      expect(
        [for (final c in found) (c.name, c.verdict)],
        [('new', Verdict.added), ('old', Verdict.missing)],
      );
    });

    test('believes a regression only when it shows twice', () {
      final before = _report([
        const Metric('time', 100, 'ms'),
        const Metric('rate', 100, 'req/s', higherIsBetter: true),
        const Metric('real', 100, 'ms'),
      ]);
      final first = _report([
        const Metric('time', 150, 'ms'),
        const Metric('rate', 60, 'req/s', higherIsBetter: true),
        const Metric('real', 150, 'ms'),
      ]);
      final again = _report([
        const Metric('time', 101, 'ms'),
        const Metric('rate', 99, 'req/s', higherIsBetter: true),
        const Metric('real', 148, 'ms'),
      ]);
      expect(
        [
          for (final c in compare(before, confirmed(first, again)))
            (c.name, c.verdict),
        ],
        [
          ('time', Verdict.unchanged),
          ('rate', Verdict.unchanged),
          ('real', Verdict.regressed),
        ],
      );
    });
  });

  test('a report survives being written and read', () {
    final folder = Directory.systemTemp.createTempSync('lahg_report_');
    addTearDown(() => folder.deleteSync(recursive: true));
    final file = File('${folder.path}/sub/report.json');
    final report = Report([
      const Metric(
        'a.b',
        12.5,
        'req/s',
        noise: 0.02,
        higherIsBetter: true,
        details: {'p95': 3.25, 'samples': 5},
      ),
    ]);
    report.write(
      file,
      comparison: compare(
        _report([const Metric('a.b', 10, 'req/s', higherIsBetter: true)]),
        report,
      ),
    );
    final read = Report.read(file);
    expect(read.toJson(), report.toJson());
    final json = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
    expect(json['comparison'], [
      {
        'name': 'a.b',
        'verdict': 'improved',
        'before': 10,
        'after': 12.5,
        'changePercent': 25,
      },
    ]);
    file.writeAsStringSync('{"format": 99}');
    expect(() => Report.read(file), throwsFormatException);
  });

  test('stored baselines can be read', () {
    final files = Directory('baselines').listSync().whereType<File>();
    expect(files, isNotEmpty);
    for (final file in files) {
      expect(Report.read(file).metrics, isNotEmpty, reason: file.path);
    }
  });

  test('every page of the fixtures renders', () async {
    await inTemporaryFolder((folder) async {
      writePages(folder);
      final app = pagesApp(folder);
      for (final page in ssrPages) {
        final html = await app.renderPageAsync(
          'views/$page.lah',
          const {},
          const {},
        );
        expect(html, contains('</html>'), reason: page);
      }
    });
  });

  test('streaming sends its first byte before the data is there', () async {
    final metrics = {
      for (final metric in await streamingSuite()) metric.name: metric.value,
    };
    expect(
      metrics['streaming.streamed-first-byte'],
      lessThan(metrics['streaming.waiting-first-byte']!),
    );
  });
}
