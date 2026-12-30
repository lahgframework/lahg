# Testing

Tests of applications and plugins are ordinary Dart tests, run with `lahg test` or
`dart test`. [lahg_testing](../packages/lahg_testing) has what they need.

| To test | Use |
|---|---|
| markup and accessibility of a component | `renderComponent`, `renderFile`, `isAccessible` |
| pages, routes, sign-in, server functions | `startServer`, `serveFiles`, `server.client()` |
| hydration, clicks, keys, focus | `openBrowser`, a headless Chrome |
| a plugin | `checkPluginLifecycle`, `startPlugins` |
| a store for `lahg_cache` | `checkCacheStore` |

```dart
import 'package:lahg_server/lahg_server.dart';
import 'package:lahg_testing/lahg_testing.dart';
import 'package:test/test.dart';

const page = '''
import Button from 'package:lahg_ui/primitives/button.lah';
function Page(props, cycle) {
  const n = cycle.state(0);
  return <main><Button id="add" onClick={() => n.value++}>{n.value}</Button></main>;
}
export default Page;
''';

void main() {
  test('what the server sends', () {
    final view = renderComponent(page);
    expect(view.role('button', name: '0'), isNotNull);
    expect(view, isAccessible);
  });

  test('a server function', () async {
    final server = await serveFiles(
      {'views/index.lah': page},
      routes: (app) => app.serverFunction(
        'double',
        access: Access.public,
        input: Field.object({'n': Field.integer(max: 100)}),
        handler: (context, input) => (input['n']! as int) * 2,
      ),
    );
    final client = server.client();
    expect((await client.call('double', {'n': 4})).data, 8);
    expect((await client.call('double', {'n': 400})).status, 422);
  });

  test('in the browser', () async {
    final server = await serveFiles(
      {'views/index.lah': page},
      clientRuntime: await buildClientRuntime(),
    );
    final browser = await openBrowser();
    await browser.open('${server.uri('/')}');
    expect(await browser.hydrationChanges(), isEmpty);
    await browser.click('#add');
    await browser.press('Enter');
    expect(await browser.text('#add'), '2');
    expect(browser.errors, isEmpty);
  }, skip: findBrowser() == null ? 'needs Chrome' : null);
}
```

Without Chrome that test is skipped. Set `LAHG_REQUIRE_BROWSER=1` where every test has to
run, such as in CI: then the tests fail and say where they looked.

`browser` also has `hover`, `drag('#a', '#b')`, `type` and `eval`. All but `eval` do what a
visitor does, so what is covered cannot be clicked, and what is not draggable not dragged.

A database for one test is `sqlite::memory:`. `examples/library_app/test/app_test.dart`
tests an application with accounts that way.

A `<dialog>` tells the page that it was closed a moment after it is gone. Wait for what
the page does then before you go on.
