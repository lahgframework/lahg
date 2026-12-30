// Islands across a hypermedia swap: the ones outside the swapped fragment
// stay alive, the ones inside start from the response's state.
@TestOn('browser')
library;

import 'dart:js_interop';

import 'package:test/test.dart';
import 'package:web/web.dart';

import '../bin/runtime.dart' as runtime;

Element _el(String id) => document.getElementById(id)!;
String _text(String id) => _el(id).textContent ?? '';

Future<void> _click(String id) async {
  (_el(id) as HTMLElement).click();
  await pumpEventQueue();
}

String _counter(String id, String island, int n, {String extra = ''}) =>
    '''
<div data-lahg-island="$island" data-lahg-state='{"n":$n}' $extra>
  <span id="$id" data-lahg-bind="n">$n</span>
  <button id="$id-inc" data-lahg-on='{"click":["n"]}' data-lahg-update='{"n":"n + 1"}'>+</button>
</div>''';

/// Has `n` of the island around it, and state of its own.
String _inner(String island, int n, int own) =>
    '''
<p data-lahg-island="$island" data-lahg-state='{"own":$own}' data-lahg-props='{"n\$":"n"}'>
  <i id="inner" data-lahg-bind="n\$ + &#39;/&#39; + own">$n/$own</i>
  <button id="inner-inc" data-lahg-on='{"click":["n\$","own"]}' data-lahg-update='{"n\$":"n\$ + 1","own":"own + 1"}'>+</button>
</p>''';

const _share = "data-lahg-share='{\"n\":\"sum\"}'";

/// Clicks a trigger that swaps `#box` with [html] and waits for the result.
Future<void> _swap(String html, {String into = 'box'}) async {
  final page = '<div id="$into" data-new="1">$html</div>';
  _el('go').setAttribute('data-lahg-target', '#$into');
  final blob = Blob([page.toJS].toJS, BlobPropertyBag(type: 'text/html'));
  _el('go').setAttribute('data-lahg-get', URL.createObjectURL(blob));
  _el(into).removeAttribute('data-new');
  (_el('go') as HTMLElement).click();
  for (var i = 0; i < 100 && !_el(into).hasAttribute('data-new'); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  expect(_el(into).hasAttribute('data-new'), isTrue, reason: 'no swap');
  await pumpEventQueue();
}

void main() {
  setUpAll(() async {
    final host = document.createElement('div');
    host.innerHTML =
        '''
${_counter('out', 'island-1', 0)}
${_counter('lazy', 'island-3', 0, extra: 'data-lahg-hydrate="interaction"')}
${_counter('gone', 'island-4', 0)}
${_counter('sum', 'island-5', 0, extra: _share)}
<div id="box">${_counter('in', 'island-2', 5)}</div>
<div data-lahg-island="island-7" data-lahg-state='{"n":0}'>
  <b id="around" data-lahg-bind="n">0</b>
  <div id="part">${_inner('island-8', 0, 1)}</div>
</div>
<button id="go" data-lahg-target="#box">go</button>'''
            .toJS;
    document.body!.append(host);
    final payload = document.createElement('script');
    payload.id = '__lahg_hydration__';
    payload.setAttribute('type', 'application/json');
    payload.textContent =
        '{"version":1,"islands":['
        '{"id":"island-1","component":"A","state":{"n":0}},'
        '{"id":"island-2","component":"B","state":{"n":5}}]}';
    document.body!.append(payload);
    runtime.main();
    await pumpEventQueue();
  });

  test('islands survive repeated swaps with the right state', () async {
    await _click('out-inc');
    await _click('gone-inc');
    runtime.disposeIsland('island-4');

    await _swap(_counter('in', 'island-2', 9));
    expect(_text('in'), '9', reason: 'the response state wins');
    expect(_text('out'), '1', reason: 'live state is kept');

    await _click('in-inc');
    await _click('out-inc');
    expect(_text('in'), '10');
    expect(_text('out'), '2');

    await _swap(_counter('in', 'island-2', 20));
    await _click('out-inc');
    expect(_text('in'), '20');
    expect(_text('out'), '3');

    await _click('gone-inc');
    expect(_text('gone'), '1', reason: 'a disposed island is not revived');
  });

  test('a pending island still hydrates on interaction', () async {
    _el('lazy-inc')
        .dispatchEvent(Event('pointerdown', EventInit(bubbles: true)));
    await _click('lazy-inc');
    expect(_text('lazy'), '1');
  });

  test('a swapped-in island never shares a taken id', () async {
    await _swap(_counter('in', 'island-1', 70));
    await _click('in-inc');
    expect(_text('in'), '71');
    expect(_text('out'), '3');
  });

  test('an island inside of another one that stays', () async {
    await _click('inner-inc');
    expect([_text('around'), _text('inner')], ['1', '1/2']);

    // Something else was replaced.
    await _swap('<p>nothing</p>');
    await _click('inner-inc');
    expect([_text('around'), _text('inner')], ['2', '2/3']);

    // It was: the response knows what is its own.
    await _swap(_inner('island-8', 0, 5), into: 'part');
    expect([_text('around'), _text('inner')], ['2', '2/5']);
    await _click('inner-inc');
    expect([_text('around'), _text('inner')], ['3', '3/6']);
    await _swap(_inner('island-1', 0, 5), into: 'part');
    await _click('inner-inc');
    expect([_text('around'), _text('inner')], ['4', '4/6']);
    expect(
      _el('inner').parentElement!.getAttribute('data-lahg-state'),
      '{"own":6}',
    );
  });

  test('a swapped-in island shares the state there is', () async {
    await _click('sum-inc');
    await _swap(_counter('in', 'island-6', 50, extra: _share));
    expect(_text('in'), '1', reason: 'the page knows better');
    await _click('in-inc');
    expect(_text('sum'), '2');
    await _click('sum-inc');
    expect(_text('in'), '3');

    // The next one, also after a time without any.
    await _swap(_counter('in', 'island-6', 50, extra: _share));
    expect(_text('in'), '3');
    await _swap('<p>nothing</p>');
    await _click('sum-inc');
    await _swap(_counter('in', 'island-6', 50, extra: _share));
    expect(_text('in'), '4');
    await _click('in-inc');
    expect(_text('sum'), '5');
    expect(_text('out'), '3', reason: 'what is not shared stays');
  });
}
