// `cycle.state(first, { share: 'name' })` in the browser: islands that have a
// value in common. The markup is what lahg_compiler writes.
@TestOn('browser')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:lahg_render/src/browser/islands.dart' show disposeIsland;
import 'package:test/test.dart';
import 'package:web/web.dart';

import '../bin/runtime.dart' as runtime;

final List<Completer<Response>> _calls = [];

Future<void> _succeed(Object? data) async {
  _calls
      .removeAt(0)
      .complete(Response(jsonEncode({'success': true, 'data': data}).toJS));
  await pumpEventQueue();
}

Element _el(String id) => document.getElementById(id)!;

String _text(String id) => _el(id).textContent!.trim();

Future<void> _click(String id) async {
  (_el(id) as HTMLElement).click();
  await pumpEventQueue();
}

Future<void> _type(String id, String text) async {
  (_el(id) as HTMLInputElement).value = text;
  _el(id).dispatchEvent(Event('input', EventInit(bubbles: true)));
  await pumpEventQueue();
}

const _idle = '{"status":"idle","data":null,"error":null}';

String _set(String key, String value) =>
    'data-lahg-on=\'{"click":["$key"]}\' data-lahg-update=\'{"$key":"$value"}\'';

final _page =
    '''
<div data-lahg-island="s1" data-lahg-state='{"open":false,"own":1}' data-lahg-share='{"open":"panel"}'>
  <button id="toggle" ${_set('open', '!open')}>toggle</button>
  <button id="own" ${_set('own', 'own + 1')}>own</button>
  <p id="own-text" data-lahg-bind="own">1</p>
</div>
<div data-lahg-island="s2" data-lahg-hydrate="interaction" data-lahg-state='{"isOpen":false,"own":1}' data-lahg-share='{"isOpen":"panel"}'>
  <p id="panel"><!--lahg:block:s2-b0--><template data-lahg-block="if" data-lahg-block-id="s2-b0" data-lahg-kind="show" data-lahg-test="isOpen" data-lahg-branch="1"><b>open</b></template><!--/lahg:block:s2-b0--></p>
  <p id="own-other" data-lahg-bind="own">1</p>
  <button id="close" ${_set('isOpen', 'false')}>close</button>
</div>
<div data-lahg-island="s3" data-lahg-state='{"draft":"","list":[],"add":$_idle}' data-lahg-share='{"draft":"draft","list":"list"}'>
  <input id="draft" data-lahg-value="draft" data-lahg-on='{"input":["draft"]}' data-lahg-update='{"draft":"\$event.target.value"}'>
  <button id="add" data-lahg-rpc='{"click":{"action":"tasks.add","args":"{}","into":"add","data":"list","reset":"draft"}}'>add</button>
</div>
<div data-lahg-island="s4" data-lahg-state='{"text":"","all":[]}' data-lahg-share='{"text":"draft","all":"list"}'>
  <p id="echo" data-lahg-bind="text"></p>
  <p id="count" data-lahg-bind="all.length">0</p>
  <button id="write" ${_set('text', '&#39;written&#39;')}>write</button>
</div>
<div data-lahg-island="s5" data-lahg-state='{"show":false}'>
  <button id="show" ${_set('show', '!show')}>show</button>
  <p id="late"><!--lahg:block:s5-b0--><template data-lahg-block="if" data-lahg-block-id="s5-b0" data-lahg-kind="show" data-lahg-test="show" data-lahg-branch="1"><span data-lahg-island="s6" data-lahg-state='{"text":""}' data-lahg-share='{"text":"draft"}'><i data-lahg-bind="text"></i></span></template><!--/lahg:block:s5-b0--></p>
</div>''';

void main() {
  setUpAll(() async {
    globalContext['fetch'] = ((JSAny url, JSAny init) {
      final answer = Completer<Response>();
      _calls.add(answer);
      return answer.future.toJS;
    }).toJS;
    final host = document.createElement('div')..innerHTML = _page.toJS;
    document.body!.append(host);
    runtime.main();
    await pumpEventQueue();
  });

  test('a change in one island shows in the other, and back', () async {
    expect(_text('panel'), '');
    await _click('toggle');
    expect(_text('panel'), 'open');
    await _click('close');
    expect(_text('panel'), '');
    await _click('toggle');
    expect(_text('panel'), 'open');
  });

  test('state of the same name that is not shared stays apart', () async {
    await _click('own');
    expect(_text('own-text'), '2');
    expect(_text('own-other'), '1');
  });

  test('a field follows what another island writes', () async {
    await _type('draft', 'Tea');
    expect(_text('echo'), 'Tea');
    await _click('write');
    expect((_el('draft') as HTMLInputElement).value, 'written');
  });

  test('an island that appears later takes the value there is', () async {
    await _type('draft', 'Milk');
    await _click('show');
    expect(_text('late'), 'Milk');
    await _type('draft', 'Bread');
    expect(_text('late'), 'Bread');
    await _click('show');
    await _type('draft', 'Salt');
    await _click('show');
    expect(_text('late'), 'Salt');
  });

  test('the answer of an action and its reset reach the others', () async {
    await _type('draft', 'Tea');
    await _click('add');
    await _succeed([1, 2]);
    expect(_text('count'), '2');
    expect(_text('echo'), '');
  });

  test('also when the island that asked has ended meanwhile', () async {
    await _click('add');
    disposeIsland('s3');
    await _click('write');
    await _succeed([1, 2, 3]);
    expect(_text('count'), '3');
    // Written after the action was sent, so it is not reset.
    expect(_text('echo'), 'written');
  });
}
