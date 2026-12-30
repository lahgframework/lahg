# LAHG v1.8.0

Components with state of their own work together with what is around them, lists can be
filtered in the browser, and an action can ask first and show its result at once. An
application needs no changes.

## New

- **Components follow their props.** A component with state shows the props it is given as they
  change, and the functions it is given change the state around it. So a row of a list can
  have state, such as whether it is being edited. Before, such a component kept showing what
  the props were when the page was rendered. See
  [components with state of their own](language.md#components-with-state-of-their-own).
- **Functions of lists follow the state.** `filter`, `find`, `findIndex`, `some`, `every` and
  `map` work in the markup and in handlers:
  `items.value.filter((item) => !item.done).map((item) => <li key={item.id}>{item.name}</li>)`.
  `find` and `findIndex` are new on the server as well.
- **`cycle.window.confirm(text)`** asks the visitor in a dialog of the browser, and the handler
  goes on with the answer. See [the window](language.md#the-window).
- **`ConfirmButton`** of `lahg_ui` is a button with a dialog of its own, for every row of a
  list if need be.
- **`expect`** of `cycle.action()` shows what a state or a query is going to be from the click
  on. When the server refuses, only that change is taken back. See
  [showing the result at once](language.md#showing-the-result-at-once).

## Fixed

- Rows that the browser adds to a list have ids of their own for `useId`. They shared one, so
  a label could belong to the field of another row.
- `tasks.data?.filter(…)` is `null` in the browser while there is no data, without a warning,
  and what comes after it in the same chain is not called. On the server that was an error.

## Size and speed

Compared with v1.7.0, on one computer with Windows and Chrome: pages are rendered as fast. The
script of the browser has 80.0 KB instead of 77.1 KB, compressed.

## Updating

Install the new SDK, write `ref: v1.8.0` for all lahg packages in `pubspec.yaml` and run
`lahg sdk use`. The command and the packages have to be of the same minor version.

Two things can differ:

- A component with state that was given other props later shows them now. One that should keep
  the first value takes it into its state: `cycle.state(task.title)`.
- What `lahg analyze` reported as not following the state may follow it now, such as a
  `filter`. Workarounds for it go on working.

## Known limitations

- `reduce`, functions of your own in the markup, and rows with variables or an `if` before
  `return` are still worked out on the server only, which is reported.
- `expect` changes the state and queries of its own component. Others, such as a count
  elsewhere on the page, follow when the server has answered.
- A state that the visitor changes while an action is on its way keeps what was expected
  before that, also when the server refuses. A query has no such changes.

What [v1.7.0](release-notes-v1.7.0.md#known-limitations) says of kept state remains true. Of
[v1.6.0](release-notes-v1.6.0.md#known-limitations), one thing has changed: a component that
reads `cycle.window` can change the state around it.

This version was not tested on macOS or in Safari before its release. The
[release page](https://github.com/lahgframework/lahg/releases/tag/v1.8.0) says whether there
is an archive for macOS; without one, install from git there.
