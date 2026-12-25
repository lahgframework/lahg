// Hydration end-to-end in the real DOM: the runtime reads the schema-v1
// payload, runs planHydration against the live document, reports every
// disagreement as data (console + data-lahg-hydration="mismatch"), and
// initializes each island from the plan's effective state — payload state
// wins any disagreement with the marker.
@TestOn('browser')
library;

import 'dart:convert';
import 'dart:js_interop';

import 'package:test/test.dart';
import 'package:web/web.dart';

import '../bin/runtime.dart' as runtime;

Element _el(String id) {
  final element = document.getElementById(id);
  if (element == null) throw StateError('missing #$id in the fixture');
  return element;
}

String _text(String id) => _el(id).textContent ?? '';

String _stateAttr(String id) => _el(id).getAttribute('data-lahg-state') ?? '';

String? _marker(String id) => _el(id).getAttribute('data-lahg-hydration');

void main() {
  setUpAll(() {
    final host = document.createElement('div');
    host.id = 'hydration-host';
    host.innerHTML =
        r'''
<div id="isl-p1" data-lahg-island="isl-p1" data-lahg-state='{"count":0,"label":"markup"}'>
  <span id="p1-count" data-lahg-bind="count">0</span>
  <span id="p1-label" data-lahg-bind="label">markup</span>
  <button id="p1-inc" data-lahg-on='{"click":["count"]}' data-lahg-update='{"count":"count + 1"}'>inc</button>
</div>
<div id="isl-p2" data-lahg-island="isl-p2" data-lahg-state='{"n":1}'>
  <span id="p2-n" data-lahg-bind="n">1</span>
</div>
<div id="isl-bad" data-lahg-island="isl-bad" data-lahg-state='{"ok":"yes"}'>
  <span id="bad-ok" data-lahg-bind="ok">yes</span>
</div>
<div id="isl-orphan" data-lahg-island="isl-orphan" data-lahg-state='{"orphan":"own"}'>
  <span id="orphan-text" data-lahg-bind="orphan">server</span>
  <button id="orphan-go" data-lahg-on='{"click":["orphan"]}' data-lahg-update='{"orphan":"\"own!\""}'>go</button>
</div>
<div id="isl-unusable" data-lahg-island="isl-unusable" data-lahg-state='{oops'>
  <span id="unusable-text" data-lahg-bind="count">server</span>
  <button id="unusable-inc" data-lahg-on='{"click":["count"]}' data-lahg-update='{"count":"count + 1"}'>inc</button>
</div>
'''
            .toJS;
    document.body!.append(host);

    // Schema-v1 payload: p1 disagrees with its marker (payload must win),
    // p2 agrees, ghost exists only in the payload, bad carries an
    // unresolvable update expression, orphan and unusable exist only in
    // the document.
    final script = document.createElement('script');
    script.setAttribute('type', 'application/json');
    script.id = '__lahg_hydration__';
    script.textContent = jsonEncode(<String, Object?>{
      'version': 1,
      'islands': <Object?>[
        <String, Object?>{
          'id': 'isl-p1',
          'component': 'P1',
          'state': <String, Object?>{'count': 7, 'label': 'payload'},
        },
        <String, Object?>{
          'id': 'isl-p2',
          'component': 'P2',
          'state': <String, Object?>{'n': 1},
        },
        <String, Object?>{
          'id': 'isl-ghost',
          'component': 'Ghost',
          'state': <String, Object?>{},
        },
        <String, Object?>{
          'id': 'isl-bad',
          'component': 'Bad',
          'state': <String, Object?>{'ok': 'yes'},
          'updates': <String, String>{'n': 'ghost + 1'},
        },
      ],
    });
    host.append(script);

    // Page load: delegated listeners + hydration plan + effects.
    runtime.main();
  });

  group('Happy path', () {
    test('an agreeing island hydrates with no mismatch marker', () {
      expect(_text('p2-n'), '1');
      expect(_marker('isl-p2'), isNull);
    });

    test('payload state wins a disagreement with the marker', () {
      // The marker said count:0/label:markup; the payload is the
      // versioned contract and is authoritative.
      expect(_text('p1-count'), '7');
      expect(_text('p1-label'), 'payload');
      expect(_marker('isl-p1'), 'mismatch');
    });

    test('the keep-alive effect rewrites the marker from payload state', () {
      expect(_stateAttr('isl-p1'), contains('"count":7'));
      expect(_stateAttr('isl-p1'), contains('"label":"payload"'));
    });

    test(
      'a hydrated island is live: a click updates through its effects',
      () async {
        (_el('p1-inc') as HTMLElement).click();
        await pumpEventQueue();

        expect(_text('p1-count'), '8');
        expect(_marker('isl-p1'), 'mismatch');
      },
    );
  });

  group('Negative', () {
    test('a payload island with no root does not disable the others', () {
      // isl-ghost has no element in the document: it is reported and
      // skipped, while every other island still hydrated.
      expect(_text('p1-count'), '8');
      expect(_text('p2-n'), '1');
      expect(_text('bad-ok'), 'yes');
    });

    test('an unresolvable payload binding marks the island but still '
        'hydrates it', () {
      // isl-bad's payload update reads `ghost`, which its state does not
      // have: one suspicious expression must not disable the island's
      // own bindings.
      expect(_text('bad-ok'), 'yes');
      expect(_marker('isl-bad'), 'mismatch');
    });

    test('a document island with an unusable marker is reported, marked, '
        'and left untouched', () async {
      // Nothing trustworthy to initialize from: the markup stays as the
      // server rendered it, and its events are no-ops (no state exists).
      expect(_text('unusable-text'), 'server');
      expect(_marker('isl-unusable'), 'mismatch');

      (_el('unusable-inc') as HTMLElement).click();
      await pumpEventQueue();

      expect(_text('unusable-text'), 'server');
    });
  });

  group('Edge cases', () {
    test('an orphan island hydrates from its own marker', () {
      // Not in the payload: its own data-lahg-state is the only source,
      // and it is reported as an orphan. The markup said "server"; the
      // marker wins — hydration applies state over the server's text.
      expect(_text('orphan-text'), 'own');
      expect(_marker('isl-orphan'), 'mismatch');
    });

    test('an orphan island is live after hydration', () async {
      (_el('orphan-go') as HTMLElement).click();
      await pumpEventQueue();

      expect(_text('orphan-text'), 'own!');
      expect(_stateAttr('isl-orphan'), contains('"orphan":"own!"'));
    });
  });

  group('Regression', () {
    test('fine-grained updates survive hydration — no full rebind', () async {
      // The old rebind would reset p1-label to its expression value; the
      // hydrated effects must touch only what read the changed key.
      _el('p1-label').textContent = 'MUTATED';

      (_el('p1-inc') as HTMLElement).click();
      await pumpEventQueue();

      expect(_text('p1-count'), '9');
      expect(_text('p1-label'), 'MUTATED');
      expect(_marker('isl-p1'), 'mismatch');
      expect(_text('p2-n'), '1');
    });
  });
}
