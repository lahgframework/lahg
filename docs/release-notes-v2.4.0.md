# LAHG v2.4.0

Mistakes that used to show only in the browser are reported before, `view` shows one thing for each
status of a query or an action, and more of the syntax of JavaScript works.

## New

- **`view` shows one thing for each status** of `cycle.query` and `cycle.action`:

  ```jsx
  {tasks.view({
    idle: <p>Your tasks will be here in a moment</p>,
    busy: <p>Loading…</p>,
    error: (problem) => <p role="alert">{problem.message}</p>,
    success: (list) => <ul>{list.map((task) => <li key={task.id}>{task.title}</li>)}</ul>,
  })}
  ```

  A query is `idle` in the page that is sent, until the browser asks. See
  [One view for each status](language.md#one-view-for-each-status).
- **Mistakes that run are reported** by the editor, `lahg analyze` and `lahg build`: names that nobody
  declares in handlers and effects, methods that there are not, misspelled attributes and props, a
  `const` that is assigned to again, a name that is declared twice, a missing comma, a missing
  `return`, and markup that is looked up by state and would never change. See
  [Mistakes that run](language.md#mistakes-that-run).
- **More syntax:** `export default function App() {}`, `export { a, b as c }`, the operator `**`, `sort`
  and `flat` on lists, and `Math.abs`, `ceil`, `floor`, `max`, `min` and `round`. All of it follows the
  state in the browser too. `sort` makes a new list and puts numbers in order by their value, unlike
  in JavaScript.
- **All syntax errors of a file at once:** one for each function or constant that has any, as long as
  the code is indented. Before, the first one hid the others.

## Size and speed

Pages with islands render faster: one with fifty islands took 2.12 ms in v2.3.0 and takes 1.69 ms,
about 20 % less. What is sent is the same. Other pages, compiling, and bringing islands to life in the
browser take as long as before.

The script of the browser has 77.2 KB instead of 76.5 KB, compressed.

## Updating

Install the new SDK, write `ref: v2.4.0` for all lahg packages in `pubspec.yaml` and run
`lahg sdk use`. The command and the packages have to be of the same minor version. The editor uses
the installed command, so restart it afterwards. The extension for VS Code stays the same. From
v1.x, follow [From v1.x to v2.0](migration-v2.0.md) first.

Two things can differ:

- `lahg analyze` and `lahg build` may warn where they said nothing. With `--strict`, a warning is a
  failure. Each warning says what to write instead.
- A handler that calls a method there is not, such as `setItems(items.toSorted())`, is left out of
  the page, with a warning (LAHG2001). It used to be sent, and failed when somebody clicked.

## Known limitations

- `view` goes into an element. What a component returns is decided once, on the server, so
  `return tasks.view({ … })` never changes, and is reported.
- `status`, `isIdle` and `isBusy` of a query are what they were: it is `busy` from the start for them,
  and `idle` only for `view`.
- There is no `switch`, and `export { a } from './b.lah'` is missing: import the names, and export
  them.
- What a value is, is not always known: nothing is said about `table.close()`, since `table` may have
  such a function, and nothing about a prop of a component with `...rest`.
- While a file has syntax errors, its other problems are not reported.

There is no archive for macOS, and this version was not tested on macOS or in Safari. Install
v2.4.0 from git there.

What [v2.3.0](release-notes-v2.3.0.md#known-limitations) says remains true, except that misspelled
attributes and props are reported now.
