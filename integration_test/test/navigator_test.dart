/// `cycle.navigator` between the pages of a real server, in Chrome.
@Timeout(Duration(minutes: 2))
library;

import 'package:lahg_server/lahg_server.dart';
import 'package:lahg_testing/lahg_testing.dart';
import 'package:test/test.dart';

const _list = r'''
import Row from '../components/row.lah';

function List(props, cycle) {
  const rows = cycle.state([{ id: 'a?b&c' }, { id: 'ö z' }]);
  const open = cycle.state(false);
  return (
    <main>
      <h1>List</h1>
      <button id="open" onClick={() => open.value = true}>{open.value ? 'open' : 'closed'}</button>
      {rows.value.map((row) => <Row key={row.id} id={row.id} />)}
      <button id="done" onClick={() => cycle.navigator.replace('/done')}>Done</button>
    </main>
  );
}
export default List;
''';

const _row = r'''
function Row({ id }, cycle) {
  return (
    <button className="row" onClick={() => cycle.navigator.to('/tasks/:id?from=:from', { id, from: 'a&b' })}>{id}</button>
  );
}
export default Row;
''';

// Without state: the navigator alone makes the button work.
const _task = r'''
export const route = '/tasks/:id';

function Task({ params, query }, cycle) {
  return (
    <main>
      <h1>{params.id}</h1>
      <p>{query.from}</p>
      <button onClick={() => cycle.navigator.back()}>Back</button>
    </main>
  );
}
export default Task;
''';

const _done = '''
function Done() { return <h1>Done</h1>; }
export default Done;
''';

// A list whose filter and page are in the address.
const _filter = r'''
function Filter({ query }, cycle) {
  const filter = query.filter ?? 'all';
  return (
    <main>
      <h1>{filter} {query.page ?? 1} {query.q}</h1>
      <select id="filter" value={filter} onChange={(e) => cycle.navigator.setQuery({ filter: e.target.value, page: null })}>
        <option value="all">All</option>
        <option value="a&b">A and B</option>
        <option value="done">Done</option>
      </select>
      <button id="next" onClick={() => cycle.navigator.setQuery({ page: 2 })}>Next</button>
      <button id="reset" onClick={() => cycle.navigator.setQuery({ filter: '', page: null, q: null })}>Reset</button>
      <a href="/done">Done</a>
    </main>
  );
}
export default Filter;
''';

// Adds something, and goes on with what was added.
const _new = r'''
function New(props, cycle) {
  const title = cycle.state('');
  const add = cycle.action('notes.add', { reset: ['title'], open: '/notes/:id' });
  return (
    <main>
      <h1>New</h1>
      <form onSubmit={() => add.run({ title: title.value })}>
        <input id="title" value={title.value} onInput={(e) => title.value = e.target.value} />
        <button id="add">Add</button>
      </form>
      <p id="status">{add.status}</p>
      <p id="error">{add.error}</p>
    </main>
  );
}
export default New;
''';

const _note = r'''
export const route = '/notes/:id';
function Note({ params }) { return <h1>Note {params.id}</h1>; }
export default Note;
''';

void main() {
  test('opens a page after an action has succeeded', () async {
    final added = <Object?>[];
    var calls = 0;
    final server = await serveFiles(
      {'views/new.lah': _new, 'views/note.lah': _note},
      clientRuntime: await buildClientRuntime(),
      // Time for a second click, while the page after it is loaded.
      data: (page, params, query) async {
        if (page == 'views/note.lah') {
          await Future<void>.delayed(const Duration(milliseconds: 600));
        }
        return const {};
      },
      routes: (app) => app.serverFunction(
        'notes.add',
        access: Access.public,
        input: Field.object({'title': Field.string()}),
        handler: (context, input) {
          calls++;
          if (input['title'] == '') {
            throw ApiException(
              status: 409,
              code: 'no_title',
              message: 'It needs a title',
            );
          }
          added.add(input['title']);
          return {'id': 'a&${added.length}', 'title': input['title']};
        },
      ),
    );
    final browser = await openBrowser();
    Future<void> shows(String selector, String text) => browser.until(
      'document.querySelector("$selector")?.innerText === "$text"',
    );
    await browser.open('${server.uri('/new')}');

    // Refused, it stays where it is.
    await browser.click('#add');
    await shows('#error', 'It needs a title');
    expect(await browser.text('h1'), 'New');

    await browser.type('#title', 'Tea');
    // The page itself clicks again: it knows first that it was a success.
    await browser.eval('''
      new MutationObserver(() => {
        if (document.querySelector('#status').innerText !== 'success') return;
        const before = sessionStorage.clicks ?? 0;
        document.querySelector('#add').click();
        sessionStorage.clicks = Number(before) + 1;
      }).observe(document.querySelector('#status'),
          { childList: true, characterData: true, subtree: true });
    ''');
    await browser.navigates(() => browser.click('#add'));
    await shows('h1', 'Note a&1');
    expect(await browser.eval('sessionStorage.clicks'), '1');
    expect(calls, 2, reason: 'the refused one, and one for two clicks');
    expect(await browser.eval('location.pathname'), '/notes/a%261');
    expect(added, ['Tea']);

    // Back at the form, the next one can be added.
    await browser.eval('history.back()');
    await shows('h1', 'New');
    expect(await browser.eval('document.querySelector("#title").value'), '');
    await browser.type('#title', 'Milk');
    await browser.navigates(() => browser.click('#add'));
    await shows('h1', 'Note a&2');
    expect(added, ['Tea', 'Milk']);
  }, skip: findBrowser() == null ? 'needs Chrome' : null);

  test('changes the query of the address', () async {
    final server = await serveFiles({
      'views/filter.lah': _filter,
      'views/done.lah': _done,
    }, clientRuntime: await buildClientRuntime());
    final browser = await openBrowser();
    Future<void> shows(String title, String chosen) async {
      await browser.until(
        'document.querySelector("h1")?.innerText.trim() === "$title"',
      );
      await browser.until(
        'document.querySelector("#filter").value === "$chosen"',
      );
    }

    Future<void> choose(String value) => browser.navigates(
      () => browser.eval('''
        const field = document.querySelector('#filter');
        field.value = '$value';
        field.dispatchEvent(new Event('change', { bubbles: true }));
      '''),
    );

    await browser.open('${server.uri('/filter?q=x%20y#top')}');
    await browser.navigates(() => browser.click('#next'));
    await shows('all 2 x y', 'all');
    // The page number is for the filter before; the rest stays.
    await choose('a&b');
    await shows('a&b 1 x y', 'a&b');
    expect(
      await browser.eval('location.pathname + location.search + location.hash'),
      '/filter?q=x+y&filter=a%26b',
    );
    await choose('done');
    await shows('done 1 x y', 'done');

    // The field says what the page shows, not what was chosen on leaving it:
    // when the browser kept the page, and when it loads it again.
    await browser.eval('history.back()');
    await shows('a&b 1 x y', 'a&b');
    for (var i = 0; i < 10; i++) {
      await browser.open('${server.uri('/done?$i')}');
    }
    await browser.eval('history.go(-11)');
    await shows('all 2 x y', 'all');

    await choose('done');
    await shows('done 1 x y', 'done');
    await browser.navigates(() => browser.click('#reset'));
    await shows('all 1', 'all');
    expect(await browser.eval('location.href'), '${server.uri('/filter')}');
    expect(browser.errors, isEmpty);
  }, skip: findBrowser() == null ? 'needs Chrome' : null);

  test('opens pages, and comes back', () async {
    final server = await serveFiles({
      'views/index.lah': _list,
      'views/task.lah': _task,
      'views/done.lah': _done,
      'components/row.lah': _row,
    }, clientRuntime: await buildClientRuntime());
    final browser = await openBrowser();
    Future<void> shows(String title) =>
        browser.until('document.querySelector("h1")?.innerText === "$title"');

    await browser.open('${server.uri('/done')}');
    await browser.open('${server.uri('/')}');
    for (final (index, id) in ['a?b&c', 'ö z'].indexed) {
      await browser.navigates(
        () => browser.click('.row:nth-of-type(${index + 2})'),
      );
      await shows(id);
      expect(await browser.text('p'), 'a&b');
      await browser.click('button');
      await shows('List');
    }

    // Opened anew, a page starts with its first state.
    await browser.click('#open');
    await browser.until('document.querySelector("#open").innerText === "open"');
    await browser.open('${server.uri('/')}');
    expect(await browser.text('#open'), 'closed');

    // Going back from the page that took its place skips the list.
    final length = await browser.eval('history.length');
    await browser.navigates(() => browser.click('#done'));
    await shows('Done');
    expect(await browser.eval('history.length'), length);
    expect(browser.errors, isEmpty);
  }, skip: findBrowser() == null ? 'needs Chrome' : null);
}
