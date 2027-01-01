// What components do with the page itself: events that are listened to on
// demand, `cycle.on`, timers and values of the window, and that they end.
@TestOn('browser')
library;

import 'dart:js_interop';

import 'package:lahg_render/src/browser/island_loader.dart';
import 'package:lahg_render/src/browser/islands.dart';
import 'package:test/test.dart';
import 'package:web/web.dart';

import '../bin/runtime.dart' as runtime;

late HTMLElement host;

Element _el(String id) => document.getElementById(id)!;
String _text(String id) => _el(id).textContent!;

Future<void> _wait([int milliseconds = 0]) =>
    Future<void>.delayed(Duration(milliseconds: milliseconds));

String _island(String state, String content, [String extra = '']) =>
    '<div id="island" data-lahg-island="i1" data-lahg-state=\'$state\' '
    '$extra>$content</div>';

Future<void> _start(String html) async {
  host.innerHTML = html.toJS;
  bindIslands();
  await _wait();
}

/// Replaces the element `box` as an answer of the server does.
Future<void> _swap(String html) async {
  final page = '<div id="box" data-new="1">$html</div>';
  final blob = Blob([page.toJS].toJS, BlobPropertyBag(type: 'text/html'));
  final go = document.createElement('button') as HTMLElement
    ..setAttribute('data-lahg-get', URL.createObjectURL(blob))
    ..setAttribute('data-lahg-target', '#box');
  host.append(go);
  _el('box').removeAttribute('data-new');
  go.click();
  for (var i = 0; i < 100 && !_el('box').hasAttribute('data-new'); i++) {
    await _wait(10);
  }
  expect(_el('box').hasAttribute('data-new'), isTrue, reason: 'no swap');
  go.remove();
  await _wait();
}

void _press(Element target, String key) => target.dispatchEvent(
  KeyboardEvent('keydown', KeyboardEventInit(key: key, bubbles: true)),
);

const _add = '"steps":[{"set":"n","to":"n + 1"}]';
const _shown = '<b id="n" data-lahg-bind="n">0</b>';

void main() {
  setUpAll(runtime.main);

  setUp(() {
    host = document.createElement('div') as HTMLElement;
    document.body!.append(host);
  });

  tearDown(() {
    disposeAllIslands();
    host.remove();
  });

  test('an event is listened to when an element says so', () async {
    const key =
        'data-lahg-events="keyup" '
        'data-lahg-on=\'{"keyup":["n"]}\' '
        'data-lahg-update=\'{"n":"\$event.key"}\'';
    await _start(
      _island(
        '{"n":0,"on":false}',
        '''
$_shown<button id="on" data-lahg-on='{"click":["on"]}' data-lahg-update='{"on":"!on"}'>+</button>
<!--lahg:block:x--><template data-lahg-block-id="x" data-lahg-branch="1" data-lahg-kind="show" data-lahg-test="on"><input id="late" $key></template><!--/lahg:block-->''',
      ),
    );
    (_el('on') as HTMLElement).click();
    await _wait();
    _el('late').dispatchEvent(
      KeyboardEvent('keyup', KeyboardEventInit(key: 'q', bubbles: true)),
    );
    await _wait();
    expect(_text('n'), 'q', reason: 'it came with a template');
  });

  test('an event goes to the nearest element that handles it', () async {
    await _start(
      _island(
        '{"n":0,"m":0}',
        '''
$_shown<b id="m" data-lahg-bind="m">0</b>
<div data-lahg-on='{"change":["n"]}' data-lahg-update='{"n":"n + 1"}'>
<div id="own" data-lahg-events="scroll" data-lahg-on='{"scroll":["m"]}' data-lahg-update='{"m":"m + 1"}'>
<input id="field" data-lahg-rpc='{"click":{"action":"a.b","args":"{}","error":"m"}}'></div></div>''',
      ),
    );
    _el('field').dispatchEvent(Event('change', EventInit(bubbles: true)));
    await _wait();
    expect(_text('n'), '1');
    // One that is about its own element stays there. "error" is no event here.
    _el('field').dispatchEvent(Event('scroll'));
    _el('field').dispatchEvent(Event('error'));
    await _wait();
    expect(_text('m'), '0');
    _el('own').dispatchEvent(Event('scroll'));
    await _wait();
    expect(_text('m'), '1');
  });

  test(
    'cycle.on hears the page while it is wanted, and as long as it is there',
    () async {
      await _start(
        _island(
          '{"n":0,"on":false}',
          '''
$_shown<button id="on" data-lahg-on='{"click":["on"]}' data-lahg-update='{"on":"!on"}'>+</button>
<i id="inside" data-lahg-ref="e1"><u id="deep">x</u></i>
<p data-lahg-listen='[{"on":"keydown","keys":["Escape"],"when":"on",$_add},{"on":"click","outside":["e1"],"when":"on",$_add}]'></p>''',
        ),
      );
      Future<void> shows(String expected, String why) async {
        await _wait();
        expect(_text('n'), expected, reason: why);
      }

      _press(host, 'Escape');
      await shows('0', 'not wanted');
      (_el('on') as HTMLElement).click();
      await shows('0', 'not the click that made it wanted');
      _press(host, 'Escape');
      await shows('1', 'wanted');
      _press(host, 'Enter');
      await shows('1', 'another key');
      (_el('deep') as HTMLElement).click();
      await shows('1', 'inside');
      host.click();
      await shows('2', 'outside');
      final n = _el('n');
      disposeIsland('i1');
      host.click();
      await _wait();
      expect(n.textContent, '2', reason: 'gone');
    },
  );

  test(
    'a timer goes on after a swap elsewhere, and ends with its element',
    () async {
      await _start(
        '<div id="box"></div>${_island('{"n":0,"m":0}', '''
$_shown<b id="m" data-lahg-bind="m">0</b>
<p data-lahg-timers='[{"after":"1000",$_add},{"every":"30","steps":[{"set":"m","to":"m + 1"}]}]'></p>''')}',
      );
      // A busy machine holds things up: there is half a second for that.
      await _wait(400);
      await _swap('new');
      expect(_text('n'), '0');
      await _wait(750);
      expect(_text('n'), '1', reason: '1000 from the start, not from the swap');
      await _swap('newer');
      await _wait(1100);
      expect(_text('n'), '1', reason: 'once');
      expect(int.parse(_text('m')), greaterThan(4));

      final m = _el('m');
      disposeIsland('i1');
      final last = m.textContent;
      await _wait(80);
      expect(m.textContent, last);
    },
  );

  test('a timer waits again when what it waits for is another', () async {
    await _start(
      _island('{"n":0,"of":"a"}', '''
$_shown<button id="to" data-lahg-on='{"click":["of"]}' data-lahg-update='{"of":"of + 1"}'>+</button>
<p data-lahg-timers='[{"after":"1000","when":"of",$_add}]'></p>'''),
    );
    await _wait(500);
    (_el('to') as HTMLElement).click();
    await _wait(600);
    expect(_text('n'), '0', reason: '1000 from the click, not from the start');
    await _wait(500);
    expect(_text('n'), '1');
  });

  test('the state has the window as it is', () async {
    await _start(
      _island(
        '{"window_width":1,"window_isOnline":false}',
        '<b id="w" data-lahg-bind="window_width">1</b>'
            '<b id="o" data-lahg-bind="window_isOnline + 0">0</b>',
        'data-lahg-window=\'{"window_width":"width",'
            '"window_isOnline":"isOnline"}\'',
      ),
    );
    expect(_text('w'), '${window.innerWidth}');
    expect(_text('o'), window.navigator.onLine ? '1' : '0');
  });

  test(
    'a page whose islands wait has them at once when one follows the window',
    () async {
      var loads = 0;
      host.innerHTML = _island(
        '{"window_width":1}',
        '<b id="w" data-lahg-bind="window_width">1</b>',
        'data-lahg-window=\'{"window_width":"width"}\' '
            'data-lahg-hydrate="interaction"',
      ).toJS;
      IslandLoader(
        load: () async => loads++,
        attach: (wanted) {
          bindIslands(wanted);
          return islandLayer;
        },
      ).start();
      await _wait(20);
      expect(loads, 1);
      runtime.main();
    },
  );
}
