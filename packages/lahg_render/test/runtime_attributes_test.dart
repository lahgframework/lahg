// Attributes that follow the state: the same rules as on the server.
@TestOn('browser')
library;

import 'dart:js_interop';

import 'package:test/test.dart';
import 'package:web/web.dart';

import '../bin/runtime.dart' as runtime;

Element _el(String id) => document.getElementById(id)!;

void main() {
  setUpAll(() {
    final host = document.createElement('div');
    host.innerHTML =
        r'''
<div data-lahg-island="attributes" data-lahg-state='{"open":false,"url":"/profile"}'>
  <button id="toggle" aria-expanded="false" data-lahg-attrs='{"aria-expanded":"open","title":"open ? \"less\" : null","hidden":"!open &amp;&amp; false"}'
      data-lahg-on='{"click":["open"]}' data-lahg-update='{"open":"!open"}'>more</button>
  <a id="link" href="/profile" data-lahg-attrs='{"href":"url"}'>profile</a>
  <button id="attack" data-lahg-on='{"click":["url"]}' data-lahg-update='{"url":"\" java\\nscript:window.attacked=1\""}'>x</button>
  <button id="mend" data-lahg-on='{"click":["url"]}' data-lahg-update='{"url":"\"https://example.com/?a=javascript:1\""}'>x</button>
</div>
'''
            .toJS;
    document.body!.append(host);
    runtime.main();
  });

  Future<void> click(String id) async {
    (_el(id) as HTMLElement).click();
    await pumpEventQueue();
  }

  test('a false aria attribute says so, others go', () async {
    final toggle = _el('toggle');
    await click('toggle');
    expect(toggle.getAttribute('aria-expanded'), 'true');
    expect(toggle.getAttribute('title'), 'less');
    expect(toggle.hasAttribute('hidden'), isFalse);
    await click('toggle');
    expect(toggle.getAttribute('aria-expanded'), 'false');
    expect(toggle.hasAttribute('title'), isFalse);
  });

  test('state cannot turn a link into a script', () async {
    final link = _el('link') as HTMLAnchorElement;
    await click('attack');
    expect(link.getAttribute('href'), startsWith('unsafe:'));
    expect(link.protocol, 'unsafe:');
    await click('mend');
    expect(link.href, 'https://example.com/?a=javascript:1');
  });
}
