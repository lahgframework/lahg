// Conditional structural blocks (v0.3.0 Gap 2): SSR emits comment markers +
// <template> branches; the runtime toggles the live branch without a full
// reload and binds effects inside mounted branches.
//
// Happy path / negative / edge / regression.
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
bool _exists(String id) => document.getElementById(id) != null;

void main() {
  setUpAll(() {
    final host = document.createElement('div');
    host.id = 'blocks-host';
    host.innerHTML =
        r'''
<div id="isl-show" data-lahg-island="island-show" data-lahg-state='{"on":false}'>
  <button id="show-toggle" data-lahg-on='{"click":["on"]}' data-lahg-update='{"on":"!on"}'>toggle</button>
  <div id="show-wrap"><!--lahg:block:island-show-b0--><template data-lahg-block="if" data-lahg-block-id="island-show-b0" data-lahg-test="on" data-lahg-kind="show" data-lahg-branch="1"><p id="show-msg">YES</p></template><!--/lahg:block:island-show-b0--></div>
</div>

<div id="isl-tern" data-lahg-island="island-tern" data-lahg-state='{"on":true}'>
  <button id="tern-toggle" data-lahg-on='{"click":["on"]}' data-lahg-update='{"on":"!on"}'>toggle</button>
  <div id="tern-wrap"><!--lahg:block:island-tern-b0--><span id="tern-a">A</span><template data-lahg-block="if" data-lahg-block-id="island-tern-b0" data-lahg-test="on" data-lahg-kind="ternary" data-lahg-branch="0"><span id="tern-a">A</span></template><template data-lahg-block="if" data-lahg-block-id="island-tern-b0" data-lahg-test="on" data-lahg-kind="ternary" data-lahg-branch="1"><span id="tern-b">B</span></template><!--/lahg:block:island-tern-b0--></div>
</div>

<div id="isl-bind" data-lahg-island="island-bind" data-lahg-state='{"on":false,"name":"Ada"}'>
  <button id="bind-toggle" data-lahg-on='{"click":["on"]}' data-lahg-update='{"on":"!on"}'>toggle</button>
  <button id="bind-rename" data-lahg-on='{"click":["name"]}' data-lahg-update='{"name":"\"Bea\""}'>rename</button>
  <div id="bind-wrap"><!--lahg:block:island-bind-b0--><template data-lahg-block="if" data-lahg-block-id="island-bind-b0" data-lahg-test="on" data-lahg-kind="show" data-lahg-branch="1"><p id="bind-msg">Hi <span id="bind-name" data-lahg-bind="name">Ada</span></p></template><!--/lahg:block:island-bind-b0--></div>
</div>

<div id="isl-bad" data-lahg-island="island-bad" data-lahg-state='{"on":false,"count":0}'>
  <button id="bad-toggle" data-lahg-on='{"click":["on"]}' data-lahg-update='{"on":"!on"}'>toggle</button>
  <button id="bad-inc" data-lahg-on='{"click":["count"]}' data-lahg-update='{"count":"count + 1"}'>inc</button>
  <span id="bad-count" data-lahg-bind="count">0</span>
  <div id="bad-wrap"><!--lahg:block:island-bad-b0--><template data-lahg-block="if" data-lahg-block-id="island-bad-b0" data-lahg-test="missing" data-lahg-kind="show" data-lahg-branch="1"><p id="bad-msg">BAD</p></template><!--/lahg:block:island-bad-b0--></div>
</div>
'''
            .toJS;
    document.body!.append(host);
    runtime.main();
  });

  group('Happy path', () {
    test('hydration preserves SSR (no live branch when false)', () {
      expect(_exists('show-msg'), isFalse);
    });

    test('toggling && block mounts the template branch', () async {
      (_el('show-toggle') as HTMLElement).click();
      await pumpEventQueue();
      expect(_exists('show-msg'), isTrue);
      expect(_text('show-msg'), 'YES');
    });

    test('toggling && block off unmounts the live branch', () async {
      (_el('show-toggle') as HTMLElement).click();
      await pumpEventQueue();
      expect(_exists('show-msg'), isFalse);
    });

    test('ternary shows initial SSR branch', () {
      expect(_exists('tern-a'), isTrue);
      expect(_exists('tern-b'), isFalse);
      expect(_text('tern-a'), 'A');
    });

    test('ternary toggles to alternate branch', () async {
      (_el('tern-toggle') as HTMLElement).click();
      await pumpEventQueue();
      expect(_exists('tern-a'), isFalse);
      expect(_exists('tern-b'), isTrue);
      expect(_text('tern-b'), 'B');
    });

    test('ternary toggles back to consequent', () async {
      (_el('tern-toggle') as HTMLElement).click();
      await pumpEventQueue();
      expect(_exists('tern-a'), isTrue);
      expect(_exists('tern-b'), isFalse);
    });
  });

  group('Edge cases', () {
    test('mounted branch bindings are live (reactive)', () async {
      expect(_exists('bind-msg'), isFalse);
      (_el('bind-toggle') as HTMLElement).click();
      await pumpEventQueue();
      expect(_exists('bind-name'), isTrue);
      expect(_text('bind-name'), 'Ada');

      (_el('bind-rename') as HTMLElement).click();
      await pumpEventQueue();
      expect(_text('bind-name'), 'Bea');
    });

    test('unmount then remount gets fresh current state', () async {
      (_el('bind-toggle') as HTMLElement).click(); // off
      await pumpEventQueue();
      expect(_exists('bind-msg'), isFalse);

      (_el('bind-rename') as HTMLElement)
          .click(); // name -> something else? now Bea -> "Bea" again
      await pumpEventQueue();

      (_el('bind-toggle') as HTMLElement).click(); // on
      await pumpEventQueue();
      expect(_exists('bind-name'), isTrue);
      expect(_text('bind-name'), 'Bea');
    });
  });

  group('Negative / regression', () {
    test(
      'bad block test does not crash and does not break other bindings',
      () async {
        // bad-toggle flips `on` but block test reads `missing` (unknown) -> warn, no crash
        (_el('bad-toggle') as HTMLElement).click();
        await pumpEventQueue();
        expect(_exists('bad-msg'), isFalse);

        (_el('bad-inc') as HTMLElement).click();
        await pumpEventQueue();
        expect(_text('bad-count'), '1');
      },
    );
  });
}
