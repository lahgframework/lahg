// `<dialog open={open} data-lahg-modal>`: the state opens and closes a modal
// dialog, and hears about it when the browser closes one.
@TestOn('browser')
library;

import 'dart:js_interop';

import 'package:test/test.dart';
import 'package:web/web.dart';

import '../bin/runtime.dart' as runtime;

HTMLElement _el(String id) => document.getElementById(id)! as HTMLElement;
HTMLDialogElement _dialog(String id) => _el(id) as HTMLDialogElement;

/// Moves the focus from [field] to [next]. A browser reports no `blur` when
/// [field] did not have the focus: WebKit gives none in a window that is not
/// the active one, as in a headless run, and Firefox none below an open modal
/// dialog or while another frame has it. It is sent by hand then.
void _leave(HTMLElement field, HTMLElement next) {
  var left = false;
  final listener = ((Event _) => left = true).toJS;
  field.addEventListener('blur', listener);
  next.focus();
  field.removeEventListener('blur', listener);
  if (!left) field.dispatchEvent(FocusEvent('blur'));
}

void main() {
  setUpAll(() {
    // package:test hides the frame a suite runs in, and Firefox gives nothing
    // in a hidden frame the focus.
    (window.frameElement as HTMLElement?)?.style.visibility = 'visible';
    final host = document.createElement('div');
    host.innerHTML =
        r'''
<div data-lahg-island="d1" data-lahg-state='{"open":false,"closed":0}'>
  <button id="show" data-lahg-on='{"click":["open"]}' data-lahg-update='{"open":"true"}'>show</button>
  <dialog id="dialog" data-lahg-modal data-lahg-attrs='{"open":"open"}'
      data-lahg-on='{"close":["open","closed"]}' data-lahg-update='{"open":"false","closed":"closed + 1"}'>
    <button id="first">first</button>
    <button id="hide" data-lahg-on='{"click":["open"]}' data-lahg-update='{"open":"false"}'>hide</button>
  </dialog>
  <b id="closed" data-lahg-bind="closed">0</b>
</div>
<div data-lahg-island="d2" data-lahg-state='{"open":true}'>
  <dialog id="initial" open data-lahg-modal data-lahg-attrs='{"open":"open"}'><button id="end" data-lahg-on='{"click":["open"]}' data-lahg-update='{"open":"false"}'>x</button></dialog>
</div>
<div data-lahg-island="d3" data-lahg-state='{"on":false,"text":"","left":0}'>
  <input id="box" type="checkbox" data-lahg-attrs='{"checked":"on"}' data-lahg-on='{"change":["on"]}' data-lahg-update='{"on":"$event.target.checked"}'>
  <button id="flip" data-lahg-on='{"click":["on"]}' data-lahg-update='{"on":"!on"}'>flip</button>
  <input id="text" data-lahg-on='{"blur":["left"]}' data-lahg-update='{"left":"left + 1"}'>
  <b id="left" data-lahg-bind="left">0</b>
</div>
<div data-lahg-island="d4" data-lahg-state='{"form":{"text":"","touched":{}},"name":"text"}'>
  <input id="both" data-lahg-on='{"input":["form"],"blur":["form"]}' data-lahg-update='{"form":"{...form, ...{[name]: $event.target.value}}","blur form":"{...form, touched: {...form.touched, ...{text: true}}}"}'>
  <b id="state" data-lahg-bind="form.text + (form.touched.text ? '!' : '?')">?</b>
</div>
'''
            .toJS;
    document.body!.append(host);
    runtime.main();
  });

  test('one rendered open becomes modal', () async {
    expect(_dialog('initial').matches(':modal'), isTrue);
    _el('end').click();
    await pumpEventQueue();
    expect(_dialog('initial').open, isFalse);
  });

  test('opens on top of the page and takes the focus', () async {
    _el('show').focus();
    _el('show').click();
    await pumpEventQueue();
    expect(_dialog('dialog').matches(':modal'), isTrue);
    expect(document.activeElement!.id, 'first');
  });

  test('closing it from the state gives the focus back', () async {
    _el('hide').click();
    await pumpEventQueue();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(_dialog('dialog').open, isFalse);
    expect(document.activeElement!.id, 'show');
    // The state knew already: its handler for `close` did not run.
    expect(_el('closed').textContent, '0');
  });

  test('closed by the browser, the state follows', () async {
    _el('show').click();
    await pumpEventQueue();
    _dialog('dialog').close(); // what Escape does
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(_el('closed').textContent, '1');
    _el('show').click();
    await pumpEventQueue();
    expect(_dialog('dialog').matches(':modal'), isTrue);
    _el('hide').click();
    await pumpEventQueue();
  });

  test('closed twice by the state before the browser says so', () async {
    final before = _el('closed').textContent;
    var events = 0;
    final count = ((Event _) => events++).toJS;
    _dialog('dialog').addEventListener('close', count);
    // No timers in between: both `close` events are still to come.
    for (var i = 0; i < 2; i++) {
      _el('show').click();
      await Future<void>.microtask(() {});
      expect(_dialog('dialog').matches(':modal'), isTrue);
      _el('hide').click();
      await Future<void>.microtask(() {});
      expect(_dialog('dialog').open, isFalse);
    }
    expect(events, 0);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    _dialog('dialog').removeEventListener('close', count);
    expect(events, 2);
    expect(_el('closed').textContent, before);

    // And the next one the browser closes is news again.
    _el('show').click();
    await pumpEventQueue();
    _dialog('dialog').close();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(_el('closed').textContent, '${int.parse(before!) + 1}');
  });

  test('a box follows the state after it was clicked', () async {
    final box = _el('box') as HTMLInputElement;
    box.click();
    await pumpEventQueue();
    expect(box.checked, isTrue);
    _el('flip').click();
    await pumpEventQueue();
    expect(box.checked, isFalse);
    _el('flip').click();
    await pumpEventQueue();
    expect(box.checked, isTrue);
  });

  test('blur reaches the island', () async {
    _el('text').focus();
    _leave(_el('text'), _el('box'));
    await pumpEventQueue();
    expect(_el('left').textContent, '1');
  });

  test('two events of one field change different parts of it', () async {
    final field = _el('both') as HTMLInputElement..focus();
    field.value = 'hi';
    field.dispatchEvent(InputEvent('input', InputEventInit(bubbles: true)));
    await pumpEventQueue();
    expect(_el('state').textContent, 'hi?');
    _leave(field, _el('box'));
    await pumpEventQueue();
    expect(_el('state').textContent, 'hi!');
  });
}
