/// State that components share, from a real server to Chrome.
@Timeout(Duration(minutes: 2))
library;

import 'package:lahg_testing/lahg_testing.dart';
import 'package:test/test.dart';

const _page = r'''
import Panel from '../components/panel.lah';
import Pick from '../components/pick.lah';

function Page(props, cycle) {
  const open = cycle.state(false, { share: 'panel' });
  const picked = cycle.state([], { share: 'picked' });
  const more = cycle.state(['a']);
  return (
    <main>
      <title>Shared</title>
      <button id="toggle" onClick={() => open.value = !open.value}>{open.value ? 'Hide' : 'Show'}</button>
      <p id="picked">{picked.value.length} {picked.value.join(' ')}</p>
      <button id="more" onClick={() => more.value = ['a', 'b']}>More</button>
      <ul>{more.value.map((id) => <li key={id}><Pick /></li>)}</ul>
      <Panel />
    </main>
  );
}
export default Page;
''';

const _panel = r'''
function Panel(props, cycle) {
  const isOpen = cycle.state(false, { share: 'panel' });
  const text = cycle.state('', { share: 'draft' });
  return (
    <section>
      {isOpen.value && <p id="panel">
        <input id="text" value={text.value} onInput={(e) => text.value = e.target.value} />
        <button id="close" onClick={() => isOpen.value = false}>Close</button>
      </p>}
      <Echo />
    </section>
  );
}
function Echo(props, cycle) {
  const text = cycle.state('', { share: 'draft' });
  return <b id="echo">{text.value}</b>;
}
export default Panel;
''';

const _pick = r'''
function Pick(props, cycle) {
  const picked = cycle.state([], { share: 'picked' });
  return <button className="pick" onClick={() => picked.value = [...picked.value, 'x']}>{picked.value.length}</button>;
}
export default Pick;
''';

void main() {
  test('components of a page share state', () async {
    final server = await serveFiles({
      'views/index.lah': _page,
      'components/panel.lah': _panel,
      'components/pick.lah': _pick,
    }, clientRuntime: await buildClientRuntime());
    final browser = await openBrowser();
    Future<void> shows(String selector, String text) => browser.until(
      'document.querySelector("$selector")?.innerText.trim() === "$text"',
    );
    await browser.open('${server.uri('/')}');

    // From a component to the one inside of it, and back.
    await browser.click('#toggle');
    await browser.until('document.querySelector("#panel") !== null');
    await browser.type('#text', 'Tea');
    await shows('#echo', 'Tea');
    await browser.click('#close');
    await shows('#toggle', 'Show');
    await browser.until('document.querySelector("#panel") === null');
    await browser.click('#toggle');
    await browser.until('document.querySelector("#text")?.value === "Tea"');

    // Rows, also one that comes later.
    await browser.click('.pick');
    await shows('#picked', '1 x');
    await browser.click('#more');
    await shows('li:nth-of-type(2) .pick', '1');
    await browser.click('li:nth-of-type(2) .pick');
    await shows('#picked', '2 x x');
    await shows('li:nth-of-type(1) .pick', '2');
    expect(browser.errors, isEmpty);

    // It is the page that remembers, not the browser.
    await browser.open('${server.uri('/')}');
    expect(await browser.text('#toggle'), 'Show');
    expect(await browser.text('#picked'), startsWith('0'));
  }, skip: findBrowser() == null ? 'needs Chrome' : null);
}
