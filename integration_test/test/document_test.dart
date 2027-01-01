/// A page that returns `<html>`: its state reaches the whole document.
@Timeout(Duration(minutes: 2))
library;

import 'package:lahg_server/lahg_server.dart';
import 'package:lahg_testing/lahg_testing.dart';
import 'package:test/test.dart';

const _layout = r'''
export function Layout({ children }, cycle) {
  const isDark = cycle.state(false);
  return (
    <html lang="id" data-theme={isDark.value ? 'dark' : 'light'}>
      <head>
        <title>Halo</title>
      </head>
      <body className={isDark.value ? 'night' : 'day'}>
        <button id="theme" onClick={() => isDark.value = !isDark.value}>{isDark.value ? 'on' : 'off'}</button>
        {children}
        <footer>{isDark.value ? <b>dark</b> : <i>light</i>}</footer>
      </body>
    </html>
  );
}
''';

const _page = r'''
import { Layout } from '../layout.lah';

function Counter(props, cycle) {
  const n = cycle.state(1);
  return <button id="count" onClick={() => n.value++}>{n.value}</button>;
}

function Page() {
  return <Layout><Counter /><a href="/other">other</a></Layout>;
}
export default Page;
''';

void main() {
  final skip = findBrowser() == null ? 'needs Chrome' : null;

  test('the document follows the state of its component', () async {
    final server = await serveFiles({
      'layout.lah': _layout,
      'views/index.lah': _page,
      'views/other.lah': _page.replaceFirst('<Counter />', '<p>other</p>'),
    }, clientRuntime: await buildClientRuntime());
    final browser = await openBrowser();
    await browser.open('${server.uri('/')}');

    const now =
        '[document.documentElement.lang, document.documentElement.dataset.theme,'
        ' document.body.className, document.querySelector("#theme").textContent,'
        ' document.querySelector("#count")?.textContent,'
        ' document.querySelector("footer").textContent].join(" ")';
    expect(await browser.eval(now), 'id light day off 1 light');
    await browser.eval('document.querySelector("#theme").click()');
    await browser.until('$now === "id dark night on 1 dark"');
    await browser.eval('document.querySelector("#count").click()');
    await browser.until('$now === "id dark night on 2 dark"');
    await browser.eval('document.querySelector("#theme").click()');
    await browser.until('$now === "id light day off 2 light"');
    expect(await browser.eval('document.title'), 'Halo');
    expect(
      await browser.eval(
        'document.querySelectorAll("html, head, body").length',
      ),
      3,
    );
  }, skip: skip);

  group('a page with state of its own in such a layout', () {
    Future<Browser> open(String page) async {
      final server = await serveFiles(
        {'layout.lah': _layout, 'views/index.lah': page},
        routes: (lahg) => lahg.serverFunction(
          'tea',
          access: Access.public,
          input: Field.object(const {}),
          handler: (_, _) => 'from the server',
        ),
        clientRuntime: await buildClientRuntime(),
      );
      final browser = await openBrowser();
      await browser.open('${server.uri('/')}');
      return browser;
    }

    const document =
        '[document.documentElement.lang, document.documentElement.dataset.theme,'
        ' document.body.className, document.querySelector("#theme").textContent,'
        ' document.querySelector("footer").textContent].join(" ")';
    String text(String selector) =>
        'document.querySelector("$selector").textContent';

    test('both follow what they have', () async {
      final browser = await open(r'''
import { Layout } from '../layout.lah';

function Row({ name, onPick }, cycle) {
  const isOn = cycle.state(false);
  return <li><button id={name} onClick={() => { isOn.value = !isOn.value; onPick(name); }}>{name}{isOn.value && '!'}</button></li>;
}

function Page(props, cycle) {
  const n = cycle.state(1);
  const picked = cycle.state('none');
  const keys = cycle.state(0);
  const names = cycle.state(['a']);
  const text = cycle.state('');
  const tea = cycle.query('tea');
  const field = cycle.element();
  cycle.on('keydown', () => keys.value++, { key: 'k' });
  cycle.after(50, () => picked.value = 'late');
  return (
    <Layout>
      <button id="count" onClick={() => n.value++}>{n.value}</button>
      <button id="add" onClick={() => { names.value = [...names.value, 'b']; field.focus(); }}>add</button>
      <input id="text" ref={field} value={text.value} onInput={(e) => text.value = e.target.value} />
      <p id="all">{n.value} {picked.value} {keys.value} {text.value} {tea.data}</p>
      {n.value > 2 ? <b id="many">many</b> : <i id="few">few</i>}
      <ul>{names.value.map((name) => <Row key={name} name={name} onPick={(name) => picked.value = name} />)}</ul>
    </Layout>
  );
}
export default Page;
''');
      await browser.until('${text('#all')} === "1 late 0  from the server"');
      await browser.click('#theme');
      await browser.until('$document === "id dark night on dark"');
      await browser.click('#count');
      await browser.click('#count');
      await browser.until('!!document.querySelector("#many")');
      await browser.click('#add');
      await browser.until('document.activeElement.id === "text"');
      await browser.type('#text', 'x');
      await browser.click('#b');
      await browser.press('k');
      await browser.until('${text('#all')} === "3 b 1 x from the server"');
      expect(await browser.eval(text('ul')), 'ab!');
      await browser.click('#theme');
      await browser.until('$document === "id light day off light"');
      expect(await browser.text('#all'), '3 b 1 x from the server');
      expect(browser.errors, isEmpty);
      expect(browser.messages, isEmpty);
    });

    test('however many there are, and <html> follows all', () async {
      final browser = await open(r'''
function Shell({ lang, children }, cycle) {
  const isWide = cycle.state(false);
  return (
    <html lang={lang} className={isWide.value ? 'wide' : 'narrow'}>
      <body>
        <button id="wide" onClick={() => isWide.value = !isWide.value}>{isWide.value ? 'less' : 'more'}</button>
        {children}
      </body>
    </html>
  );
}

function Middle({ lang, onLang, children }, cycle) {
  const m = cycle.state(0);
  return (
    <Shell lang={lang}>
      <button id="middle" onClick={() => { m.value++; onLang(); }}>{m.value}</button>
      {children}
    </Shell>
  );
}

function Page(props, cycle) {
  const lang = cycle.state('en');
  const change = () => lang.value = lang.value === 'en' ? 'id' : 'en';
  return <Middle lang={lang.value} onLang={change}><title>Three</title><p id="lang">{lang.value}</p></Middle>;
}
export default Page;
''');
      const now =
          '[document.documentElement.lang, document.documentElement.className,'
          ' document.querySelector("#wide").textContent,'
          ' document.querySelector("#middle").textContent,'
          ' document.querySelector("#lang").textContent].join(" ")';
      expect(await browser.eval(now), 'en narrow more 0 en');
      await browser.click('#middle');
      await browser.until('$now === "id narrow more 1 id"');
      await browser.click('#wide');
      await browser.click('#middle');
      await browser.until('$now === "en wide less 2 en"');
      expect(await browser.eval('document.title'), 'Three');
      expect(browser.messages, isEmpty);
    });

    test('the page is a valid document, with and without <body>', () async {
      for (final (start, end) in [
        ('<body className="b">', '</body>'),
        ('', ''),
      ]) {
        final view = renderComponent('''
function Layout({ children }, cycle) {
  const a = cycle.state('layout');
  return <html lang="id" title={a.value}><head><title>T</title></head>$start{children}$end</html>;
}
function Page(props, cycle) {
  const b = cycle.state('page');
  return <Layout><p>{b.value}</p></Layout>;
}
export default Page;
''');
        final html = view.document.documentElement!;
        expect(html.attributes['lang'], 'id');
        expect(html.attributes['title'], 'layout');
        expect(
          view.document.querySelectorAll('[data-lahg-island]'),
          hasLength(2),
        );
        // Around <html>, and with nothing to see in it.
        final around = view.document.querySelector(
          '[data-lahg-island="${html.attributes['data-lahg-around']}"]',
        )!;
        expect(around.parent, view.body);
        expect(around.attributes, contains('hidden'));
        expect(around.text, isEmpty);
        expect(view.text.trim(), 'page');
      }
    });
  }, skip: skip);
}
