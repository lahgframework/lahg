/// Bringing a page of fifty islands to life, measured inside Chrome.
library;

import 'dart:io';

import 'chrome.dart';
import 'fixtures.dart';
import 'http_suite.dart';
import 'measure.dart';

/// Runs before the page's own scripts: counts listeners and DOM changes, and
/// notes when parsing ended and when the last island was bound.
const String _probe = '''
(() => {
  const probe = window.__probe = {listeners: 0, mutations: 0, parsed: 0, hydrated: 0};
  const add = EventTarget.prototype.addEventListener;
  EventTarget.prototype.addEventListener = function (...args) {
    probe.listeners++;
    return add.apply(this, args);
  };
  add.call(document, 'readystatechange', () => {
    if (document.readyState !== 'interactive') return;
    probe.parsed = performance.now();
    new MutationObserver((records) => {
      probe.mutations += records.length;
      if (records.some((r) => r.attributeName === 'data-lahg-hydrate-status')) {
        probe.hydrated = performance.now();
      }
    }).observe(document, {subtree: true, attributes: true, childList: true, characterData: true});
  });
})()
''';

/// `null` without a Chrome. [clientRuntime] is the compiled browser runtime.
Future<List<Metric>?> hydrationSuite(String clientRuntime) async {
  final executable = findChrome();
  if (executable == null) return null;
  return inTemporaryFolder((folder) async {
    writePages(folder);
    final server = await FixtureServer.start(
      folder,
      clientRuntime: clientRuntime,
    );
    final chrome = await Chrome.launch(executable);
    try {
      await chrome.send('Page.enable');
      await chrome.send('Page.addScriptToEvaluateOnNewDocument', {
        'source': _probe,
      });
      final url = 'http://127.0.0.1:${server.port}/islands';
      final durations = <double>[];
      final heaps = <double>[];
      var last = const <String, Object?>{};
      for (var i = 0; i < 14; i++) {
        await chrome.send('Page.navigate', {'url': '$url?n=$i'});
        await chrome.until(
          "location.search === '?n=$i' && window.__probe?.hydrated > 0 && "
          "!document.querySelector('[data-lahg-island]:not([data-lahg-hydrate-status=hydrated])')",
        );
        await chrome.send('HeapProfiler.collectGarbage');
        last =
            (await chrome.eval(
                  '({...window.__probe, '
                  "islands: document.querySelectorAll('[data-lahg-island]').length, "
                  'heap: performance.memory.usedJSHeapSize})',
                ))!
                as Map<String, Object?>;
        // The first two fill the browser's caches.
        if (i < 2) continue;
        durations.add(
          (last['hydrated']! as num).toDouble() - (last['parsed']! as num),
        );
        heaps.add((last['heap']! as num) / (1 << 20));
      }
      final time = summarize('hydration.islands-page', durations, 'ms');
      return [
        Metric(
          time.name,
          time.value,
          time.unit,
          noise: time.noise,
          details: {
            ...time.details,
            for (final key in ['islands', 'listeners', 'mutations'])
              key: last[key]! as num,
          },
        ),
        summarize('hydration.heap', heaps, 'MiB'),
      ];
    } finally {
      await chrome.close();
      await server.stop();
    }
  });
}

/// Bytes of the browser runtime, raw and compressed.
List<Metric> runtimeSize(String clientRuntime) {
  final bytes = File(clientRuntime).readAsBytesSync();
  return [
    Metric('size.runtime', bytes.length / 1024, 'KiB'),
    Metric('size.runtime-gzip', gzip.encode(bytes).length / 1024, 'KiB'),
  ];
}
