/// `cycle.navigator` between the pages of a real server, in Chrome.
@Timeout(Duration(minutes: 2))
library;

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

void main() {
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
