# Getting started

You need the [Dart SDK](https://dart.dev/get-dart), 3.14 or newer. There is no Node.js
and no JavaScript package involved.

## Install the command

**With the SDK.** An archive for Linux, macOS or Windows with the command, all packages and
this documentation. Take the one for your platform from the
[releases](https://github.com/lahgframework/lahg/releases), and the `.sha256` next to it:

```console
sha256sum -c lahg-sdk-2.0.1-linux-x64.tar.gz.sha256
tar -xzf lahg-sdk-2.0.1-linux-x64.tar.gz
export PATH="$PATH:$PWD/lahg-sdk-2.0.1/bin"
lahg sdk verify
```

On macOS `shasum -a 256 -c` does the first step. In PowerShell:

```powershell
(Get-FileHash lahg-sdk-2.0.1-windows-x64.tar.gz).Hash   # compare with the .sha256 file
tar -xzf lahg-sdk-2.0.1-windows-x64.tar.gz
$env:PATH += ";$PWD\lahg-sdk-2.0.1\bin"
lahg sdk verify
```

Both change the `PATH` of this terminal only. To have `lahg` in every terminal, also in that
of an editor, add the folder to the profile of your shell, or on Windows to the environment
variables of your account. Then restart the editor: it keeps the `PATH` it was started with.

The programs are not signed. macOS and Windows may ask before they run one that a browser
downloaded.

| Archive | Tested on |
|---|---|
| `linux-x64` | Ubuntu, Debian |
| `windows-x64` | Windows 11, Windows Server |
| `macos-arm64` | macOS on Apple silicon |

**From git,** on these and other platforms Dart compiles for:

```console
dart install 'lahg_cli@{git: {url: https://github.com/lahgframework/lahg.git, path: packages/lahg_cli}}'
lahg doctor
```

`dart install` prints a folder to add to the `PATH`, unless it is there.

Either way `lahg doctor` says what is missing. The packages are not on pub.dev; projects
get them from the same place as the command. With the SDK, somebody who clones your
project runs `lahg sdk use` in it once.

## Create an application

```console
lahg create shop --template fullstack
cd shop
lahg dev
```

Open the address it prints. The page is a list of tasks, kept in a SQLite database.
Leave `lahg dev` running: pages follow when you save a file, and mistakes appear in the
terminal and over the page.

| Path | What it is |
|---|---|
| `views/` | pages; `views/about.lah` is served at `/about`, `views/home.lah` at `/` |
| `components/` | what pages are made of |
| `styles/`, `public/` | stylesheets; files anyone may download |
| `lib/app.dart` | builds the application: routes, data, functions for the browser |
| `bin/server.dart` | starts it |
| `test/` | tests |

The other templates are `minimal`, `ssr` and `api`. The page at `/` can have any name:
`lahg create shop --entry dashboard` begins with `views/dashboard.lah`, and `entry` in
`lib/app.dart` says which one it is.

## A page

A `.lah` file is a module in a dialect of JSX. Its default export is the page. Save this
as `views/about.lah` and open `/about`:

```jsx
function About({ query }) {
  return (
    <main>
      <title>About</title>
      <h1>About {query && query.name ? query.name : 'us'}</h1>
      <p>Rendered on the server.</p>
    </main>
  );
}

export default About;
```

`/about?name=Mira` greets Mira. The page needs no script, so it gets none.

## Something interactive

A component with state is an *island*: the server renders it, and the browser keeps it alive.
`cycle`, its second parameter, has what state needs. `cycle.state` holds a value, which is read
and changed as `.value`:

```jsx
function Basket(props, cycle) {
  const items = cycle.state([{ id: 1, name: 'Tea' }]);
  const name = cycle.state('');
  return (
    <main>
      <title>Basket</title>
      <h1>Basket</h1>
      <form onSubmit={() => { items.value = [...items.value, { id: items.value.length + 1, name: name.value }]; name.value = ''; }}>
        <label htmlFor="name">Name</label>
        <input id="name" value={name.value} onInput={(e) => name.value = e.target.value} />
        <button type="submit" disabled={name.value === ''}>Add</button>
      </form>
      {items.value.length > 0
        ? <ul>{items.value.map((item) => <li key={item.id}>{item.name}</li>)}</ul>
        : <p>Nothing yet.</p>}
      <button type="button" onClick={() => items.value = []}>Clear</button>
    </main>
  );
}

export default Basket;
```

No code of yours is compiled for the browser. The server sends what has to happen as data,
and one runtime, shared by all pages, carries it out. What it can do is therefore a part
of the language; [language.md](language.md#in-the-browser) has the rules. When a page has
something the browser cannot do, a warning appears in the terminal of `lahg dev`, and
`lahg build --strict` fails.

## Calling the server

A server function has a name, says who may call it and what it accepts:

```dart
import 'package:lahg_server/lahg_server.dart';

LahgServer createApp() => LahgServer(
  root: '.',
  views: 'views',
  publicDir: 'public',
  data: (page, params, query) => {'greeting': 'Hello'},
  routes: (app) {
    app.serverFunction(
      'greet',
      access: Access.public,
      input: Field.object({'name': Field.string(min: 1, max: 40, trim: true)}),
      handler: (context, input) => 'Hello ${input['name']}!',
    );
  },
);
```

`cycle.action` calls it from an event handler, and knows whether it is busy, done or failed:

```jsx
function Greeting(props, cycle) {
  const name = cycle.state('');
  const greet = cycle.action('greet');
  return (
    <main>
      <title>Greeting</title>
      <h1>Greeting</h1>
      <form onSubmit={() => greet.run({ name: name.value })}>
        <label htmlFor="name">Your name</label>
        <input id="name" value={name.value} onInput={(e) => name.value = e.target.value} />
        <button type="submit" disabled={greet.isBusy}>Greet</button>
      </form>
      <p role="status">{greet.isError ? greet.error.message : greet.data}</p>
    </main>
  );
}

export default Greeting;
```

`data` returns the props of a page. Whatever the browser sends is checked against
`input` before your code sees it. Never trust an id or a role from there: who is
calling is in `context.principal`.

## Test, build, run

```console
lahg test
lahg build
lahg start
```

`build/` is complete: it needs neither the project nor the Dart SDK. How to put it on a
server is in [deployment.md](deployment.md).

## Where to go from here

- [The language](language.md): what a `.lah` file can contain
- [Ecosystem](ecosystem.md): components, forms, validation, sessions, signing in
- [The server](../packages/lahg_server/README.md): routes, middleware, REST, security
- [Configuration](configuration.md) and [troubleshooting](troubleshooting.md)
- Applications to read: [task_app](../examples/task_app),
  [electronic_shop](../examples/electronic_shop),
  [fullstack_app](../examples/fullstack_app), [library_app](../examples/library_app)
