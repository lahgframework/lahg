// Fetching the island layer on demand: when it happens, what happens to
// events in the meantime, and what a failure does.
@TestOn('browser')
library;

import 'dart:async';
import 'dart:js_interop';

import 'package:lahg_render/src/browser/island_loader.dart';
import 'package:lahg_render/src/browser/islands.dart';
import 'package:test/test.dart';
import 'package:web/web.dart';

late Element host;
int loads = 0;
int failures = 0;
Completer<void>? gate;

String _island(String id, {String hydrate = '', String extra = ''}) =>
    '<div id="$id" data-lahg-island="$id" $extra '
    '${hydrate.isEmpty ? '' : 'data-lahg-hydrate="$hydrate" '}'
    'data-lahg-state=\'{"n":0}\'>'
    '<form id="$id-form"><button id="$id-inc" type="button" '
    'data-lahg-on=\'{"click":["n"]}\' '
    'data-lahg-update=\'{"n":"n + 1"}\'>+</button></form>'
    '<b id="$id-n" data-lahg-bind="n">0</b></div>';

String _text(String id) => document.getElementById(id)!.textContent!;
void _click(String id) => (document.getElementById(id)! as HTMLElement).click();

Future<void> _settle([int milliseconds = 30]) =>
    Future<void>.delayed(Duration(milliseconds: milliseconds));

/// Starts a loader on a page made of [html].
IslandLoader _start(String html) {
  host.innerHTML = html.toJS;
  return IslandLoader(
    load: () async {
      loads++;
      await gate?.future;
      if (failures > 0) {
        failures--;
        throw StateError('offline');
      }
    },
    attach: (wanted) {
      bindIslands(wanted);
      return islandLayer;
    },
    retryDelays: const [Duration(milliseconds: 5), Duration(milliseconds: 5)],
  )..start();
}

void main() {
  setUp(() {
    host = document.createElement('div');
    document.body!.append(host);
    loads = failures = 0;
    gate = null;
  });
  tearDown(() {
    disposeAllIslands();
    host.remove();
  });

  test('a page without islands never loads it', () async {
    _start('<button id="plain">x</button>');
    _click('plain');
    await _settle();
    expect(loads, 0);
  });

  test('an ordinary island loads it at once, and only once', () async {
    _start('${_island('a')}${_island('b')}');
    await _settle();
    _click('a-inc');
    _click('b-inc');
    await _settle();
    expect(loads, 1);
    expect(_text('a-n'), '1');
    expect(_text('b-n'), '1');
  });

  test('clicks made while it loads are not lost', () async {
    gate = Completer();
    _start(_island('c'));
    _click('c-inc');
    _click('c-inc');
    await _settle();
    expect(_text('c-n'), '0');
    gate!.complete();
    await _settle();
    expect(_text('c-n'), '2');
    expect(loads, 1);
  });

  test('an island nobody uses is not worth a request', () async {
    _start(_island('d', hydrate: 'interaction'));
    await _settle();
    expect(loads, 0);
    _click('d-inc');
    await _settle();
    expect(loads, 1);
    expect(_text('d-n'), '1');
    expect(
      document.getElementById('d')!.getAttribute('data-lahg-hydrate-status'),
      'hydrated',
    );
  });

  test('visibility waits until the island is seen', () async {
    _start(
      '<div style="height:5000px"></div>'
      '${_island('e', hydrate: 'visibility')}',
    );
    await _settle(100);
    expect(loads, 0);
    document.getElementById('e')!.scrollIntoView();
    await _settle(200);
    expect(loads, 1);
    _click('e-inc');
    await _settle();
    expect(_text('e-n'), '1');
  });

  test('a waiting island with a query needs it right away', () async {
    _start(_island('q', hydrate: 'interaction', extra: "data-lahg-query='[]'"));
    await _settle();
    expect(loads, 1);
  });

  test('so does one that shares state, to follow the others', () async {
    const share = "data-lahg-share='{\"n\":\"number\"}'";
    _start(_island('x', hydrate: 'interaction', extra: share));
    await _settle();
    expect(loads, 1);
    expect(
      document.getElementById('x')!.getAttribute('data-lahg-hydrate-status'),
      'hydrated',
    );
    host.innerHTML =
        '${_island('x', hydrate: 'visibility', extra: share)}${_island('y', extra: share)}'
            .toJS;
    bindIslands();
    _click('y-inc');
    await _settle();
    expect(_text('x-n'), '1');
  });

  test('a failure is tried again', () async {
    failures = 2;
    _start(_island('f'));
    _click('f-inc');
    await _settle(100);
    expect(loads, 3);
    expect(_text('f-n'), '1');
  });

  test('after giving up, the next event starts over', () async {
    failures = 3;
    _start(_island('g'));
    await _settle(100);
    expect(loads, 3);
    expect(_text('g-n'), '0');
    _click('g-inc');
    await _settle(100);
    expect(loads, 4);
    expect(_text('g-n'), '1');
  });

  test('an island that arrives later loads it then', () async {
    final loader = _start('<p>none yet</p>');
    await _settle();
    expect(loads, 0);
    host.innerHTML = _island('h').toJS;
    loader.rebind();
    await _settle();
    expect(loads, 1);
    _click('h-inc');
    await _settle();
    expect(_text('h-n'), '1');
  });

  test('a navigation asked for while it loads happens', () async {
    gate = Completer();
    _start(
      '<div data-lahg-island="v" data-lahg-state="{}">'
              '<a id="v-go" href="/nowhere" data-lahg-go=\'{"click":{"method":"to",'
              '"address":"here"}}\'>x</a></div>'
          .replaceFirst(
            '"here"',
            '"\\"${window.location.pathname}${window.location.search}#v\\""',
          ),
    );
    _click('v-go');
    await _settle();
    expect(window.location.hash, isNot('#v'));
    gate!.complete();
    await _settle(100);
    expect(window.location.hash, '#v');
  });

  test('a submit meant for an island does not navigate meanwhile', () async {
    gate = Completer();
    _start(
      '<div data-lahg-island="s" data-lahg-state=\'{"n":0}\'>'
      '<form id="s-form" data-lahg-on=\'{"submit":["n"]}\' '
      'data-lahg-update=\'{"n":"n + 1"}\'></form>'
      '<b id="s-n" data-lahg-bind="n">0</b></div>',
    );
    final submit = Event('submit', EventInit(bubbles: true, cancelable: true));
    document.getElementById('s-form')!.dispatchEvent(submit);
    expect(submit.defaultPrevented, isTrue);
    gate!.complete();
    await _settle();
    expect(_text('s-n'), '1');
  });
}
