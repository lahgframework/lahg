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

void main() {
  test('duplicate keys do not crash and list still renders', () async {
    final host = document.createElement('div');
    host.innerHTML =
        r'''
<div id="isl-dup" data-lahg-island="isl-dup" data-lahg-state='{"items":[{"id":1,"name":"A"},{"id":1,"name":"A2"}]}'>
  <button id="dup-add" data-lahg-on='{"click":["items"]}' data-lahg-update='{"items":"[...items, {\"id\":2,\"name\":\"B\"}]"}'>add</button>
  <ul id="dup-list"><!--lahg:each:island-dup-b0--><li data-lahg-k="1" data-lahg-bind="item.name">A</li><li data-lahg-k="1" data-lahg-bind="item.name">A2</li><template data-lahg-block="each" data-lahg-block-id="island-dup-b0" data-lahg-each="items" data-lahg-item="item" data-lahg-key="item.id"><li data-lahg-k="__tpl__" data-lahg-bind="item.name">A</li></template><!--/lahg:each:island-dup-b0--></ul>
</div>
'''
            .toJS;
    document.body!.append(host);
    runtime.main();

    expect(_li('#dup-list li').map((e) => e.textContent ?? '').toList(), [
      'A',
      'A2',
    ]);
    (_el('dup-add') as HTMLElement).click();
    await pumpEventQueue();
    expect(_li('#dup-list li').length, 3);
    expect(_li('#dup-list li').last.textContent, 'B');
  });
}
