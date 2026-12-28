# LAHG v1.3.0

Components talk to the server, and to each other, with a few lines. LAHG keeps track of what is
idle, busy, done or failed. The documentation calls this the component cycle, and in code it
is `cycle`.

Update if you run an application from its source instead of a build: see
[Security](#security).

## New

- **`cycle.action`** calls a server function from an event handler and knows how it goes:

  ```jsx
  function AddTask(props, cycle) {
    const title = cycle.state('');
    const add = cycle.action('tasks.add', { reset: ['title'], reload: ['tasks.list'] });
    return (
      <form onSubmit={() => add.run({ title: title.value })}>
        <input aria-label="Title" value={title.value} onInput={(e) => title.value = e.target.value} />
        <button type="submit" disabled={add.isBusy}>Add</button>
        {add.isError && <p role="alert">{add.error.message}</p>}
      </form>
    );
  }
  ```

  After a success, `data` puts the answer into other state, `reset` sets state to its first
  value, and `reload` asks the queries of the page with that name again, also in other
  components. `finish.of(task.id)` gives each row of a list a status of its own.
- **`cycle.query('tasks.list', { page: 1 })`** asks a server function by its name. Components
  that ask the same at the same time share one request. The form with a function stays.
- **`cycle.state`** works in the browser with texts, lists and objects, not only with numbers
  and booleans. `const title = cycle.state('')` has one name in place of the two of
  `useState`: it is read as `title.value` and changed with `title.value = 'Tea'`.
- **Names are checked.** When a page calls a server function that does not exist, the server
  logs a warning with the place and the closest name.
- **Options are checked.** `lahg analyze`, `lahg build` and the editor report what `cycle`
  does not take, such as an option `relod`, as the error LAHG1018.
- **Guides:** [a page that talks to the server](components.md#a-page-that-talks-to-the-server)
  with `lahg_ui`, and [Services](services.md) about repositories, Redis and isolates.
- The extension for VS Code, 0.8.0, has snippets for queries and actions.

`rpc()` and `useState` work as before.

## Corrected

- When a visitor comes back to a page with the buttons of the browser, its queries are asked
  again, and the state has what the fields show. Text that somebody types before the script of
  the page has run is no longer lost.
- `cycle.query` in a component that returns `<>…</>` is answered. It stayed busy.
- The browser console no longer warns about components with state inside a conditional or a
  list.

## Security

With a root such as `.`, which new applications have, the styles of a page named the full path
of the folder on the server in a comment, for example `/* /home/ada/shop/styles/site.css */`.
The path can contain the name of a user; it gives no access.

Versions up to 1.2.0 are affected when a server runs from the source, with `lahg dev` or
`dart run bin/server.dart`. What `lahg build` makes is not.

## Updating

Install the new SDK, write `ref: v1.3.0` for all lahg packages in `pubspec.yaml` and run
`lahg sdk use`. The command and the packages have to be of the same minor version: `lahg` 1.2
refuses a project with packages of 1.3, and the other way round.

**Check your use of the `error` of a query.** It was a text and is now an object,
`{code, message, status, fields}`, like the error of an action. `{tasks.error}` still shows
the message. Code that treats it as a text, such as `tasks.error.includes('…')`, needs
`tasks.error.message`.

A build can now fail for a page that uses `cycle` wrongly. Such a page failed before as well,
but only when somebody opened it.

## Known limitations

- The input of a query is decided when the page is rendered. When state is used in it, the
  query does not follow the state, and the server logs a warning.
- `lahg analyze` and the editor do not know the server functions, so they do not check names.
- The actions of a page run one after the other.

This version was not tested on macOS or in Safari before its release. The
[release page](https://github.com/lahgframework/lahg/releases/tag/v1.3.0) says whether there
is an archive for macOS; without one, install from git there.

What [v1.0.1](release-notes-v1.0.1.md#known-limitations) says about the browser and the time
rendering takes remains true.
