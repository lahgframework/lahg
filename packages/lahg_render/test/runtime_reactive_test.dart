// Reactive rendering in the real DOM: the client runtime creates one
// [Effect] per binding element, so a state write re-runs exactly the
// bindings that read the changed key and nothing else — the fine-grained
// update path that replaced the old full-island rebind.
//
// The runtime's `main()` is called once after the markup exists, exactly
// like a page load: listeners register, islands bind, effects run their
// hydration pass synchronously.
@TestOn('browser')
library;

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

void main() {
  setUpAll(() {
    final host = document.createElement('div');
    host.id = 'reactive-host';
    host.innerHTML =
        r'''
<div id="isl-a" data-lahg-island="island-a" data-lahg-state='{"count":0,"label":"idle"}'>
  <span id="a-count" data-lahg-bind="count">0</span>
  <span id="a-label" data-lahg-bind="label">idle</span>
  <button id="a-inc" data-lahg-on='{"click":["count"]}' data-lahg-update='{"count":"count + 1"}'>inc</button>
  <button id="a-same" data-lahg-on='{"click":["label"]}' data-lahg-update='{"label":"idle"}'>same</button>
</div>
<div id="isl-b" data-lahg-island="island-b" data-lahg-state='{"count":0}'>
  <span id="b-count" data-lahg-bind="count">0</span>
  <button id="b-inc" data-lahg-on='{"click":["count"]}' data-lahg-update='{"count":"count + 1"}'>inc</button>
  <div id="isl-b2" data-lahg-island="island-b2" data-lahg-state='{"count":100}'>
    <span id="b2-count" data-lahg-bind="count">100</span>
    <button id="b2-inc" data-lahg-on='{"click":["count"]}' data-lahg-update='{"count":"count + 1"}'>inc</button>
  </div>
</div>
<div id="isl-c" data-lahg-island="island-c" data-lahg-state='{oops'>
  <span id="c-text" data-lahg-bind="count">static</span>
  <button id="c-inc" data-lahg-on='{"click":["count"]}' data-lahg-update='{"count":"count + 1"}'>inc</button>
</div>
<div id="isl-d" data-lahg-island="island-d" data-lahg-state='{"count":0}'>
  <span id="d-count" data-lahg-bind="count">0</span>
  <button id="d-bad" data-lahg-on='{"click":["count"]}' data-lahg-update='{"count":"count +"}'>bad</button>
</div>
<div id="isl-e" data-lahg-island="island-e" data-lahg-state='{}'>
  <span id="e-missing" data-lahg-bind="missing">markup</span>
  <button id="e-set" data-lahg-on='{"click":["missing"]}' data-lahg-update='{"missing":"\"fresh\""}'>set</button>
</div>
<button id="x-loose" data-lahg-on='{"click":["k"]}' data-lahg-update='{"k":"1"}'>loose</button>
'''
            .toJS;
    document.body!.append(host);
    // Page load: register delegated listeners and bind every island.
    runtime.main();
  });

  group('Happy path', () {
    test('islands bind their initial state synchronously at load', () {
      expect(_text('a-count'), '0');
      expect(_text('a-label'), 'idle');
      expect(_text('b-count'), '0');
      expect(_text('b2-count'), '100');
    });

    test('a click write re-runs the binding that read the key', () async {
      (_el('a-inc') as HTMLElement).click();
      await pumpEventQueue();

      expect(_text('a-count'), '1');
      expect(_text('a-label'), 'idle');
    });

    test(
      'the keep-alive effect rewrites data-lahg-state from the live map',
      () async {
        // The previous test left count at 1; the attribute must have followed.
        expect(_stateAttr('isl-a'), contains('"count":1'));
        expect(_stateAttr('isl-a'), contains('"label":"idle"'));
      },
    );
  });

  group('Negative', () {
    test(
      'a corrupt state island gets no effects and its click is a no-op',
      () async {
        expect(_text('c-text'), 'static');

        (_el('c-inc') as HTMLElement).click();
        await pumpEventQueue();

        // The state could never be parsed: no effects exist to run, and the
        // event path re-parses, fails, and returns without touching the DOM.
        expect(_text('c-text'), 'static');
      },
    );

    test('a broken update expression leaves the state untouched', () async {
      (_el('d-bad') as HTMLElement).click();
      await pumpEventQueue();

      expect(_text('d-count'), '0');
      expect(_stateAttr('isl-d'), contains('"count":0'));
    });

    test(
      'an island handler with no island root does nothing and throws not',
      () async {
        (_el('x-loose') as HTMLElement).click();
        await pumpEventQueue();

        // Reaching the assertion at all means the delegated route returned
        // cleanly instead of throwing out of the event listener.
        expect(_el('x-loose'), isNotNull);
      },
    );
  });

  group('Edge cases', () {
    test('a binding whose key is missing keeps the server text', () {
      // The evaluator rejects a name that is not island state: the bind
      // effect fails, is warned, and leaves the server-rendered text in
      // place instead of blanking the element.
      expect(_text('e-missing'), 'markup');
    });

    test('a same-value write wakes nothing', () async {
      // Simulate content the runtime must not clobber: if the label
      // effect re-ran, it would reset this text to "idle".
      _el('a-label').textContent = 'MUTATED';

      (_el('a-same') as HTMLElement).click();
      await pumpEventQueue();

      expect(_text('a-label'), 'MUTATED');
      expect(_text('a-count'), '1'); // count untouched by this click
    });
  });

  group('Regression', () {
    test(
      'only bindings that read the changed key re-run — no full rebind',
      () async {
        // The old `_rebind` re-applied every binding in the island on each
        // event, which would reset a-label to "idle". The fine-grained path
        // must leave it alone while still updating a-count.
        _el('a-label').textContent = 'MUTATED';

        (_el('a-inc') as HTMLElement).click();
        await pumpEventQueue();

        expect(_text('a-count'), '2'); // was 1 from the happy-path test
        expect(_text('a-label'), 'MUTATED');
      },
    );

    test('a nested island never binds with its parent island state', () async {
      // Both islands read the key "count". If the parent's binding pass
      // claimed the child's span, the parent's write would overwrite the
      // child's value (100) with the parent's (1).
      (_el('b-inc') as HTMLElement).click();
      await pumpEventQueue();

      expect(_text('b-count'), '1');
      expect(_text('b2-count'), '100');

      // And the child stays independent in the other direction.
      (_el('b2-inc') as HTMLElement).click();
      await pumpEventQueue();

      expect(_text('b-count'), '1');
      expect(_text('b2-count'), '101');
    });

    test('a failed binding recovers when its key appears in state', () async {
      // The missing-key binding failed at load but kept its dependency
      // (a failed run still subscribes via containsKey), so writing the
      // key wakes it and the element finally renders the state value.
      expect(_text('e-missing'), 'markup');

      (_el('e-set') as HTMLElement).click();
      await pumpEventQueue();

      expect(_text('e-missing'), 'fresh');
    });

    test(
      'island state survives across events without re-parsing markup',
      () async {
        // Two more writes on the same island across separate events: the
        // live ReactiveState (not the attribute) is the source of truth.
        (_el('a-inc') as HTMLElement).click();
        (_el('a-inc') as HTMLElement).click();
        await pumpEventQueue();

        expect(_text('a-count'), '4');
        expect(_stateAttr('isl-a'), contains('"count":4'));
      },
    );
  });
}
