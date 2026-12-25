// Server calls from an island: outcome targets, failures, CSRF tokens. The
// server is a stand-in for window.fetch.
@TestOn('browser')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:test/test.dart';
import 'package:web/web.dart';

import '../bin/runtime.dart' as runtime;

typedef Answer = ({int status, String body, Map<String, String> headers});

Answer answer(Object? json, {int status = 200, String? csrf}) =>
    (status: status, body: jsonEncode(json), headers: {'X-Lahg-CSRF': ?csrf});

Answer refused(String code, {int status = 403, String? csrf, Object? fields}) =>
    answer(
      {
        'success': false,
        'error': {
          'code': code,
          'message': 'Refused: $code',
          if (fields != null) 'details': {'fields': fields},
        },
      },
      status: status,
      csrf: csrf,
    );

final List<({String url, Object? body, String? csrf})> calls = [];
late FutureOr<Answer> Function() server;

void installFetch() {
  Future<Response> fetch(JSString url, RequestInit init) async {
    final headers = Headers(init.headers);
    calls.add((
      url: url.toDart,
      body: init.body == null
          ? null
          : jsonDecode((init.body! as JSString).toDart),
      csrf: headers.get('X-Lahg-CSRF'),
    ));
    final reply = await server();
    return Response(
      reply.body.toJS,
      ResponseInit(
        status: reply.status,
        headers: reply.headers.jsify()! as JSObject,
      ),
    );
  }

  globalContext['fetch'] = ((JSString url, RequestInit init) => fetch(
    url,
    init,
  ).toJS).toJS;
}

Element _el(String id) => document.getElementById(id)!;
String _text(String id) => _el(id).textContent ?? '';

Future<void> _click(String id) async {
  (_el(id) as HTMLElement).click();
  await pumpEventQueue();
}

void main() {
  setUpAll(() async {
    installFetch();
    final meta = document.createElement('meta')
      ..setAttribute('name', 'lahg-csrf')
      ..setAttribute('content', 'token-1');
    document.head!.append(meta);
    final host = document.createElement('div');
    String rpc(String extra) =>
        '{"click":{"action":"notes.add","args":"{title: title}"$extra}}';
    const listState = '{"notes":[{"id":7}],"picked":0}';
    const row =
        '<button class="drop" data-lahg-rpc=\'{"click":{"action":"notes.drop","args":"{id: note.id}"}}\'>x</button>'
        '<b data-lahg-on=\'{"click":["picked"]}\' data-lahg-update=\'{"picked":"note.id"}\'>y</b>';
    host.innerHTML =
        '''
<div data-lahg-island="island-1" data-lahg-state='{"title":"Milk","note":null,"problem":null,"saving":false,"count":0}'>
  <button id="full" data-lahg-rpc='${rpc(',"data":"note","error":"problem","busy":"saving"')}'>add</button>
  <button id="plain" data-lahg-rpc='${rpc('')}'>add</button>
  <span id="note" data-lahg-bind="note ? note.title : 'none'"></span>
  <span id="count" data-lahg-bind="count"></span>
  <span id="saving" data-lahg-bind="saving ? 'busy' : 'idle'"></span>
  <span id="problem" data-lahg-bind="problem ? problem.code + '/' + problem.status + '/' + (problem.fields.title || '-') : 'fine'"></span>
</div>
<div data-lahg-island="island-2" data-lahg-state='$listState'>
  <ul id="rows"><!--lahg:each:island-2-b0--><li data-lahg-k="7">$row</li><template data-lahg-block="each" data-lahg-block-id="island-2-b0" data-lahg-each="notes" data-lahg-item="note" data-lahg-key="note.id"><li data-lahg-k="__tpl__">$row</li></template><!--/lahg:each:island-2-b0--></ul>
  <span id="picked" data-lahg-bind="picked"></span>
</div>
<button id="away" data-lahg-post="https://elsewhere.example/x">x</button>'''
            .toJS;
    document.body!.append(host);
    final payload = document.createElement('script')
      ..id = '__lahg_hydration__'
      ..setAttribute('type', 'application/json')
      ..textContent =
          '{"version":1,"islands":[{"id":"island-1","component":"A",'
          '"state":{"title":"Milk","note":null,"problem":null,"saving":false,"count":0}},'
          '{"id":"island-2","component":"B","state":$listState}]}';
    document.body!.append(payload);
    runtime.main();
    await pumpEventQueue();
  });

  setUp(calls.clear);

  test('the answer goes where the page asked for it', () async {
    final gate = Completer<Answer>();
    server = () => gate.future;
    await _click('full');
    expect(_text('saving'), 'busy');
    gate.complete(
      answer({
        'success': true,
        'data': {'title': 'Milk!', 'count': 9},
      }),
    );
    await pumpEventQueue();
    expect(calls.single.url, '/_lahg/rpc/notes.add');
    expect(calls.single.body, {
      'args': {'title': 'Milk'},
    });
    expect(_text('note'), 'Milk!');
    expect(_text('saving'), 'idle');
    expect(_text('count'), '0', reason: 'not merged when a target is named');
  });

  test('without targets an object is merged into the state', () async {
    server = () => answer({
      'success': true,
      'data': {'count': 5},
    });
    await _click('plain');
    expect(_text('count'), '5');
    server = () => answer({
      'state': {'count': 6},
    });
    await _click('plain');
    expect(_text('count'), '6');
  });

  test('failures reach the page and clear with the next success', () async {
    server = () => refused(
      'validation_error',
      status: 422,
      fields: {'title': 'is required'},
    );
    await _click('full');
    expect(_text('problem'), 'validation_error/422/is required');
    expect(_el('full').classList.contains('lahg-error'), isTrue);
    expect(_text('note'), 'Milk!', reason: 'a failure changes no data');

    server = () => (
      status: 502,
      body: '<h1>proxy</h1>',
      headers: const <String, String>{},
    );
    await _click('full');
    expect(_text('problem'), 'http_error/502/-');

    server = () => throw StateError('offline');
    await _click('full');
    expect(_text('problem'), 'network_error/0/-');
    expect(_text('saving'), 'idle');

    server = () => answer({'success': true, 'data': null});
    await _click('full');
    expect(_text('problem'), 'fine');
    expect(_text('note'), 'none');
    expect(_el('full').classList.contains('lahg-error'), isFalse);
  });

  test('handlers in a list act on their own row', () async {
    server = () => answer({
      'state': {
        'notes': [
          {'id': 8},
          {'id': 9},
        ],
      },
    });
    Future<void> clickRow(int index, String tag) async {
      final row = _el('rows').querySelectorAll('li').item(index)! as Element;
      (row.querySelector(tag)! as HTMLElement).click();
      await pumpEventQueue();
    }

    await clickRow(0, 'b');
    expect(_text('picked'), '7');
    await clickRow(0, 'button');
    expect(calls.last.body, {
      'args': {'id': 7},
    });
    // Rows created in the browser work the same.
    await clickRow(1, 'button');
    expect(calls.last.body, {
      'args': {'id': 9},
    });
    await clickRow(0, 'b');
    expect(_text('picked'), '8');
  });

  test('the CSRF token is sent, renewed and retried once', () async {
    server = () => answer({'success': true, 'data': 1}, csrf: 'token-2');
    await _click('full');
    expect(calls.map((c) => c.csrf), ['token-1']);
    await _click('full');
    expect(calls.last.csrf, 'token-2');

    calls.clear();
    server = () => calls.length == 1
        ? refused('csrf_expired', csrf: 'token-3')
        : answer({'success': true, 'data': 1});
    await _click('full');
    expect(calls.map((c) => c.csrf), ['token-2', 'token-3']);
    expect(_text('problem'), 'fine');

    // Never in a loop, and never for another refusal.
    calls.clear();
    server = () => refused('csrf_expired', csrf: 'token-4');
    await _click('full');
    expect(calls, hasLength(2));
    calls.clear();
    server = () => refused('permission_denied', csrf: 'token-5');
    await _click('full');
    expect(calls, hasLength(1));
  });

  test('another origin neither gets the token nor replaces it', () async {
    server = () => answer({}, csrf: 'evil');
    await _click('away');
    expect(calls.single.csrf, isNull);
    server = () => answer({'success': true, 'data': 1});
    await _click('full');
    expect(calls.last.csrf, isNot(anyOf(isNull, 'evil')));
  });
}
