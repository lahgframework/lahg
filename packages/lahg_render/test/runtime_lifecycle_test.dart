@TestOn('browser')
library;

import 'dart:async';
import 'dart:js_interop';

import 'package:test/test.dart';
import 'package:web/web.dart';

import '../bin/runtime.dart' as runtime;

Element _el(String id) => document.getElementById(id)!;
String _text(String id) => _el(id).textContent ?? '';

Future<void> _settle() async {
  await pumpEventQueue();
  await Future<void>.delayed(Duration.zero);
  await pumpEventQueue();
}

void main() {
  setUpAll(() async {
    final host = document.createElement('div');
    host.id = 'lifecycle-host';
    host.innerHTML =
        r'''
<div id="isl-a" data-lahg-island="isl-a" data-lahg-state='{"count":0}'>
  <button id="a-inc" data-lahg-on='{"click":["count"]}' data-lahg-update='{"count":"count + 1"}'>+</button>
  <span id="a-count" data-lahg-bind="count">0</span>
</div>

<div id="isl-b" data-lahg-island="isl-b" data-lahg-state='{"count":0}'>
  <button id="b-inc" data-lahg-on='{"click":["count"]}' data-lahg-update='{"count":"count + 1"}'>+</button>
  <span id="b-count" data-lahg-bind="count">0</span>
</div>

<div id="isl-pending" data-lahg-island="isl-pending" data-lahg-hydrate="interaction" data-lahg-state='{"count":0}'>
  <button id="p-inc" data-lahg-on='{"click":["count"]}' data-lahg-update='{"count":"count + 1"}'>+</button>
  <span id="p-count" data-lahg-bind="count">0</span>
</div>
'''
            .toJS;
    document.body!.append(host);
    runtime.main();
    await _settle();
  });

  group('Gap 8 island lifecycle/disposal', () {
    test('disposeIsland stops reactive updates for that island', () async {
      (_el('a-inc') as HTMLElement).click();
      await _settle();
      expect(_text('a-count'), '1');

      runtime.disposeIsland('isl-a');

      (_el('a-inc') as HTMLElement).click();
      await _settle();
      // DOM should remain at last rendered value; no further reactive binding updates.
      expect(_text('a-count'), '1');
    });

    test('disposing one island does not break another island', () async {
      (_el('b-inc') as HTMLElement).click();
      await _settle();
      expect(_text('b-count'), '1');
      (_el('b-inc') as HTMLElement).click();
      await _settle();
      expect(_text('b-count'), '2');
    });

    test('disposeIsland is safe for unknown id', () {
      runtime.disposeIsland('nope-missing');
      runtime.disposeIsland('isl-a'); // already disposed
    });

    test(
      'disposed pending island does not hydrate on later interaction',
      () async {
        final root = _el('isl-pending');
        expect(
          root.getAttribute('data-lahg-hydrate-status'),
          'pending:interaction',
        );
        runtime.disposeIsland('isl-pending');
        root.dispatchEvent(Event('pointerdown'));
        await _settle();
        // should not become hydrated/bound
        expect(
          root.getAttribute('data-lahg-hydrate-status'),
          'pending:interaction',
        );
        expect(_text('p-count'), '0');
      },
    );
  });
}
