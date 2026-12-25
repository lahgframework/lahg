// Payload-rejection fallback: a payload this runtime refuses (here schema
// v99 while the runtime speaks v1) must never reach the islands. The page
// degrades to marker-driven binding — fully interactive, no mismatch
// marker, because with no second opinion there is nothing to compare.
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
    host.id = 'hydration-fallback-host';
    host.innerHTML =
        r'''
<div id="isl-f1" data-lahg-island="isl-f1" data-lahg-state='{"count":3}'>
  <span id="f1-count" data-lahg-bind="count">3</span>
  <button id="f1-inc" data-lahg-on='{"click":["count"]}' data-lahg-update='{"count":"count + 1"}'>inc</button>
</div>
<div id="isl-f2" data-lahg-island="isl-f2">
  <span id="f2-text" data-lahg-bind="count">server</span>
</div>
'''
            .toJS;
    document.body!.append(host);

    // Structurally valid payload, wrong schema version: this runtime
    // speaks v1, so parse() rejects it with unsupportedVersion and the
    // page must fall back to the markers below (which say count:3 — the
    // payload wanted count:99, so the rendered value proves the
    // rejection actually happened).
    final script = document.createElement('script');
    script.setAttribute('type', 'application/json');
    script.id = '__lahg_hydration__';
    script.textContent = jsonEncode(<String, Object?>{
      'version': 99,
      'islands': <Object?>[
        <String, Object?>{
          'id': 'isl-f1',
          'component': 'F1',
          'state': <String, Object?>{'count': 99},
        },
      ],
    });
    host.append(script);

    runtime.main();
  });

  group('Happy path', () {
    test('the fallback renders each island from its state marker', () {
      // The refused payload said 99; the marker says 3 — markers win
      // because the payload never loaded.
      expect(_text('f1-count'), '3');
      expect(_marker('isl-f1'), isNull);
    });

    test('the fallback page stays fully interactive', () async {
      (_el('f1-inc') as HTMLElement).click();
      await pumpEventQueue();

      expect(_text('f1-count'), '4');
      expect(_stateAttr('isl-f1'), contains('"count":4'));
    });
  });

  group('Negative', () {
    test('a payload this runtime refuses never reaches the islands', () {
      // The payload's count:99 must appear nowhere: state came from the
      // marker, and there was no second opinion, so no mismatch marker.
      expect(_text('f1-count'), isNot('99'));
      expect(_marker('isl-f1'), isNull);
    });

    test('the rejection is survived, not thrown — the page still binds', () {
      // Both islands got their effects (isl-f2 binds against an empty
      // marker: its unknown key fails softly and keeps the server text).
      expect(_marker('isl-f2'), isNull);
      expect(_el('f1-inc'), isNotNull);
    });
  });

  group('Edge cases', () {
    test('an island with no marker at all keeps its server text', () {
      expect(_text('f2-text'), 'server');
    });
  });

  group('Regression', () {
    test(
      'the refused payload never disables island events across writes',
      () async {
        (_el('f1-inc') as HTMLElement).click();
        (_el('f1-inc') as HTMLElement).click();
        await pumpEventQueue();

        expect(_text('f1-count'), '6');
        expect(_stateAttr('isl-f1'), contains('"count":6'));
      },
    );
  });
}
