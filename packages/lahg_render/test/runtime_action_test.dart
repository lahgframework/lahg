// `cycle.action()` in the browser: its four states, runs that are told apart
// by a key, and what a second click does. The markup is what lahg_compiler
// writes; the server is a stand-in for window.fetch.
@TestOn('browser')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:test/test.dart';
import 'package:web/web.dart';

import '../bin/runtime.dart' as runtime;

/// The calls that wait for an answer, oldest first.
final List<({String url, Object? body, Completer<Response> answer})> _calls =
    [];

void _installFetch() {
  globalContext['fetch'] = ((JSString url, RequestInit init) {
    final answer = Completer<Response>();
    _calls.add((
      url: url.toDart,
      body: jsonDecode((init.body! as JSString).toDart),
      answer: answer,
    ));
    return answer.future.toJS;
  }).toJS;
}

/// Answers the oldest call.
Future<void> _answer(Object? json, {int status = 200}) async {
  _calls
      .removeAt(0)
      .answer
      .complete(Response(jsonEncode(json).toJS, ResponseInit(status: status)));
  await pumpEventQueue();
}

Future<void> _succeed(Object? data) => _answer({'success': true, 'data': data});

Future<void> _refuse(String message) => _answer({
  'success': false,
  'error': {'code': 'conflict', 'message': message},
}, status: 409);

Element _el(String id) => document.getElementById(id)!;

String _text(String id) => _el(id).textContent!.trim();

Future<void> _click(String id) async {
  (_el(id) as HTMLElement).click();
  await pumpEventQueue();
}

const _idle = '{"status":"idle","data":null,"error":null}';
const _state =
    '{"title":"Tea","all":[],"rows":[{"id":7},{"id":8}],'
    '"add":$_idle,"load":$_idle,"finish":$_idle}';

String _rpc(String action, String args, String extra) =>
    'data-lahg-rpc=\'{"click":{"action":"$action","args":"$args",$extra}}\'';

/// `{finish.of(row.id).status}`, for a row that may not have run yet.
const _rowStatus = "finish.of[row.id].status ?? 'idle'";

final _page =
    '''
<div data-lahg-island="island-1" data-lahg-state='$_state'>
  <button id="add" ${_rpc('tasks.add', '{title: title}', '"into":"add"')}>add</button>
  <button id="again" ${_rpc('tasks.add', '{title: title}', '"into":"add"')}>add</button>
  <p id="add-status" data-lahg-bind="add.status"></p>
  <p id="add-data" data-lahg-bind="add.data ? add.data.title : 'none'"></p>
  <p id="add-error" data-lahg-bind="add.error ? add.error.message : 'none'"></p>
  <button id="load" ${_rpc('tasks.list', '{}', '"into":"load","data":"all"')}>load</button>
  <p id="load-status" data-lahg-bind="load.status"></p>
  <p id="all" data-lahg-bind="all.join(',')"></p>
  <button id="7" ${_rpc('tasks.finish', '{id: rows[0].id}', '"into":"finish","key":"rows[0].id"')}>x</button>
  <button id="8" ${_rpc('tasks.finish', '{id: rows[1].id}', '"into":"finish","key":"rows[1].id"')}>x</button>
  <p id="rows"><!--lahg:each:island-1-b0--><template data-lahg-block="each" data-lahg-block-id="island-1-b0" data-lahg-each="rows" data-lahg-item="row" data-lahg-key="row.id"><i data-lahg-k="__tpl__" data-lahg-bind="$_rowStatus"></i></template><!--/lahg:each:island-1-b0--></p>
</div>''';

String _rows() =>
    [for (final row in _el('rows').querySelectorAll('i').items) row.textContent]
        .join(' ');

extension on NodeList {
  Iterable<Node> get items => [for (var i = 0; i < length; i++) item(i)!];
}

/// An action in one island, and queries in it and in two others.
final _reload =
    '''
<div data-lahg-island="form" data-lahg-state='{"title":"","open":null,"save":$_idle,"count":$_busy}' data-lahg-query='[{"service":"notes","method":"count","args":"{}","key":"count","slot":"pending"}]'>
  <input id="title" data-lahg-value="title" data-lahg-on='{"input":["title"]}' data-lahg-update='{"title":"\$event.target.value"}'>
  <button id="open" data-lahg-on='{"click":["open"]}' data-lahg-update='{"open":"{id: 1}"}'>open</button>
  <button id="save" ${_rpc('notes.add', '{title: title}', '"into":"save","reset":"title open","reload":"notes.list notes.count"')}>save</button>
  <p id="save-status" data-lahg-bind="save.status"></p>
  <p id="is-open" data-lahg-bind="open ? 'open' : 'closed'"></p>
  <p id="count" data-lahg-bind="count.status + ' ' + count.data"></p>
</div>
<div data-lahg-island="list" data-lahg-state='{"notes":$_busy}' data-lahg-query='[{"service":"notes","method":"list","args":"{}","key":"notes","slot":"pending"}]'>
  <p id="notes" data-lahg-bind="notes.status + ' ' + (notes.data || [])"></p>
</div>
<div data-lahg-island="other" data-lahg-state='{"users":$_busy}' data-lahg-query='[{"service":"users","method":"list","args":"{}","key":"users","slot":"pending"}]'>
  <p id="users" data-lahg-bind="users.status"></p>
</div>
<div data-lahg-island="same" data-lahg-state='{"notes":$_busy,"one":$_busy,"two":$_busy,"who":$_busy}' data-lahg-query='[{"service":"notes","method":"list","args":"{}","key":"notes","slot":"h0"},{"service":"notes","method":"find","args":"{page: 1}","key":"one","slot":"h1"},{"service":"notes","method":"find","args":"{page: 2}","key":"two","slot":"h2"},{"service":"","method":"who","args":"{}","key":"who","slot":"h3"}]'>
  <p id="same" data-lahg-bind="notes.status + ' ' + (notes.data || [])"></p>
  <p id="same-error" data-lahg-bind="notes.error"></p>
  <p id="same-code" data-lahg-bind="notes.error ? notes.error.code + ' ' + notes.error.status : 'none'"></p>
</div>''';

const _busy = '{"status":"busy","data":null,"error":null}';

void _type(String text) {
  final field = _el('title') as HTMLInputElement;
  field.value = text;
  field.dispatchEvent(Event('input', EventInit(bubbles: true)));
}

/// The names of the calls that wait for an answer.
List<String> get _waiting => [
  for (final call in _calls) call.url.split('/').last,
];

void main() {
  setUpAll(() async {
    _installFetch();
    final host = document.createElement('div')
      ..innerHTML = '$_page$_reload'.toJS;
    document.body!.append(host);
    runtime.main();
    await pumpEventQueue();
    // One request for the two islands that ask the same.
    expect(_waiting, [
      ...['notes.count', 'notes.list', 'users.list'],
      ...['notes.find', 'notes.find', 'who'],
    ]);
    expect(_calls[4].body, {
      'args': {'page': 2},
    });
    await _succeed(1);
    await _succeed(['a']);
    expect([_text('notes'), _text('same')], ['success a', 'success a']);
    for (var i = 0; i < 4; i++) {
      await _succeed([]);
    }
  });

  tearDown(() => expect(_calls, isEmpty, reason: 'a call without an answer'));

  test('an action is idle, busy, and then a success', () async {
    expect(_text('add-status'), 'idle');
    await _click('add');
    expect(_text('add-status'), 'busy');
    expect(_calls.single.url, '/_lahg/rpc/tasks.add');
    expect(_calls.single.body, {
      'args': {'title': 'Tea'},
    });
    await _succeed({'title': 'Tea!'});
    expect(_text('add-status'), 'success');
    expect(_text('add-data'), 'Tea!');
  });

  test('while it is busy, another run is ignored', () async {
    await _click('add');
    await _click('add');
    await _click('again');
    expect(_calls, hasLength(1));
    await _succeed({'title': 'once'});
    expect(_calls, isEmpty, reason: 'nor is it caught up on later');
    await _click('again');
    expect(_text('add-status'), 'busy');
    expect(_text('add-data'), 'once', reason: 'stays while it is busy');
    await _succeed({'title': 'twice'});
    expect(_text('add-data'), 'twice');
  });

  test('a failure says why, keeps the data and can be tried again', () async {
    await _click('add');
    await _succeed({'title': 'kept'});
    await _click('add');
    await _refuse('There is one already');
    expect(_text('add-status'), 'error');
    expect(_text('add-error'), 'There is one already');
    expect(_text('add-data'), 'kept');

    await _click('add');
    expect(_text('add-status'), 'busy');
    expect(_text('add-error'), 'none');
    _calls.removeAt(0).answer.completeError(StateError('offline'));
    await pumpEventQueue();
    expect(_text('add-status'), 'error');
    expect(_text('add-error'), 'The server cannot be reached');

    await _click('add');
    await _succeed({'title': 'new'});
    expect(_text('add-status'), 'success');
    expect(_text('add-error'), 'none');
  });

  test('it is busy from the click on, not from its turn', () async {
    await _click('add');
    await _click('load');
    expect(_text('load-status'), 'busy');
    expect(_calls, hasLength(1), reason: 'one after the other');
    await _succeed(null);
    expect(_text('load-status'), 'busy');
    expect(_calls.single.url, endsWith('tasks.list'));
    await _succeed(['a', 'b']);
    expect(_text('load-status'), 'success');
  });

  test('the answer also goes to the state that was named for it', () async {
    await _click('load');
    await _succeed(['c']);
    expect(_text('all'), 'c');
    await _click('load');
    await _refuse('no');
    expect(_text('all'), 'c');
  });

  test('runs with a key have a status each', () async {
    expect(_rows(), 'idle idle');
    await _click('7');
    await _click('7');
    expect(_rows(), 'busy idle');
    await _click('8');
    expect(_rows(), 'busy busy');
    expect(_calls.single.body, {
      'args': {'id': 7},
    });
    await _succeed(null);
    expect(_rows(), 'success busy');
    await _refuse('no');
    expect(_rows(), 'success error');
    expect(_text('add-status'), 'success', reason: 'another action');
  });

  test('a success resets state and loads the named queries again', () async {
    _type('b');
    await _click('open');
    expect(_text('is-open'), 'open');
    await _click('save');
    expect(_waiting, ['notes.add']);
    expect(_calls.single.body, {
      'args': {'title': 'b'},
    });
    await _succeed(null);
    expect((_el('title') as HTMLInputElement).value, '');
    expect(_text('is-open'), 'closed');
    expect(_text('save-status'), 'success');

    // In every island, only those that were named, with the old data meanwhile.
    expect(_waiting, ['notes.count', 'notes.list']);
    expect(_text('count'), 'success 1');
    expect(_text('notes'), 'success a');
    await _succeed(2);
    await _succeed(['a', 'b']);
    expect(_text('count'), 'success 2');
    expect(_text('notes'), 'success a,b');
  });

  test('a failure resets nothing and loads nothing', () async {
    _type('kept');
    await _click('open');
    await _click('save');
    await _refuse('no');
    expect((_el('title') as HTMLInputElement).value, 'kept');
    expect(_text('is-open'), 'open');
    expect(_waiting, isEmpty);
  });

  test('what changed while an action ran is not reset', () async {
    _type('first');
    await _click('save');
    _type('second');
    await _succeed(null);
    expect((_el('title') as HTMLInputElement).value, 'second');
    expect(_text('is-open'), 'closed', reason: 'that did not change');
    await _succeed(3);
    await _succeed(['c']);
  });

  test('of two answers to a query the one asked for last counts', () async {
    await _click('save');
    await _succeed(null);
    await _click('save');
    expect(_waiting, ['notes.count', 'notes.list', 'notes.add']);
    final [oldCount, oldList, add] = [..._calls];
    _calls
      ..clear()
      ..add(add);
    await _succeed(null);
    await _succeed(5);
    await _succeed(['new']);
    _calls.addAll([oldCount, oldList]);
    await _succeed(4);
    await _refuse('late');
    expect(_text('count'), 'success 5');
    expect(_text('notes'), 'success new');
  });

  test('a query that fails when loaded again keeps its data', () async {
    await _click('save');
    await _succeed(null);
    await _refuse('no');
    await _succeed(['new']);
    expect(_text('count'), 'error 5');
    // The next time there is something to wait for.
    await _click('save');
    await _succeed(null);
    expect(_text('count'), 'busy 5');
    await _succeed(6);
    await _succeed(['new']);
    expect(_text('count'), 'success 6');
  });

  test('the error of a query says what went wrong', () async {
    await _click('save');
    await _succeed(null);
    await _succeed(7);
    await _refuse('The list is locked');
    expect(_text('same-error'), 'The list is locked');
    expect(_text('same-code'), 'conflict 409');
    expect(_text('same'), 'error new', reason: 'the data stays');
    await _click('save');
    await _succeed(null);
    await _succeed(7);
    await _succeed(['new']);
    expect(_text('same-code'), 'none');
  });

  test('an answer for an island that is gone is dropped', () async {
    await _click('add');
    _el('add').closest('[data-lahg-island]')!.remove();
    await _succeed({'title': 'late'});
  });
}
