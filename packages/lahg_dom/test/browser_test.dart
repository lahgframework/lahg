@TestOn('browser')
library;

import 'dart:js_interop';

import 'package:lahg_dom/browser.dart';
import 'package:lahg_dom/lahg_dom.dart';
import 'package:test/test.dart';
import 'package:web/web.dart';

Element _el(String id) => document.getElementById(id)!;

void _run(String id, String method, [List<Object?> arguments = const []]) =>
    runElementMethod(
      _el(id),
      method,
      arguments,
      find: (argument) =>
          argument is String ? document.getElementById(argument) : null,
    );

String? get _focused => document.activeElement?.id;

Future<void> _frame() async {
  await Future<void>.delayed(const Duration(milliseconds: 60));
}

void main() {
  final host = document.createElement('div');

  // package:test hides the frame a suite runs in. Firefox gives nothing in a
  // hidden frame the focus, and draws it only once a second.
  setUpAll(() {
    (window.frameElement as HTMLElement?)?.style.visibility = 'visible';
  });

  setUp(() {
    host.innerHTML =
        '''
<div id="list">
  <button id="a" role="menuitem">A</button>
  <button id="gone" role="menuitem" hidden>-</button>
  <button id="off" role="menuitem" disabled>-</button>
  <button id="b" role="menuitem">B</button>
  <a id="c" href="#c">C</a>
</div>
<input id="field" value="some text">
<form id="form"><input id="named" name="n" value="first"></form>
<div id="box" style="width:100px;height:50px;overflow:auto">
  <div style="width:300px;height:400px">long</div>
</div>
<div id="tip" popover="manual" style="width:80px;height:20px;padding:0;border:0">tip</div>
<button id="anchor" style="position:absolute;left:200px;top:100px;width:100px;height:30px;padding:0">x</button>
'''
            .toJS;
    document.body!.append(host);
  });

  tearDown(() => host.remove());

  test('every method and value of the contract is there', () {
    for (final name in elementValues.keys) {
      expect(() => readElementValue(_el('box'), name), returnsNormally);
    }
    for (final name in windowValues.keys) {
      expect(
        readWindowValue(name).runtimeType,
        windowValues[name]!.first.runtimeType,
        reason: name,
      );
    }
    expect(() => _run('a', 'jump'), throwsArgumentError);
  });

  test('the focus moves through what can have it, and around', () {
    _run('list', 'focusFirst');
    expect(_focused, 'a');
    _run('list', 'focusNext');
    expect(_focused, 'b');
    _run('list', 'focusNext');
    expect(_focused, 'c');
    _run('list', 'focusNext');
    expect(_focused, 'a');
    _run('list', 'focusPrevious');
    expect(_focused, 'c');

    _run('list', 'focusLast', ['[role=menuitem]']);
    expect(_focused, 'b');
    _run('list', 'focusNext', ['[role=menuitem]']);
    expect(_focused, 'a');

    _run('a', 'blur');
    _run('list', 'focusPrevious');
    expect(_focused, 'c', reason: 'from outside to the last');
    _run('list', 'focusNext', ['.none']);
    expect(_focused, 'c');
  });

  test('text is selected, forms are reset', () {
    _run('field', 'select');
    expect((_el('field') as HTMLInputElement).selectionEnd, 9);

    (_el('named') as HTMLInputElement).value = 'second';
    expect(readElementValue(_el('named'), 'value'), 'second');
    _run('form', 'reset');
    expect(readElementValue(_el('named'), 'value'), 'first');
  });

  test('scrolling and measuring', () {
    _run('box', 'scrollTo', [
      {'top': 40, 'left': 10},
    ]);
    _run('box', 'scrollBy', [
      {'top': 5},
    ]);
    expect(readElementValue(_el('box'), 'scrollTop'), 45);
    expect(readElementValue(_el('box'), 'scrollLeft'), 10);
    expect(readElementValue(_el('box'), 'width'), 100);
    expect(readElementValue(_el('box'), 'scrollHeight'), 400);
    expect(() => _run('box', 'scrollTo', [5]), throwsArgumentError);
    expect(readElementValue(null, 'exists'), false);
    expect(readElementValue(null, 'width'), isNull);
  });

  test('a popover is shown next to its anchor and follows it', () async {
    // Before it opens, too.
    _run('tip', 'placeBy', ['anchor', 'bottom-start']);
    _run('tip', 'showPopover');
    _run('tip', 'showPopover'); // is no error
    expect(readElementValue(_el('tip'), 'isOpen'), true);
    expect(readElementValue(_el('tip'), 'left'), 200);
    expect(readElementValue(_el('tip'), 'top'), 134);
    expect(_el('tip').getAttribute('data-lahg-side'), 'bottom-start');

    (_el('anchor') as HTMLElement).style.top = '200px';
    window.dispatchEvent(Event('resize'));
    expect(readElementValue(_el('tip'), 'top'), 234);

    _run('tip', 'hidePopover');
    _run('tip', 'hidePopover');
    expect(readElementValue(_el('tip'), 'isOpen'), false);

    expect(() => _run('tip', 'placeBy', ['none']), throwsArgumentError);
    expect(
      () => _run('tip', 'placeBy', ['anchor', 'below']),
      throwsArgumentError,
    );
  });

  test('what controls a popover says whether it is open', () async {
    final field = _el('field')
      ..setAttribute('aria-expanded', 'false')
      ..setAttribute('aria-controls', 'other tip');
    _run('tip', 'placeBy', ['field', 'bottom-start']);
    _run('tip', 'showPopover');
    expect(field.getAttribute('aria-expanded'), 'true');
    expect(_el('anchor').hasAttribute('aria-expanded'), isFalse);
    final width = readElementValue(_el('field'), 'width');
    final given = (_el('tip') as HTMLElement).style.getPropertyValue(
      '--lahg-anchor-width',
    );
    expect(
      double.parse(given.replaceFirst('px', '')),
      closeTo(width! as num, 0.1),
    );
    _run('tip', 'hidePopover');
    expect(field.getAttribute('aria-expanded'), 'false');
    _run('tip', 'togglePopover');
    expect(field.getAttribute('aria-expanded'), 'true');
    _run('tip', 'hidePopover');
  });

  test('what is dragged and pasted brings its text', () {
    DragEvent drag(String type, DataTransfer data) =>
        DragEvent(type, DragEventInit(dataTransfer: data));

    final data = DataTransfer();
    final item = _el('anchor')..setAttribute('data-lahg-drag', 'list 2');
    startDrag(drag('dragstart', data), item);
    expect(eventDetails(drag('drop', data))['data'], 'list 2');

    // Something to carry, for browsers that need it, but not over the own.
    final empty = DataTransfer();
    startDrag(drag('dragstart', empty), _el('a'));
    expect(empty.items.length, 1);
    final link = DataTransfer()..setData('text/plain', 'https://a.example');
    startDrag(drag('dragstart', link), _el('c'));
    expect(link.getData('text/plain'), 'https://a.example');
    startDrag(Event('dragstart'), item);

    expect(
      eventDetails(InputEvent('input', InputEventInit(data: 'x')))['data'],
      'x',
    );
    expect(eventDetails(Event('drop')).containsKey('data'), isFalse);
    expect(eventDetails(Event('paste')).containsKey('data'), isFalse);
  });

  test('the window is followed until that ends', () async {
    var changes = 0;
    final stop = watchWindow({'width', 'scrollY'}, () => changes++);
    window.dispatchEvent(Event('resize'));
    window.dispatchEvent(Event('resize'));
    await _frame();
    expect(changes, 1, reason: 'once per frame');
    window.dispatchEvent(Event('offline'));
    await _frame();
    expect(changes, 1, reason: 'not asked for');
    stop();
    window.dispatchEvent(Event('resize'));
    await _frame();
    expect(changes, 1);

    runWindowMethod('setTitle', ['New']);
    expect(document.title, 'New');
    expect(() => runWindowMethod('close', []), throwsArgumentError);
  });

  test('events say what was pressed', () {
    final press = KeyboardEvent(
      'keydown',
      KeyboardEventInit(key: 'k', ctrlKey: true),
    );
    final details = eventDetails(press);
    expect(details['key'], 'k');
    expect(details['ctrlKey'], true);
    expect(details.containsKey('clientX'), isFalse);
    expect(isPressOf(press, [KeyCombo.parse('Ctrl+K')]), isTrue);
    expect(isPressOf(press, [KeyCombo.parse('Escape')]), isFalse);
    expect(isPressOf(Event('keydown'), [KeyCombo.parse('Escape')]), isFalse);
    expect(
      eventDetails(MouseEvent('click', MouseEventInit(clientX: 5)))['clientX'],
      5,
    );
  });
}
