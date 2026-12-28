/// The back button: what a visitor typed is there and known, and what
/// queries answered is not from before.
@Timeout(Duration(minutes: 2))
library;

import 'package:lahg_server/lahg_server.dart';
import 'package:lahg_testing/lahg_testing.dart';
import 'package:test/test.dart';

const _page = r'''
function Notes(props, cycle) {
  const [title, setTitle] = useState('');
  const count = cycle.query('notes.count');
  return (
    <main>
      <input value={title} onInput={(event) => setTitle(event.target.value)} />
      <p id="title">{title}</p>
      <p id="count">{count.isBusy ? 'wait' : count.data}</p>
      <a href="/other">Other</a>
    </main>
  );
}
export default Notes;
''';

void main() {
  final skip = findBrowser() == null ? 'needs Chrome' : null;

  // Chrome keeps the last few pages as they are and shows them again. One from
  // before them it loads again, and fills in what was typed.
  for (final isKept in [true, false]) {
    test('back to a page that was ${isKept ? '' : 'not '}kept', () async {
      var count = 1;
      final server = await serveFiles(
        {
          'views/index.lah': _page,
          'views/other.lah':
              'function Other() { return <h1>Other</h1>; }\n'
              'export default Other;',
        },
        clientRuntime: await buildClientRuntime(),
        routes: (app) => app.serverFunction(
          'notes.count',
          access: Access.public,
          input: Field.nothing(),
          handler: (context, input) => count,
        ),
      );
      final browser = await openBrowser();
      await browser.open('${server.uri('/')}');
      await browser.until('document.querySelector("#count").innerText === "1"');
      await browser.type('input', 'Tea');
      await browser.until(
        'document.querySelector("#title").innerText === "Tea"',
      );
      await browser.eval('''
        window.addEventListener('pageshow', (event) => { window.__kept = event.persisted; });
      ''');
      await browser.navigates(() => browser.click('a'));
      expect(await browser.text('h1'), 'Other');
      final between = isKept ? 0 : 10;
      for (var i = 0; i < between; i++) {
        await browser.open('${server.uri('/other?$i')}');
      }

      count = 2;
      await browser.eval('history.go(-${between + 1})');
      await browser.until(
        'document.querySelector("#count")?.innerText === "2"',
      );
      expect(await browser.eval('window.__kept === true'), isKept);
      expect(
        await browser.eval('document.querySelector("input").value'),
        'Tea',
      );
      expect(await browser.text('#title'), 'Tea');
    }, skip: skip);
  }
}
