/// State that is kept from page to page, from a real server to Chrome.
@Timeout(Duration(minutes: 2))
library;

import 'package:lahg_server/lahg_server.dart';
import 'package:lahg_testing/lahg_testing.dart';
import 'package:test/test.dart';

const _form = r'''
function Form(props, cycle) {
  const title = cycle.state('', { share: 'draft', keep: true });
  const add = cycle.action('notes.add', { reset: ['title'] });
  return (
    <main>
      <h1>Form</h1>
      <input value={title.value} onInput={(e) => title.value = e.target.value} />
      <p id="title">{title.value}</p>
      <button id="add" onClick={() => add.run({ title: title.value })}>Add</button>
      <p id="status">{add.status}</p>
      <a href="/other">Other</a>
    </main>
  );
}
export default Form;
''';

const _other = r'''
function Other(props, cycle) {
  const text = cycle.state('', { share: 'draft', keep: true });
  return (
    <main>
      <h1>Other</h1>
      <p id="title">{text.value}</p>
      <button onClick={() => text.value = 'Milk'}>Milk</button>
      <a href="/form">Form</a>
    </main>
  );
}
export default Other;
''';

void main() {
  test('state is kept from page to page', () async {
    final added = <Object?>[];
    final server = await serveFiles(
      {'views/form.lah': _form, 'views/other.lah': _other},
      clientRuntime: await buildClientRuntime(),
      routes: (app) => app.serverFunction(
        'notes.add',
        access: Access.public,
        input: Field.object({'title': Field.string()}),
        handler: (context, input) {
          added.add(input['title']);
          return null;
        },
      ),
    );
    final browser = await openBrowser();
    Future<void> shows(String title, String text) => browser.until(
      'document.querySelector("h1")?.innerText === "$title" && '
      'document.querySelector("#title").innerText === "$text" && '
      '(document.querySelector("input")?.value ?? "$text") === "$text"',
    );

    await browser.open('${server.uri('/form')}');
    await browser.type('input', 'Tea');
    await browser.navigates(() => browser.click('a'));
    await shows('Other', 'Tea');
    await browser.navigates(() => browser.click('a'));
    await shows('Form', 'Tea');
    await browser.navigates(() => browser.eval('location.reload()'));
    await shows('Form', 'Tea');

    // Back at a page the browser kept, what was written after it counts.
    await browser.navigates(() => browser.click('a'));
    await shows('Other', 'Tea');
    await browser.click('button');
    await shows('Other', 'Milk');
    await browser.eval('history.back()');
    await shows('Form', 'Milk');

    // And at one it loads again, filling in what the field had.
    await browser.type('input', 'Bread');
    await browser.navigates(() => browser.click('a'));
    await shows('Other', 'Bread');
    await browser.click('button');
    await shows('Other', 'Milk');
    for (var i = 0; i < 10; i++) {
      await browser.open('${server.uri('/other?$i')}');
    }
    await browser.eval('history.go(-11)');
    await shows('Form', 'Milk');

    // What is saved is no draft any more, on no page.
    await browser.click('#add');
    await browser.until(
      'document.querySelector("#status").innerText === "success"',
    );
    await shows('Form', '');
    expect(added, ['Milk']);
    await browser.navigates(() => browser.click('a'));
    await shows('Other', '');
    expect(await browser.eval('sessionStorage.length'), 0);
    expect(browser.errors, isEmpty);
  }, skip: findBrowser() == null ? 'needs Chrome' : null);
}
