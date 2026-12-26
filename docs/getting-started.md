# Getting started

You need the [Dart SDK](https://dart.dev/get-dart), 3.14 or newer. There is no Node.js
and no JavaScript package involved.

## Install the command

```console
dart install 'lahg_cli@{git: {url: https://github.com/fajarbesari/lahg.git, path: packages/lahg_cli}}'
lahg doctor
```

`dart install` prints a folder to add to the `PATH`, unless it is there. `lahg doctor`
says what is missing. The packages are not on pub.dev; projects get them from the same
place as the command.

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
| `views/` | pages; `views/about.lah` is served at `/about` |
| `components/` | what pages are made of |
| `styles/`, `public/` | stylesheets; files anyone may download |
| `lib/app.dart` | builds the application: routes, data, functions for the browser |
| `bin/server.dart` | starts it |
| `test/` | tests |

The other templates are `minimal`, `ssr` and `api`.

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

A component that uses `useState` is an *island*: the server renders it, and the browser
keeps it alive.

```jsx
function Basket() {
  const [items, setItems] = useState([{ id: 1, name: 'Tea' }]);
  const [name, setName] = useState('');
  return (
    <main>
      <title>Basket</title>
      <h1>Basket</h1>
      <form onSubmit={() => { setItems([...items, { id: items.length + 1, name: name }]); setName(''); }}>
        <label htmlFor="name">Name</label>
        <input id="name" value={name} onInput={(e) => setName(e.target.value)} />
        <button type="submit" disabled={name === ''}>Add</button>
      </form>
      {items.length > 0
        ? <ul>{items.map((item) => <li key={item.id}>{item.name}</li>)}</ul>
        : <p>Nothing yet.</p>}
      <button type="button" onClick={() => setItems([])}>Clear</button>
    </main>
  );
}

export default Basket;
```

No code of yours is compiled for the browser. The server sends what has to happen as data,
and one runtime, shared by all pages, carries it out. What it can do is therefore a part
of the language; [language.md](language.md#in-the-browser) has the rules. When a page has
something the browser cannot do, a warning appears in the terminal of `lahg dev`.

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

```jsx
<button onClick={() => rpc('greet', { name: name }, { data: setGreeting, error: setProblem })}>Greet</button>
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
- Applications to read: [fullstack_app](../apps/fullstack_app),
  [library_app](../apps/library_app)
