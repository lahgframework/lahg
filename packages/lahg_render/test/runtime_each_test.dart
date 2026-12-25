@TestOn('browser')
library;

import 'dart:js_interop';

import 'package:test/test.dart';
import 'package:web/web.dart';

import '../bin/runtime.dart' as runtime;

Element _el(String id) => document.getElementById(id)!;

List<Element> _li(String sel) {
  final nodes = document.querySelectorAll(sel);
  final out = <Element>[];
  for (var i = 0; i < nodes.length; i++) {
    final n = nodes.item(i);
    if (n is Element) out.add(n);
  }
  return out;
}

List<String> _names() =>
    _li('#list li').map((e) => e.textContent ?? '').toList();

void main() {
  setUpAll(() {
    final host = document.createElement('div');
    host.id = 'each-host';
    host.innerHTML =
        r'''
<div id="isl-each" data-lahg-island="island-each" data-lahg-state='{"items":[{"id":1,"name":"A"},{"id":2,"name":"B"}]}'>
  <button id="add" data-lahg-on='{"click":["items"]}' data-lahg-update='{"items":"[...items, {\"id\":3,\"name\":\"C\"}]"}'>add</button>
  <button id="remove" data-lahg-on='{"click":["items"]}' data-lahg-update='{"items":"items.slice(1)"}'>remove</button>
  <button id="rename" data-lahg-on='{"click":["items"]}' data-lahg-update='{"items":"[{\"id\":2,\"name\":\"B2\"},{\"id\":3,\"name\":\"C\"}]"}'>rename</button>
  <button id="reorder" data-lahg-on='{"click":["items"]}' data-lahg-update='{"items":"[...items].reverse()"}'>reorder</button>
  <button id="clear" data-lahg-on='{"click":["items"]}' data-lahg-update='{"items":"[]"}'>clear</button>
  <button id="refill" data-lahg-on='{"click":["items"]}' data-lahg-update='{"items":"[{\"id\":9,\"name\":\"Z\"}]"}'>refill</button>
  <ul id="list"><!--lahg:each:island-each-b0--><li data-lahg-k="1" data-lahg-bind="item.name">A</li><li data-lahg-k="2" data-lahg-bind="item.name">B</li><template data-lahg-block="each" data-lahg-block-id="island-each-b0" data-lahg-each="items" data-lahg-item="item" data-lahg-key="item.id"><li data-lahg-k="__tpl__" data-lahg-bind="item.name">A</li></template><!--/lahg:each:island-each-b0--></ul>
</div>

<div id="isl-idx" data-lahg-island="island-idx" data-lahg-state='{"items":["x","y"]}'>
  <button id="idx-prepend" data-lahg-on='{"click":["items"]}' data-lahg-update='{"items":"[\"w\", ...items]"}'>prepend</button>
  <ul id="idx-list"><!--lahg:each:island-idx-b0--><li data-lahg-k="0" data-lahg-bind="item">x</li><li data-lahg-k="1" data-lahg-bind="item">y</li><template data-lahg-block="each" data-lahg-block-id="island-idx-b0" data-lahg-each="items" data-lahg-item="item"><li data-lahg-k="__tpl__" data-lahg-bind="item">x</li></template><!--/lahg:each:island-idx-b0--></ul>
</div>
'''
            .toJS;
    document.body!.append(host);
    runtime.main();
  });

  group('Gap 3 each block', () {
    test('SSR list items preserved on hydration', () {
      expect(_names(), ['A', 'B']);
    });

    test('adding an item renders it', () async {
      (_el('add') as HTMLElement).click();
      await pumpEventQueue();
      expect(_names(), ['A', 'B', 'C']);
    });

    test('removing an item updates the list', () async {
      (_el('remove') as HTMLElement).click();
      await pumpEventQueue();
      expect(_names(), ['B', 'C']);
    });

    test('renaming updates bound text', () async {
      (_el('rename') as HTMLElement).click();
      await pumpEventQueue();
      expect(_names(), ['B2', 'C']);
    });

    test('reorder preserves existing DOM nodes by key', () async {
      final before = _li('#list li');
      final beforeB = before[0]; // B2 (id 2)
      final beforeC = before[1]; // C (id 3)
      (_el('reorder') as HTMLElement).click();
      await pumpEventQueue();
      expect(_names(), ['C', 'B2']);
      final after = _li('#list li');
      expect(identical(after[0], beforeC), isTrue);
      expect(identical(after[1], beforeB), isTrue);
    });

    test('empty then refill works', () async {
      (_el('clear') as HTMLElement).click();
      await pumpEventQueue();
      expect(_names(), <String>[]);
      (_el('refill') as HTMLElement).click();
      await pumpEventQueue();
      expect(_names(), ['Z']);
    });

    test('index fallback (no key expr) renders and updates safely', () async {
      expect(_li('#idx-list li').map((e) => e.textContent ?? '').toList(), [
        'x',
        'y',
      ]);
      (_el('idx-prepend') as HTMLElement).click();
      await pumpEventQueue();
      expect(_li('#idx-list li').map((e) => e.textContent ?? '').toList(), [
        'w',
        'x',
        'y',
      ]);
    });
  });
}
