// Conditional blocks exactly as the server writes them: the closing comment
// carries no id. The markup below is the output of `lahg_compiler` for
//
//   function Panel() {
//     const [open, setOpen] = useState(false);
//     const [dark, setDark] = useState(true);
//     return <section id="ssr-panel">
//       <button id="ssr-open" onClick={() => setOpen(!open)}>open</button>
//       <button id="ssr-dark" onClick={() => setDark(!dark)}>dark</button>
//       <div id="ssr-body">
//         {open && <p id="ssr-message">Hello <b>there</b></p>}
//         {dark ? <i id="ssr-mode">dark</i> : <i id="ssr-mode">light</i>}
//       </div>
//     </section>;
//   }
@TestOn('browser')
library;

import 'dart:js_interop';

import 'package:test/test.dart';
import 'package:web/web.dart';

import '../bin/runtime.dart' as runtime;

const _html =
    '<section id="ssr-panel" data-lahg-island="island-1" data-lahg-state="{&quot;open&quot;:false,&quot;dark&quot;:true}">'
    '<button id="ssr-open" data-lahg-update="{&quot;open&quot;:&quot;!open&quot;}" data-lahg-on="{&quot;click&quot;:[&quot;open&quot;]}">open</button>'
    '<button id="ssr-dark" data-lahg-update="{&quot;dark&quot;:&quot;!dark&quot;}" data-lahg-on="{&quot;click&quot;:[&quot;dark&quot;]}">dark</button>'
    '<div id="ssr-body"><!--lahg:block:island-1-b0--><template data-lahg-block="if" data-lahg-block-id="island-1-b0" data-lahg-test="open" data-lahg-kind="show" data-lahg-branch="1"><p id="ssr-message">Hello <b>there</b></p></template><!--/lahg:block-->'
    '<!--lahg:block:island-1-b1--><i id="ssr-mode">dark</i><template data-lahg-block="if" data-lahg-block-id="island-1-b1" data-lahg-test="dark" data-lahg-kind="ternary" data-lahg-branch="0"><i id="ssr-mode">dark</i></template><template data-lahg-block="if" data-lahg-block-id="island-1-b1" data-lahg-test="dark" data-lahg-kind="ternary" data-lahg-branch="1"><i id="ssr-mode">light</i></template><!--/lahg:block--></div></section>';

void main() {
  String body() => document.getElementById('ssr-body')!.textContent!.trim();

  Future<void> click(String id) async {
    (document.getElementById(id)! as HTMLElement).click();
    await pumpEventQueue();
  }

  setUpAll(() {
    final host = document.createElement('div')..innerHTML = _html.toJS;
    document.body!.append(host);
    runtime.main();
  });

  test('blocks next to each other switch on their own', () async {
    expect(body(), 'dark');
    await click('ssr-open');
    expect(body(), 'Hello theredark');
    await click('ssr-dark');
    expect(body(), 'Hello therelight');
    await click('ssr-open');
    expect(body(), 'light');
    await click('ssr-dark');
    expect(body(), 'dark');
  });
}
