// Each/list blocks (v0.3.0 Gap 3): SSR emits each markers + item markers +
// a template; the runtime re-renders the list when the source state changes.
@TestOn('browser')
library;

import 'dart:js_interop';

import 'package:test/test.dart';
import 'package:web/web.dart';

import '../bin/runtime.dart' as runtime;

Element _el(String id) => document.getElementById(id)!;

int _countItems(String wrapId) {
  final wrap = document.getElementById(wrapId)!;
  // count <li> elements (live items), not template
  return wrap.querySelectorAll('li').length;
}

void main() {
  setUpAll(() {
    final host = document.createElement('div');
    host.id = 'each-host';
    host.innerHTML =
        r'''
<div id="isl-each" data-lahg-island="island-each" data-lahg-state='{"items":[{"id":1,"name":"A"},{"id":2,"name":"B"}]}'>
  <button id="add" data-lahg-on='{"click":["items"]}' data-lahg-update='{"items":"[...items, {\"id\":3,\"name\":\"C\"}]"}'>add</button>
  <button id="drop" data-lahg-on='{"click":["items"]}' data-lahg-update='{"items":"items.slice(1)"}'>drop</button>
  <button id="rename" data-lahg-on='{"click":["items"]}' data-lahg-update='{"items":"[{\"id\":1,\"name\":\"A2\"},{\"id\":2,\"name\":\"B\"}]"}'>rename</button>
  <ul id="list"><!--lahg:each:island-each-b0--><!--lahg:item:1--><li data-lahg-bind="item.name">A</li><!--/lahg:item--><!--lahg:item:2--><li data-lahg-bind="item.name">B</li><!--/lahg:item--><template data-lahg-block="each" data-lahg-block-id="island-each-b0" data-lahg-each="items" data-lahg-item="item" data-lahg-key="item.id"><li data-lahg-bind="item.name">A</li></template><!--/lahg:each:island-each-b0--></ul>
</div>
'''
            .toJS;
    document.body!.append(host);
    runtime.main();
  });

  group('Happy path', () {
    test('SSR list items preserved on hydration', () {
      expect(_countItems('list'), 2);
      final items = document.querySelectorAll('#list li');
      expect((items.item(0) as Element).textContent, 'A');
      expect((items.item(1) as Element).textContent, 'B');
    });

    test('adding an item renders it', () async {
      (_el('add') as HTMLElement).click();
      await pumpEventQueue();
      expect(_countItems('list'), 3);
      final items = document.querySelectorAll('#list li');
      expect((items.item(2) as Element).textContent, 'C');
    });

    test('removing an item updates the list', () async {
      (_el('drop') as HTMLElement).click();
      await pumpEventQueue();
      expect(_countItems('list'), 2);
      final items = document.querySelectorAll('#list li');
      expect((items.item(0) as Element).textContent, 'B');
      expect((items.item(1) as Element).textContent, 'C');
    });
  });

  group('Negative / edge', () {
    test('renaming updates bound text', () async {
      (_el('rename') as HTMLElement).click();
      await pumpEventQueue();
      // rename sets items to A2,B
      expect(_countItems('list'), 2);
      final items = document.querySelectorAll('#list li');
      expect((items.item(0) as Element).textContent, 'A2');
      expect((items.item(1) as Element).textContent, 'B');
    });
  });
}
