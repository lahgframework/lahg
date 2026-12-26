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
    host.id = 'strategy-host';
    host.innerHTML =
        r'''
<div id="isl-imm" data-lahg-island="isl-imm" data-lahg-state='{"count":0}'>
  <button id="imm-inc" data-lahg-on='{"click":["count"]}' data-lahg-update='{"count":"count + 1"}'>+</button>
  <span id="imm-count" data-lahg-bind="count">0</span>
</div>

<div id="isl-idle" data-lahg-island="isl-idle" data-lahg-hydrate="idle" data-lahg-state='{"count":0}'>
  <button id="idle-inc" data-lahg-on='{"click":["count"]}' data-lahg-update='{"count":"count + 1"}'>+</button>
  <span id="idle-count" data-lahg-bind="count">0</span>
</div>

<div id="isl-vis" data-lahg-island="isl-vis" data-lahg-hydrate="visibility" data-lahg-state='{"count":0}' style="margin-top:4px">
  <button id="vis-inc" data-lahg-on='{"click":["count"]}' data-lahg-update='{"count":"count + 1"}'>+</button>
  <span id="vis-count" data-lahg-bind="count">0</span>
</div>

<div id="isl-int" data-lahg-island="isl-int" data-lahg-hydrate="interaction" data-lahg-state='{"count":0}'>
  <button id="int-inc" data-lahg-on='{"click":["count"]}' data-lahg-update='{"count":"count + 1"}'>+</button>
  <span id="int-count" data-lahg-bind="count">0</span>
</div>

<div id="isl-unknown" data-lahg-island="isl-unknown" data-lahg-hydrate="banana" data-lahg-state='{"count":0}'>
  <button id="unk-inc" data-lahg-on='{"click":["count"]}' data-lahg-update='{"count":"count + 1"}'>+</button>
  <span id="unk-count" data-lahg-bind="count">0</span>
</div>
'''
            .toJS;
    // Suites run in frames of one page, one below the other: this one has to be
    // where it is seen for "visibility" to happen.
    (window.frameElement as HTMLElement?)?.style
      ?..position = 'fixed'
      ..top = '0';
    document.body!.append(host);
    runtime.main();
    await _settle();
  });

  group('Gap 7 hydration strategies', () {
    test('immediate (default) hydrates on startup', () async {
      expect(
        _el('isl-imm').getAttribute('data-lahg-hydrate-status'),
        'hydrated',
      );
      (_el('imm-inc') as HTMLElement).click();
      await _settle();
      expect(_text('imm-count'), '1');
    });

    test('idle hydrates after idle/timer without interaction', () async {
      // idle uses Future.delayed(Duration.zero) fallback.
      await _settle();
      expect(
        _el('isl-idle').getAttribute('data-lahg-hydrate-status'),
        'hydrated',
      );
      (_el('idle-inc') as HTMLElement).click();
      await _settle();
      expect(_text('idle-count'), '1');
    });

    test('visibility hydrates when element is visible', () async {
      // Element is in document flow; IntersectionObserver should report it.
      // Give it a moment for observer callback.
      for (var i = 0; i < 10; i++) {
        if (_el('isl-vis').getAttribute('data-lahg-hydrate-status') ==
            'hydrated') {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await pumpEventQueue();
      }
      expect(
        _el('isl-vis').getAttribute('data-lahg-hydrate-status'),
        'hydrated',
      );
      (_el('vis-inc') as HTMLElement).click();
      await _settle();
      expect(_text('vis-count'), '1');
    });

    test('interaction defers until user interaction then hydrates', () async {
      final root = _el('isl-int');
      // Not interacted yet in this test file; should still be pending.
      expect(
        root.getAttribute('data-lahg-hydrate-status'),
        'pending:interaction',
      );
      // Simulate interaction.
      root.dispatchEvent(Event('pointerdown'));
      await _settle();
      expect(root.getAttribute('data-lahg-hydrate-status'), 'hydrated');
      (_el('int-inc') as HTMLElement).click();
      await _settle();
      expect(_text('int-count'), '1');
    });

    test('unknown strategy falls back to immediate', () async {
      expect(
        _el('isl-unknown').getAttribute('data-lahg-hydrate-status'),
        'hydrated',
      );
      (_el('unk-inc') as HTMLElement).click();
      await _settle();
      expect(_text('unk-count'), '1');
    });
  });
}
