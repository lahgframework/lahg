/// Handlers that do several things, or some under a condition, from the page
/// to the browser and the server.
@Timeout(Duration(minutes: 2))
library;

import 'package:lahg_server/lahg_server.dart';
import 'package:lahg_testing/lahg_testing.dart';
import 'package:test/test.dart';

const _page = r'''
function Row({ item, onPick }) {
  return <li><button className="pick" onClick={() => onPick(item)}>{item.name}</button></li>;
}

function Page(props, cycle) {
  const title = cycle.state('');
  const note = cycle.state('');
  const count = cycle.state(0);
  const picked = cycle.state(null);
  const items = cycle.state([{ id: 1, name: 'Tea' }, { id: 2, name: 'Milk' }]);
  const size = cycle.state('s');
  const add = cycle.action('tasks.add', { data: items });

  const submit = () => {
    const text = title.value.trim();
    if (!text) {
      note.value = 'Write something';
      return;
    }
    title.value = '';
    note.value = `Adding ${text}`;
    add.run({ name: text });
  };
  const pick = (item) => {
    if (picked.value === item.id) {
      picked.value = null;
      return;
    }
    picked.value = item.id;
    count.value++;
    count.value++;
  };

  return (
    <main>
      <title>Tasks</title>
      <form onSubmit={submit}>
        <input id="title" value={title.value} onInput={(e) => {
          const { value } = e.target;
          title.value = value;
          note.value = value.length > 5 ? 'long' : '';
        }} />
        <button id="add">Add</button>
      </form>
      <select id="size" value={size.value} onChange={(e) => {
        if (e.target.value === 'other') cycle.navigator.to('/other');
        else size.value = e.target.value;
      }}>
        <option value="s">S</option><option value="l">L</option><option value="other">Other</option>
      </select>
      <p id="all">{title.value}|{note.value}|{count.value}|{picked.value}|{size.value}|{add.status}</p>
      <ul>{items.value.map((item) => <Row key={item.id} item={item} onPick={pick} />)}</ul>
    </main>
  );
}
export default Page;
''';

void main() {
  test(
    'in the browser',
    skip: findBrowser() == null ? 'needs Chrome' : null,
    () async {
      final names = ['Tea', 'Milk'];
      final server = await serveFiles(
        {
          'views/index.lah': _page,
          'views/other.lah': 'export default () => <main><title>Other</title><h1>Other</h1></main>;',
        },
        clientRuntime: await buildClientRuntime(),
        routes: (app) => app.serverFunction(
          'tasks.add',
          access: Access.public,
          input: Field.object({'name': Field.string(min: 1)}),
          handler: (context, input) async {
            names.add(input['name']! as String);
            return [
              for (final (i, name) in names.indexed)
                {'id': i + 1, 'name': name},
            ];
          },
        ),
      );
      final browser = await openBrowser();
      await browser.open('${server.uri('/')}');

      Future<void> shows(String text) => browser.until(
        'document.getElementById("all").textContent === ${'"$text"'}',
      );
      Future<void> enter(String id, String value, String type) =>
          browser.eval('''
(() => {
  const field = document.getElementById('$id');
  field.value = '$value';
  field.dispatchEvent(new Event('$type', { bubbles: true }));
})()''');
      Future<void> click(String selector, [int index = 0]) => browser.eval(
        'document.querySelectorAll("$selector")[$index].click()',
      );

      // Ends early, and the form is not sent by the browser either.
      await click('#add');
      await shows('|Write something|0||s|idle');
      expect(names, hasLength(2));

      await enter('title', ' Bread ', 'input');
      await shows(' Bread |long|0||s|idle');
      await click('#add');
      await shows('|Adding Bread|0||s|success');
      expect(names.last, 'Bread', reason: 'read before the field was emptied');

      // A row that the browser made hands its item to a function around it.
      await click('.pick', 2);
      await shows('|Adding Bread|2|3|s|success');
      await click('.pick', 2);
      await shows('|Adding Bread|2||s|success');

      await enter('size', 'l', 'change');
      await shows('|Adding Bread|2||l|success');
      await enter('size', 'other', 'change');
      await browser.until('document.title === "Other"');

      // The field says what the page shows, not what was chosen to leave it.
      await browser.eval('history.back()');
      await browser.until('document.title === "Tasks"');
      await browser.until('document.getElementById("size").value !== "other"');
    },
  );
}
