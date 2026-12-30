// `cycle.state(first, { share: 'name', keep: true })` in the browser: what is
// stored, and what a page makes of it.
@TestOn('browser')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:lahg_render/src/browser/islands.dart' show bindIslands;
import 'package:lahg_render/src/browser/kept_values.dart';
import 'package:lahg_render/src/browser/visitor.dart';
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

/// What another page of the site makes of [name], which it was sent with
/// [first].
KeptValues _otherPage(String name, Object? first) =>
    KeptValues()..start(name, first);

final List<Completer<Response>> _calls = [];

/// Has the server answer the action `tags.add`, and waits until the page has
/// read it. How long a browser takes to read a body is its own affair.
Future<void> _answerAdd([ResponseInit? init]) async {
  final body = jsonEncode({'success': true, 'data': 1}).toJS;
  _calls
      .removeAt(0)
      .complete(init == null ? Response(body) : Response(body, init));
  do {
    await pumpEventQueue();
  } while (_text('adding') == 'busy');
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
<div data-lahg-island="tags" data-lahg-state='{"tags":[],"add":{"status":"idle","data":null,"error":null}}' data-lahg-share='{"tags":"tags"}' data-lahg-keep="tags">
  <p id="tags" data-lahg-bind="tags.length"></p>
  <button id="tag" data-lahg-on='{"click":["tags"]}' data-lahg-update='{"tags":"[...tags, {id: 1}]"}'>tag</button>
  <i id="adding" data-lahg-bind="add.status"></i>
  <button id="add" data-lahg-rpc='{"click":{"action":"tags.add","args":"{}","into":"add","reset":"tags"}}'>add</button>
</div>
${_shows('echo', '"first"', 'draft', keep: 'draft')}
${_shows('saved', '"New"', 'saved', keep: 'saved')}
${_shows('saved-map', '{"a":1,"b":[2]}', 'saved-map', keep: 'saved-map')}
${_shows('list', '[]', 'list', keep: 'list')}
${_shows('broken', '"ok"', 'broken', keep: 'broken')}
${_shows('other-type', '1', 'other-type', keep: 'other-type')}
${_shows('nothing', 'null', 'nothing', keep: 'nothing')}
${_shows('not-kept', '"first"', 'not-kept')}''';

/// Gives this file a part of the storage for itself.
///
/// Test files run at the same time as frames of one tab, which have the same
/// `sessionStorage`. The runtime of another file is a page for nobody, and
/// deletes what this one keeps for somebody, as it should.
void _useOwnStorage() => globalContext.callMethod<JSAny?>(
  'eval'.toJS,
  """
(() => {
  const all = window.sessionStorage, own = 'keep-test:';
  const names = () => Object.keys(all).filter((name) => name.startsWith(own));
  const storage = {
    getItem: (name) => all.getItem(own + name),
    setItem: (name, value) => all.setItem(own + name, value),
    removeItem: (name) => all.removeItem(own + name),
    clear: () => names().forEach((name) => all.removeItem(name)),
    key: (i) => names()[i]?.slice(own.length) ?? null,
    get length() { return names().length; },
  };
  Object.defineProperty(window, 'sessionStorage', {configurable: true, get: () => storage});
})()"""
      .toJS,
);

void main() {
  setUpAll(() async {
    _useOwnStorage();
    globalContext['fetch'] = ((JSAny url, JSAny init) {
      final answer = Completer<Response>();
      _calls.add(answer);
      return answer.future.toJS;
    }).toJS;
    window.sessionStorage.clear();
    _store('saved', '"New"');
    _store('saved-map', '{"b":[2],"a":1}');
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

  test('what the page was sent with is no draft any more', () {
    expect(_text('saved'), 'New');
    for (final (name, newer) in [
      ('saved', 'Newer'),
      ('saved-map', {'a': 2}),
    ]) {
      expect(_stored(name), isNull);
      expect(_otherPage(name, newer).read(name), isNull);
    }
    // Another value than that of the page still is one.
    _store('other', '"Tea"');
    expect(_otherPage('other', 'New').read('other')?.value, 'Tea');
    expect(_stored('other'), '"Tea"');
  });

  test('a page that is shown again has what was saved after it', () async {
    await _type('Saved');
    final next = _otherPage('draft', 'Saved');
    expect(_stored('draft'), isNull);
    await _comeBack();
    expect(_text('echo'), 'Saved');
    expect((_el('field') as HTMLInputElement).value, 'Saved');

    // And what that page changes counts, as before.
    next.save('draft', 'Milk');
    await _comeBack();
    expect(_text('echo'), 'Milk');
    next.save('draft', 'Saved');
    await _comeBack();
    expect(_text('echo'), 'first');
    expect(window.sessionStorage.getItem('lahg:saved:draft'), isNull);
  });

  test('and not what was saved before the page was sent', () async {
    await _type('Older');
    _otherPage('draft', 'Older');
    expect(window.sessionStorage.getItem('lahg:saved:draft'), '"Older"');
    // This one was sent with something newer, and is shown again.
    final newer = _otherPage('draft', 'Newer');
    expect(newer.current('draft')?.value, 'Newer');
    expect(window.sessionStorage.getItem('lahg:saved:draft'), isNull);
  });

  test('a list is reset, also when the page was left meanwhile', () async {
    Future<void> click(String id) async {
      (_el(id) as HTMLElement).click();
      await pumpEventQueue();
    }

    await click('tag');
    expect(_text('tags'), '1');
    await click('add');
    await _comeBack();
    await _answerAdd();
    expect(_text('tags'), '0');
    expect(_stored('tags'), isNull);

    // What was added since belongs to the next run.
    await click('tag');
    await click('add');
    await _comeBack();
    await click('tag');
    await _answerAdd();
    expect(_text('tags'), '2');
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

  group('of a signed-in user', () {
    String? stored(String key) => window.sessionStorage.getItem(key);

    /// Has the server answer that [user] is signed in now.
    Future<void> answer(String? user) async {
      (_el('add') as HTMLElement).click();
      await pumpEventQueue();
      final headers = {userHeader: ?user}.jsify()! as JSObject;
      await _answerAdd(ResponseInit(headers: headers));
    }

    void shows(String text) {
      expect((_el('field') as HTMLInputElement).value, text);
      expect(_text('echo'), text);
    }

    setUp(() async {
      await answer('-');
      window.sessionStorage.clear();
      await _type('first');
    });

    test('nothing is noted for nobody', () async {
      await _type('Tea');
      await answer(null);
      await answer('-');
      shows('Tea');
      expect(stored('lahg:user'), isNull);
    });

    test('what was written before signing in stays', () async {
      await _type('Milk');
      await answer('ada');
      shows('Milk');
      expect(_stored('draft'), '"Milk"');
      expect(stored('lahg:user'), 'ada');
      await answer('ada');
      await answer(null);
      shows('Milk');
    });

    test('it goes when they sign out or another one signs in', () async {
      for (final next in ['-', 'bob']) {
        await answer('ada');
        await _type('Tea');
        await answer(next);
        shows('first');
        expect(_stored('draft'), isNull);
        expect(stored('lahg:user'), next == '-' ? null : next);
      }
    });

    test('the next page deletes it, and nothing else', () async {
      await answer('ada');
      window.sessionStorage
        ..setItem('lahg:user', 'bob')
        ..setItem('lahg:keep:elsewhere', '"Of Bob"')
        ..setItem('lahg:saved:elsewhere', '"Of Bob"')
        ..setItem('own', 'of the application');
      checkUser();
      expect(stored('lahg:keep:elsewhere'), isNull);
      expect(stored('lahg:saved:elsewhere'), isNull);
      expect(stored('lahg:user'), isNull);
      expect(stored('own'), 'of the application');
    });

    test('a page that is shown again does not have it either', () async {
      await answer('ada');
      await _type('Bread');
      await _comeBack();
      shows('Bread');
      // What the page after signing out did.
      window.sessionStorage
        ..removeItem('lahg:user')
        ..removeItem('lahg:keep:draft');
      await _comeBack();
      shows('first');
    });
  });

  // As with cookies blocked: already asking for the storage fails.
  test('goes on without storage that is forbidden', () async {
    globalContext.callMethod<JSAny?>(
      'eval'.toJS,
      "window.sessionStorageBefore = Object.getOwnPropertyDescriptor(window, 'sessionStorage');"
              "Object.defineProperty(window, 'sessionStorage', {configurable: true, "
              "get() { throw new DOMException('denied', 'SecurityError'); }})"
          .toJS,
    );
    try {
      expect(() => window.sessionStorage, throwsA(anything));
      bindIslands();
      await pumpEventQueue();
      await _type('Coffee');
      expect(_text('echo'), 'Coffee');
      await _comeBack();
      expect(_text('echo'), 'Coffee', reason: 'this page knows better');
    } finally {
      globalContext.callMethod<JSAny?>(
        'eval'.toJS,
        "Object.defineProperty(window, 'sessionStorage', window.sessionStorageBefore)"
            .toJS,
      );
    }
  });
}
