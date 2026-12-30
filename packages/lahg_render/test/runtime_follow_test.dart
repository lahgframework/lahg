// Queries whose input has state in it: when they are asked again, and which
// answer counts. The markup is what lahg_compiler writes.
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
final List<({String input, Completer<Response> answer})> _calls = [];

List<String> get _asked => [for (final call in _calls) call.input];

Future<void> _answer(Object? data, {int call = 0}) async {
  _calls
      .removeAt(call)
      .answer
      .complete(Response(jsonEncode({'success': true, 'data': data}).toJS));
  await pumpEventQueue();
}

Future<void> _fail() async {
  _calls
      .removeAt(0)
      .answer
      .complete(Response('{}'.toJS, ResponseInit(status: 500)));
  await pumpEventQueue();
}

Element _el(String id) => document.getElementById(id)!;

String _text(String id) => _el(id).textContent!.trim();

/// Long enough for what is asked at once, and too short for a pause.
Future<void> _soon() => Future<void>.delayed(const Duration(milliseconds: 30));

Future<void> _pause() =>
    Future<void>.delayed(const Duration(milliseconds: 400));

Future<void> _click(String id) async {
  (_el(id) as HTMLElement).click();
  await _soon();
}

Future<void> _type(String text) async {
  (_el('field') as HTMLInputElement).value = text;
  _el('field').dispatchEvent(Event('input', EventInit(bubbles: true)));
  await _soon();
}

const _busy = '{"status":"busy","data":null,"error":null}';

String _query(String args) =>
    'data-lahg-query=\'[{"service":"tasks","method":"find","args":"$args","key":"found","slot":"h0"}]\'';

String _set(String id, String key, String value) =>
    '<button id="$id" data-lahg-on=\'{"click":["$key"]}\' data-lahg-update=\'{"$key":"$value"}\'>x</button>';

final _page =
    '''
<div data-lahg-island="one" data-lahg-state='{"text":"","page":1,"other":1,"found":$_busy}' data-lahg-share='{"text":"text"}' ${_query('{text: text, page: page}')}>
  <input id="field" data-lahg-value="text" data-lahg-on='{"input":["text"]}' data-lahg-update='{"text":"\$event.target.value"}'>
  ${_set('next', 'page', 'page + 1')}
  ${_set('previous', 'page', 'page - 1')}
  ${_set('unrelated', 'other', 'other + 1')}
  <p id="found" data-lahg-bind="found.status + ' ' + found.data"></p>
</div>
<div data-lahg-island="two" data-lahg-state='{"word":"","found":$_busy}' data-lahg-share='{"word":"text"}' ${_query('{text: word, page: 1}')}>
  <p id="same" data-lahg-bind="found.data"></p>
</div>''';

void main() {
  setUpAll(() async {
    globalContext['fetch'] = ((JSAny url, RequestInit init) {
      final answer = Completer<Response>();
      final body = jsonDecode((init.body! as JSString).toDart) as Map;
      final args = body['args'] as Map;
      _calls.add((input: '${args['text']}/${args['page']}', answer: answer));
      return answer.future.toJS;
    }).toJS;
    final host = document.createElement('div')..innerHTML = _page.toJS;
    document.body!.append(host);
    runtime.main();
    await _soon();
  });

  tearDown(() => expect(_calls, isEmpty));

  test('asks once when the page opens', () async {
    expect(_asked, ['/1']);
    await _answer('all');
    expect(_text('found'), 'success all');
    expect(_text('same'), 'all');
  });

  test('asks again at once after a click, and shows what it has', () async {
    await _click('next');
    expect(_asked, ['/2']);
    expect(_text('found'), 'success all');
    await _answer('second');
    expect(_text('found'), 'success second');
    expect(_text('same'), 'all');
    await _click('previous');
    await _answer('all');
  });

  test('waits for a pause while somebody types, and shares', () async {
    await _type('T');
    await _type('Te');
    await _type('Tea');
    expect(_asked, isEmpty);
    await _pause();
    expect(_asked, ['Tea/1']);
    await _answer('tea');
    expect(_text('found'), 'success tea');
    expect(_text('same'), 'tea');
  });

  test('does not ask for what it has asked already', () async {
    await _click('unrelated');
    await _type('Teas');
    await _type('Tea');
    await _pause();
    expect(_asked, isEmpty);
  });

  test('the answer to the last input counts', () async {
    await _click('next');
    await _click('next');
    expect(_asked, ['Tea/2', 'Tea/3']);
    await _answer('three', call: 1);
    await _answer('two');
    expect(_text('found'), 'success three');

    // Also when the last input is one that was answered before.
    await _click('next');
    await _click('previous');
    expect(_asked, ['Tea/4', 'Tea/3']);
    await _answer('four');
    expect(_text('found'), 'success three');
    await _answer('three again');
    expect(_text('found'), 'success three again');
  });

  test('a click does not wait for the pause after typing', () async {
    await _type('Milk');
    await _click('next');
    expect(_asked, ['Milk/4', 'Milk/1']);
    await _answer('milk');
    await _answer('milk one');
    await _pause();
    expect(_asked, isEmpty);
    expect(_text('found'), 'success milk');
    expect(_text('same'), 'milk one');
  });

  test('after a failure the next input is asked as well', () async {
    await _click('next');
    await _fail();
    expect(_text('found'), 'error milk');
    await _click('next');
    expect(_text('found'), 'busy milk');
    await _answer('six');
    expect(_text('found'), 'success six');
  });
}
