@Timeout(Duration(minutes: 3))
library;

import 'dart:io';

import 'package:lahg_server/lahg_server.dart';
import 'package:lahg_testing/lahg_testing.dart';
import 'package:test/test.dart';

const _page = '''
function Page() {
  const [count, setCount] = useState(0);
  const [name, setName] = useState('');
  return (
    <main>
      <button id="add" onClick={() => setCount(count + 1)}>Add</button>
      <output>{count}</output>
      <input id="name" aria-label="Name" value={name} onInput={(e) => setName(e.target.value)} />
      <p id="greeting">Hi {name}</p>
      <div style="height: 3000px"></div>
      <button id="far" onClick={() => setCount(count + 10)}>Ten</button>
      <div style="position: relative">
        <button id="under">Under</button>
        <div style="position: absolute; inset: 0"></div>
      </div>
    </main>
  );
}
export default Page;
''';

void main() {
  group('in the browser', () {
    late String runtime;
    late Browser browser;
    setUpAll(() async {
      runtime = await buildClientRuntime();
      browser = await openBrowser();
    });

    test('the script is compiled once, not by every test file', () async {
      final built = File(runtime).lastModifiedSync();
      expect(await buildClientRuntime(), runtime);
      expect(File(runtime).lastModifiedSync(), built);
    });

    test('clicks on a page that is fading in', () async {
      String page(String name, String next) =>
          '''
function $name() {
  return (
    <main>
      <style>{'@view-transition { navigation: auto; } ::view-transition-old(root), ::view-transition-new(root) { animation-duration: 0.6s; }'}</style>
      <h1>$name</h1>
      <a href="$next">Next</a>
    </main>
  );
}
export default $name;
''';
      final server = await serveFiles({
        'views/one.lah': page('One', '/two'),
        'views/two.lah': page('Two', '/one'),
      }, clientRuntime: runtime);
      await browser.open('${server.uri('/one')}');
      for (final title in ['Two', 'One', 'Two']) {
        await browser.navigates(() => browser.click('a'));
        expect(await browser.text('h1'), title);
      }
    });

    test('hydrates, clicks, types and presses keys', () async {
      final server = await serveFiles({
        'views/index.lah': _page,
      }, clientRuntime: runtime);
      await browser.open('${server.uri('/')}');
      expect(await browser.hydrationChanges(), isEmpty);

      await browser.click('#add');
      await browser.until("document.querySelector('output').innerText === '1'");
      expect(await browser.hasFocus('#add'), isTrue);
      await browser.press('Enter');
      await browser.press(' ');
      expect(await browser.text('output'), '3');
      await browser.click('#far');
      expect(await browser.text('output'), '13');

      await browser.type('#name', 'Ada');
      await browser.press('x');
      expect(await browser.text('#greeting'), 'Hi Adax');
      await browser.press('Tab', shift: true);
      expect(await browser.hasFocus('#add'), isTrue);
      await expectLater(
        browser.click('#under'),
        throwsA(
          isA<TestFailure>().having((e) => e.message, '', contains('covered')),
        ),
      );
      expect(browser.errors, isEmpty);
    });

    test('hovers and drags', () async {
      final server = await serveFiles({
        'views/index.lah': '''
function Page() {
  const [inside, setInside] = useState('no');
  const [got, setGot] = useState('nothing');
  return (
    <main>
      <p id="plain">Plain</p>
      <button id="over" onMouseEnter={() => setInside('yes')} onMouseLeave={() => setInside('no')}>{inside}</button>
      <p id="card" draggable="true" data-lahg-drag="card 7">Card</p>
      <p id="target" onDragOver={(e) => e.preventDefault()} onDrop={(e) => { e.preventDefault(); setGot(e.data); }}>{got}</p>
    </main>
  );
}
export default Page;
''',
      }, clientRuntime: runtime);
      await browser.open('${server.uri('/')}');
      await browser.hover('#over');
      await browser.until(
        "document.querySelector('#over').textContent === 'yes'",
      );
      await browser.hover('#plain');
      await browser.until(
        "document.querySelector('#over').textContent === 'no'",
      );
      await browser.drag('#card', '#target');
      await browser.until(
        "document.querySelector('#target').textContent === 'card 7'",
      );
      await expectLater(
        browser.drag('#plain', '#target'),
        throwsA(
          isA<TestFailure>().having(
            (e) => e.message,
            '',
            contains('cannot be dragged'),
          ),
        ),
      );
      expect(browser.errors, isEmpty);
    });

    test('follows a redirect, and says when nobody answers', () async {
      final server = await serveFiles(
        {'views/index.lah': _page},
        routes: (app) =>
            app.get('/old', handler: (request, _) => const RedirectResult('/')),
      );
      await browser.open('${server.uri('/old')}');
      expect(await browser.eval('location.pathname'), '/');
      await expectLater(
        browser.open('http://127.0.0.1:1/'),
        throwsA(
          isA<TestFailure>().having((e) => e.message, '', contains('ERR_')),
        ),
      );
    });

    test('tells what hydration changed', () async {
      final server = await serveFiles({
        'public/late.js':
            "document.querySelector('p').textContent = 'later';"
            "document.querySelector('p').id = 'x';"
            "document.body.append(document.createElement('hr'));"
            "console.warn('changed', 1);",
        'views/index.lah':
            'function Page() { return <div><p>sent</p>'
            '<script defer src="/late.js"></script></div>; }\n'
            'export default Page;',
      });
      await browser.open('${server.uri('/')}');
      expect(await browser.hydrationChanges(), [
        'id of <p> became "x"',
        '"sent" became "later"',
        'added <hr>',
      ]);
      expect(browser.messages, contains('warning: changed 1'));
    });
  }, skip: findBrowser() == null ? 'needs Chrome' : null);
}
