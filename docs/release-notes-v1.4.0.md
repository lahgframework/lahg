# LAHG v1.4.0

Components can open other pages: from an event handler with `cycle.navigator`, and after an
action has succeeded with its option `open`. The server stays the only router. Every page is
loaded as if a link was followed, so state starts with its first value and queries are asked
again.

## New

- **`cycle.navigator`** opens pages of the site from an event handler:

  ```jsx
  cycle.navigator.to('/tasks/:id', { id: task.id })   // a page of the site
  cycle.navigator.replace('/tasks')                   // in the place of this page
  cycle.navigator.back()                              // what the back button does
  ```

  Values are encoded, and only addresses of the own site are opened, also when an address
  comes from data. A link stays the better way to a page when no handler has to decide.
- **`cycle.navigator.setQuery({ filter: 'done', page: null })`** changes the part of the
  address after the `?`. A filter, an order or a page number that is kept there survives a
  reload, works with the back button and can be sent to somebody.
- **`open` of `cycle.action`** opens a page after a success, with `:id` from the answer. After
  a failure the page stays. The action cannot run a second time while the next page is loaded:

  ```jsx
  const add = cycle.action('tasks.add', { open: '/tasks/:id' });
  ```
- **Addresses are checked.** When nothing answers an address that a page opens this way, the
  server logs a warning with the place and the closest page. `lahg analyze`, `lahg build` and
  the editor report what `cycle.navigator` does not take as the error LAHG1018.
- **The editor completes** what comes after `cycle.` and `cycle.navigator.`.
- **[`examples/task_app`](../examples/task_app)** is a list of tasks with a page for each of
  them, a filter in the address and a 404 page.
- New applications of the template `fullstack` use `cycle.state` and `cycle.action`.
- The extension for VS Code, 0.9.0, has the snippet `navigate`, and its snippets for state use
  `cycle.state`.

[Navigation](language.md#navigation) in the guide has the rules and more examples.

## Corrected

- An event handler that runs an action or calls `rpc()` and also writes `count.value = 1` or
  `count.value++` did only the first, without a word. Such a change inside an `if` did
  nothing. Both are reported now.

## Updating

Install the new SDK, write `ref: v1.4.0` for all lahg packages in `pubspec.yaml` and run
`lahg sdk use`. The command and the packages have to be of the same minor version: `lahg` 1.3
refuses a project with packages of 1.4, and the other way round.

`lahg analyze --strict` and `lahg build --strict` can fail for a handler that passed before,
because of the correction above. The handler did not do what it says in 1.3 either. To change
state after an action, use its options `data` and `reset`.

## Known limitations

- `cycle.navigator` loads the whole page. State that has to survive belongs in the address or
  on the server.
- An address that is worked out, and not written in the call as a text, is not checked.
- The server decodes a path before it looks for the page. A value with a `/` in it therefore
  does not fit into one `:id`.

What [v1.3.0](release-notes-v1.3.0.md#known-limitations) says about queries, names and actions
remains true.

This version was not tested on macOS or in Safari before its release. The
[release page](https://github.com/lahgframework/lahg/releases/tag/v1.4.0) says whether there
is an archive for macOS; without one, install from git there.
