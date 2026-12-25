/// Memory after a lot of work: what a server keeps must not grow with the
/// number of requests it answered.
library;

import 'dart:io';

import 'fixtures.dart';
import 'measure.dart';
import 'ssr_suite.dart';

Future<List<Metric>> memorySuite() => inTemporaryFolder((folder) async {
  writePages(folder);
  final app = pagesApp(folder);
  Future<void> render(int times) async {
    for (var i = 0; i < times; i++) {
      await app.renderPageAsync(
        'views/${ssrPages[i % ssrPages.length]}.lah',
        const {},
        {'visit': '$i'},
      );
    }
  }

  // Lets the heap reach its working size first.
  await render(600);
  final before = ProcessInfo.currentRss;
  await render(1500);
  final after = ProcessInfo.currentRss;
  const mib = 1 << 20;
  return [
    Metric('memory.after-2100-renders', after / mib, 'MiB', noise: 0.05),
    Metric(
      'memory.growth-over-1500-renders',
      (after - before) / mib,
      'MiB',
      noise: 1,
    ),
  ];
});
