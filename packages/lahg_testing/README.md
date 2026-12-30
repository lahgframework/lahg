# lahg_testing

Helpers for tests of LAHG applications, components and plugins. The tests are ordinary
`package:test` tests, run by `dart test`. Add it to `dev_dependencies`.

## Components

```dart
import 'package:lahg_testing/lahg_testing.dart';
import 'package:test/test.dart';

test('a disabled button', () {
  final view = renderComponent('''
    import Button from './components/button.lah';
    function Page({ busy }) { return <Button disabled={busy}>Save</Button>; }
    export default Page;
  ''', props: {'busy': true});

  expect(view.role('button', name: 'Save').attributes, contains('disabled'));
  expect(view, isAccessible);
});
```

This is what the server sends, before any script runs. `renderFile('views/index.lah')`
renders an existing page. Warnings of the compiler fail the test unless
`allowWarnings: true`.

`view.role(role, name:)`, `view.field(label)` and `view.find(selector)` return the one
element that fits and fail with the markup otherwise. `view.all(selector)`,
`view.text`, `view.css` and `view.html` give the rest.

`isAccessible` finds missing labels, names and `alt` texts, broken `aria-*` references,
duplicate ids, and controls the keyboard cannot reach. It sees markup only, so passing
does not prove a page accessible.

## Servers

```dart
final server = await serveFiles(
  {'views/index.lah': '...'},
  routes: (app) => app.serverFunction(...),
);
final ada = server.client();              // one visitor: keeps cookies and CSRF token
await ada.submit('/login', {'user': 'ada', 'code': '...'});
expect((await ada.call('notes.add', {'title': 'Milk'})).data, ...);
expect((await ada.get('/')).page.role('heading', name: 'Notes'), isNotNull);
```

`startServer(createApp(port: 0))` does the same for your own `LahgServer`. Servers,
clients and folders made by `projectWith({...})` go away with the test.

## In the browser

For events, focus and hydration there is a headless Chrome, found on the machine or by
`CHROME_EXECUTABLE`:

```dart
late String runtime;
late Browser browser;
setUpAll(() async {
  runtime = await buildClientRuntime();   // some seconds the first time
  browser = await openBrowser();
});

test('counts', () async {
  final server = await serveFiles({...}, clientRuntime: runtime);
  await browser.open('${server.uri('/')}');
  expect(await browser.hydrationChanges(), isEmpty);
  await browser.click('#add');            // a real click: moves the focus, too
  await browser.press('Enter');
  expect(await browser.text('output'), '2');
  expect(browser.errors, isEmpty);
});
```

`hover('#help')` moves the mouse onto an element, and `drag('#a', '#b')` drags one onto
another.

`hydrationChanges()` compares the page with what the server sent and lists every
difference. `findBrowser()` is `null` where there is no Chrome; use it for `skip:`. With
`LAHG_REQUIRE_BROWSER=1`, for CI, it throws instead.

## Plugins

```dart
await startPlugins({MyPlugin(): {'from': 3}});           // disposed after the test
await checkPluginLifecycle(MyPlugin.new);                // start, stop, start again, twice at once
expect(startPlugins({MyPlugin(): {'from': -1}}),
    throwsA(isPluginException(PluginException.configuration)));
```
