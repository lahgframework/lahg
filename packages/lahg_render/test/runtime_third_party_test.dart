// What docs/language.md says about scripts of others on a page with islands.
@TestOn('browser')
library;

import 'dart:js_interop';

import 'package:test/test.dart';
import 'package:web/web.dart';

import '../bin/runtime.dart' as runtime;

HTMLElement _el(String id) => document.getElementById(id)! as HTMLElement;

const _page = '''
<div data-lahg-island="map" data-lahg-state='{"count":0,"place":""}'>
  <button id="add" data-lahg-on='{"click":["count"]}' data-lahg-update='{"count":"count + 1"}'>Add</button>
  <p id="bound" data-lahg-bind="count">0</p>
  <p id="chosen" data-lahg-bind="place"></p>
  <input id="place" type="hidden" data-lahg-on='{"change":["place"]}' data-lahg-update='{"place":"\$event.target.value"}'>
  <div id="own"></div>
</div>
''';

void main() {
  setUp(() {
    final host = document.createElement('div') as HTMLElement
      ..innerHTML = _page.toJS;
    document.body!.append(host);
    addTearDown(() => host.remove());
    runtime.main();
  });
  tearDown(runtime.disposeAllIslands);

  test('what a script puts into an element of its own stays', () async {
    final drawn = document.createElement('canvas');
    _el('own').append(drawn);
    _el('add').click();
    await pumpEventQueue();
    expect(_el('bound').textContent, '1');
    expect(_el('own').firstChild, same(drawn));
  });

  test('what it writes where state is shown is written over', () async {
    _el('bound').textContent = 'mine';
    _el('add').click();
    await pumpEventQueue();
    expect(_el('bound').textContent, '1');
  });

  test('it tells the state something through a hidden field', () async {
    (_el('place') as HTMLInputElement).value = 'Bandung';
    _el('place').dispatchEvent(Event('change', EventInit(bubbles: true)));
    await pumpEventQueue();
    expect(_el('chosen').textContent, 'Bandung');
  });
}
