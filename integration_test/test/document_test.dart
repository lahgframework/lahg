/// A page that returns `<html>`: its state reaches the whole document.
@Timeout(Duration(minutes: 2))
library;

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
}
