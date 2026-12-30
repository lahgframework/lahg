/// A query that follows the state in its input, from a real server to Chrome.
@Timeout(Duration(minutes: 2))
library;

import 'package:lahg_server/lahg_server.dart';
import 'package:lahg_testing/lahg_testing.dart';
import 'package:test/test.dart';

const _page = r'''
function Search({ start }, cycle) {
  const text = cycle.state('', { share: 'search', keep: true });
  const by = cycle.state('all');
  const found = cycle.query('tasks.find', { text: text.value, by: by.value, limit: start });
  return (
    <main>
      <input value={text.value} onInput={(e) => text.value = e.target.value} />
      <select value={by.value} onChange={(e) => by.value = e.target.value}>
        <option value="all">All</option>
        <option value="open">Open</option>
      </select>
      <ul>{found.data?.map((name) => <li key={name}>{name}</li>)}</ul>
    </main>
  );
}
export default Search;
''';

void main() {
  test('asks again when the input changes', () async {
    const tasks = {'Tea': true, 'Teapot': false, 'Milk': true};
    final asked = <String>[];
    final server = await serveFiles(
      {'views/index.lah': _page},
      clientRuntime: await buildClientRuntime(),
      data: (page, params, query) => const {'start': 5},
      routes: (app) => app.serverFunction(
        'tasks.find',
        access: Access.public,
        input: Field.object({
          'text': Field.string(),
          'by': Field.string(),
          'limit': Field.integer(),
        }),
        handler: (context, input) {
          asked.add('${input['text']} ${input['by']} ${input['limit']}');
          return [
            for (final MapEntry(key: name, value: isOpen) in tasks.entries)
              if (name.startsWith(input['text']! as String) &&
                  (input['by'] == 'all' || isOpen))
                name,
          ];
        },
      ),
    );
    final browser = await openBrowser();
    Future<void> shows(String names) => browser.until(
      '[...document.querySelectorAll("li")].map((e) => e.innerText).join(" ") '
      '=== "$names"',
    );

    await browser.open('${server.uri('/')}');
    await shows('Tea Teapot Milk');
    await browser.type('input', 'Tea');
    await shows('Tea Teapot');
    await browser.eval('''
      const field = document.querySelector('select');
      field.value = 'open';
      field.dispatchEvent(new Event('change', { bubbles: true }));
    ''');
    await shows('Tea');
    expect(asked, [' all 5', 'Tea all 5', 'Tea open 5']);

    // What is kept is what the page asks with from the start.
    asked.clear();
    await browser.navigates(() => browser.eval('location.reload()'));
    await shows('Tea Teapot');
    expect(asked, ['Tea all 5']);
    expect(browser.errors, isEmpty);
  }, skip: findBrowser() == null ? 'needs Chrome' : null);
}
