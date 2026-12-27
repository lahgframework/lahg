// `data-lahg-copy`: a button copies the text of an element near it.
@TestOn('browser')
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:test/test.dart';
import 'package:web/web.dart';

import '../bin/runtime.dart' as runtime;

HTMLElement _el(String id) => document.getElementById(id)! as HTMLElement;
String? _text(String id) => _el(id).textContent;

/// What `navigator.clipboard` is for a test: the real one belongs to whoever
/// runs it, and is not there for every address.
void _clipboard(JSAny? value) {
  final descriptor = JSObject()
    ..['value'] = value
    ..['configurable'] = true.toJS;
  (globalContext['Object']! as JSObject).callMethod(
    'defineProperty'.toJS,
    window.navigator,
    'clipboard'.toJS,
    descriptor,
  );
}

void main() {
  final copied = <String>[];

  JSObject working() => JSObject()
    ..['writeText'] = ((JSString text) {
      copied.add(text.toDart);
      return Future<void>.value().toJS;
    }).toJS;

  setUpAll(() {
    (window.frameElement as HTMLElement?)?.style.visibility = 'visible';
    final host = document.createElement('div');
    host.innerHTML =
        '''
<pre>the first one of the page</pre>
<section>
  <figure>
    <div>
      <b role="status" id="said"></b>
      <button id="copy" data-lahg-copy="pre" data-lahg-copied="Done" data-lahg-uncopied="Refused"><i id="icon">c</i></button>
    </div>
    <pre id="source">  <i>if</i> (a &lt; b) {
  }

</pre>
  </figure>
  <pre>another</pre>
</section>
<p><input id="field" value=" as it is "><button id="copy-field" data-lahg-copy="input">c</button></p>
<p role="status" id="other">Other</p>
<button id="nothing" data-lahg-copy="#absent" data-lahg-copied="Done">c</button>
<div data-lahg-island="c1" data-lahg-state='{"n":0}'>
  <code id="count" data-lahg-bind="n">0</code>
  <button id="both" data-lahg-copy="code" data-lahg-on='{"click":["n"]}' data-lahg-update='{"n":"n + 1"}'>c</button>
</div>
'''
            .toJS;
    document.body!.append(host);
    runtime.main();
  });

  setUp(() {
    copied.clear();
    _clipboard(working());
    window.getSelection()!.removeAllRanges();
  });

  test(
    'copies the nearest match, without the empty lines at its end',
    () async {
      _el('icon').click();
      await pumpEventQueue();
      expect(copied, ['  if (a < b) {\n  }']);
      expect(_text('said'), 'Done');
      expect(window.getSelection().toString(), isEmpty);
    },
  );

  test('takes the message away, two seconds after the last click', () async {
    _el('copy').click();
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    _el('copy').click();
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    expect(_text('said'), 'Done');
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    expect(_text('said'), isEmpty);
    expect(copied, hasLength(2));
  });

  test('selects the text where the browser has no clipboard', () async {
    _clipboard(null);
    _el('copy').click();
    await pumpEventQueue();
    expect(_text('said'), 'Refused');
    expect(window.getSelection().toString(), contains('if (a < b) {'));
  });

  test('selects the text where the browser refuses', () async {
    _clipboard(
      JSObject()
        ..['writeText'] = ((JSString text) {
          return Future<void>.error(StateError('no')).toJS;
        }).toJS,
    );
    _el('copy').click();
    await pumpEventQueue();
    expect(_text('said'), 'Refused');
    expect(window.getSelection().toString(), contains('if (a < b) {'));

    _el('copy-field').click();
    await pumpEventQueue();
    final field = _el('field') as HTMLInputElement;
    expect((field.selectionStart, field.selectionEnd), (0, 10));
  });

  test('copies what is in a field, and leaves other messages alone', () async {
    _el('copy-field').click();
    await pumpEventQueue();
    expect(copied, [' as it is ']);
    expect(_text('other'), 'Other');
  });

  test('does nothing when there is nothing to copy', () async {
    _el('nothing').click();
    await pumpEventQueue();
    expect(copied, isEmpty);
    expect(_text('other'), 'Other');
  });

  test('a handler of the button runs as well, after copying', () async {
    _el('both').click();
    await pumpEventQueue();
    expect(copied, ['0']);
    expect(_text('count'), '1');
  });
}
