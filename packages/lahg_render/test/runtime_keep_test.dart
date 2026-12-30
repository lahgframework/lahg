// `cycle.state(first, { share: 'name', keep: true })` in the browser: what is
// stored, and what a page makes of it.
@TestOn('browser')
library;

import 'dart:js_interop';

import 'package:test/test.dart';
import 'package:web/web.dart';

import '../bin/runtime.dart' as runtime;

Element _el(String id) => document.getElementById(id)!;

String _text(String id) => _el(id).textContent!.trim();

String? _stored(String name) =>
    window.sessionStorage.getItem('lahg:keep:$name');

void _store(String name, String source) =>
    window.sessionStorage.setItem('lahg:keep:$name', source);

Future<void> _type(String text) async {
  (_el('field') as HTMLInputElement).value = text;
  _el('field').dispatchEvent(Event('input', EventInit(bubbles: true)));
  await pumpEventQueue();
}

/// The browser shows the page again that it had kept as it was.
Future<void> _comeBack() async {
  window.dispatchEvent(
    PageTransitionEvent('pageshow', PageTransitionEventInit(persisted: true)),
  );
  await pumpEventQueue();
}

String _shows(String id, String state, String share, {String keep = ''}) =>
    '<div data-lahg-island="i-$id" data-lahg-state=\'{"v":$state}\' '
    'data-lahg-share=\'{"v":"$share"}\' ${keep.isEmpty ? '' : 'data-lahg-keep="$keep"'}>'
    '<p id="$id" data-lahg-bind="v"></p></div>';

final _page =
    '''
<div data-lahg-island="form" data-lahg-state='{"title":"first"}' data-lahg-share='{"title":"draft"}' data-lahg-keep="draft">
  <input id="field" value="first" data-lahg-value="title" data-lahg-on='{"input":["title"]}' data-lahg-update='{"title":"\$event.target.value"}'>
</div>
${_shows('echo', '"first"', 'draft', keep: 'draft')}
${_shows('list', '[]', 'list', keep: 'list')}
${_shows('broken', '"ok"', 'broken', keep: 'broken')}
${_shows('other-type', '1', 'other-type', keep: 'other-type')}
${_shows('nothing', 'null', 'nothing', keep: 'nothing')}
${_shows('not-kept', '"first"', 'not-kept')}''';

void main() {
  setUpAll(() async {
    window.sessionStorage.clear();
    _store('draft', '"Tea"');
    _store('list', '["a","b"]');
    _store('broken', '{"');
    _store('other-type', '{"a":1}');
    _store('nothing', '"something"');
    _store('not-kept', '"stored"');
    final host = document.createElement('div')..innerHTML = _page.toJS;
    document.body!.append(host);
    runtime.main();
    await pumpEventQueue();
  });

  tearDownAll(() => window.sessionStorage.clear());

  test('starts with what is stored', () {
    expect((_el('field') as HTMLInputElement).value, 'Tea');
    expect(_text('echo'), 'Tea');
    expect(_text('list'), 'ab');
    expect(_text('nothing'), 'something');
  });

  test('and with the first value when that does not fit', () {
    expect(_text('broken'), 'ok');
    expect(_text('other-type'), '1');
    expect(_text('not-kept'), 'first');
  });

  test('stores what changes, except the first value', () async {
    await _type('Milk "1"');
    expect(_stored('draft'), r'"Milk \"1\""');
    expect(_text('echo'), 'Milk "1"');
    await _type('first');
    expect(_stored('draft'), isNull);
  });

  test('takes what another page has changed meanwhile', () async {
    await _type('Tea');
    _store('draft', '"Bread"');
    await _comeBack();
    expect((_el('field') as HTMLInputElement).value, 'Bread');
    expect(_text('echo'), 'Bread');
    window.sessionStorage.removeItem('lahg:keep:draft');
    await _comeBack();
    expect(_text('echo'), 'first');
  });

  test('goes on without storage that is full', () async {
    await _type('small');
    var size = 1 << 20;
    // As much as there is room for.
    for (var i = 0; size > 0; i++) {
      try {
        window.sessionStorage.setItem('fill-$i', 'x' * size);
      } catch (_) {
        size ~/= 2;
      }
    }
    final text = 'long ' * 200;
    await _type(text);
    expect(_text('echo'), text.trim());
    expect(_stored('draft'), isNull, reason: 'nothing old is left');
    await _comeBack();
    expect(_text('echo'), text.trim(), reason: 'this page knows better');

    window.sessionStorage.clear();
    await _type('Tea');
    expect(_stored('draft'), '"Tea"');
  });
}
