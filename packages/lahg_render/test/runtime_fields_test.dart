// What a visitor or the browser wrote into a field before the island knew of
// it, and pages that come back from the browser's back/forward cache.
@TestOn('browser')
library;

import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:test/test.dart';
import 'package:web/web.dart';

import '../bin/runtime.dart' as runtime;

final List<String> _calls = [];
Object? _answer = 'first';

void _installFetch() {
  Future<Response> fetch(String url) async {
    _calls.add(url.split('/').last);
    return Response(jsonEncode({'success': true, 'data': _answer}).toJS);
  }

  globalContext['fetch'] = ((JSString url, RequestInit init) => fetch(
    url.toDart,
  ).toJS).toJS;
}

HTMLElement _el(String id) => document.getElementById(id)! as HTMLElement;
HTMLInputElement _input(String id) => _el(id) as HTMLInputElement;
String _text(String id) => _el(id).textContent!.trim();

/// Tells the page that it is shown, which a test cannot make a browser do.
Future<void> _show({required bool persisted}) async {
  window.dispatchEvent(
    PageTransitionEvent(
      'pageshow',
      PageTransitionEventInit(persisted: persisted),
    ),
  );
  await pumpEventQueue();
}

String _sets(String key, [String type = 'input', String from = 'value']) =>
    'data-lahg-on=\'{"$type":["$key"]}\' '
    'data-lahg-update=\'{"$key":"\$event.target.$from"}\'';

const _state = {
  'title': '',
  'note': '',
  'size': 's',
  'agreed': false,
  'color': 'red',
  'free': '',
  'plain': '',
  'saved': '',
  'number': 'abc',
  'up': 'A',
  'rows': [
    {'id': 1, 'name': 'a'},
  ],
  'picked': '',
  'query': {'status': 'busy', 'data': null, 'error': null},
};

final _page =
    '''
<div data-lahg-island="fields" data-lahg-state='${jsonEncode(_state)}' data-lahg-query='[{"service":"notes","method":"list","args":"{}","key":"query","slot":"h0"}]'>
  <input id="title" value="" data-lahg-value="title" ${_sets('title')}>
  <textarea id="note" data-lahg-value="note" ${_sets('note', 'change')}></textarea>
  <select id="size" data-lahg-value="size" ${_sets('size', 'change')}><option value="s" selected>s</option><option value="l">l</option></select>
  <input id="agreed" type="checkbox" data-lahg-attrs='{"checked":"agreed"}' ${_sets('agreed', 'change', 'checked')}>
  <input id="red" type="radio" name="color" value="red" checked data-lahg-attrs='{"checked":"color === \\"red\\""}' ${_sets('color', 'change')}>
  <input id="blue" type="radio" name="color" value="blue" data-lahg-attrs='{"checked":"color === \\"blue\\""}' ${_sets('color', 'change')}>
  <input id="free" ${_sets('free')}>
  <input id="plain" value="" data-lahg-value="plain">
  <input id="saved" value="" data-lahg-value="saved" data-lahg-rpc='{"change":{"action":"notes.save","args":"{}"}}'>
  <input id="number" type="number" value="abc" data-lahg-value="number" ${_sets('number')}>
  <input id="up" value="A" data-lahg-value="up" data-lahg-on='{"input":["up"]}' data-lahg-update='{"up":"\$event.target.value.slice(0, 1)"}'>
  <p id="rows"><!--lahg:each:fields-b0--><input id="row" value="" data-lahg-k="1" data-lahg-on='{"input":["picked"]}' data-lahg-update='{"picked":"row.name + \$event.target.value"}'><template data-lahg-block="each" data-lahg-block-id="fields-b0" data-lahg-each="rows" data-lahg-item="row" data-lahg-key="row.id"><input data-lahg-k="__tpl__"></template><!--/lahg:each:fields-b0--></p>
  <p id="state" data-lahg-bind="[title, note, size, agreed, color, free, plain, saved, number, up, picked].join('|')"></p>
  <p id="query" data-lahg-bind="query.status + ' ' + query.data"></p>
</div>''';

void main() {
  test('what is in the fields already goes to their handlers', () async {
    _installFetch();
    document.body!.append(
      document.createElement('div')..innerHTML = _page.toJS,
    );
    // The visitor was faster than the script, or came back to the page.
    _input('title').value = 'Tea';
    (_el('note') as HTMLTextAreaElement).value = 'hot';
    (_el('size') as HTMLSelectElement).value = 'l';
    _input('agreed').checked = true;
    _input('blue').checked = true;
    _input('free').value = 'f';
    _input('plain').value = 'p';
    _input('saved').value = 's';
    _input('up').value = 'BCD';
    _input('row').value = '!';
    runtime.main();
    await pumpEventQueue();

    expect(_text('state'), 'Tea|hot|l|true|blue|f|||abc|B|a!');
    expect(_input('title').value, 'Tea');
    expect(_input('agreed').checked, isTrue);
    expect(_input('blue').checked, isTrue);
    expect(_input('up').value, 'B', reason: 'what the state has');
    // Nobody asked to be told, or it is for the server: the text stays.
    expect(_input('plain').value, 'p');
    expect(_input('saved').value, 's');
    expect(_calls, ['notes.list'], reason: 'nothing is saved by showing it');
  });

  test('a field the browser filled after the script ran', () async {
    _input('title').value = 'Milk';
    await _show(persisted: false);
    expect(_text('state'), startsWith('Milk|hot|'));
    expect(_calls, hasLength(1), reason: 'the data is new');
  });

  test('a page from the cache asks its queries again', () async {
    expect(_text('query'), 'success first');
    _answer = 'second';
    await _show(persisted: true);
    expect(_calls, ['notes.list', 'notes.list']);
    expect(_text('query'), 'success second');
    expect(_text('state'), startsWith('Milk|hot|'));
  });
}
