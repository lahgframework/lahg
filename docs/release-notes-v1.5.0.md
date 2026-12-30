# LAHG v1.5.0

Components can have state together, and state can outlive the page. A query follows the state
in its input. All of it is written with the hooks of 1.3: there is nothing to install or to
set up.

## New

- **`share`** gives state a name. All components of the page that use the name have it
  together, wherever they are:

  ```jsx
  const open = cycle.state(false, { share: 'panel' });
  ```

  Different first values, and a name that is probably misspelled, are reported.
- **`keep: true`** next to `share` keeps the value for the other pages of the site and for a
  reload, as long as the tab is open. It is for drafts and steps:

  ```jsx
  const title = cycle.state('', { share: 'new-task', keep: true });
  ```
- **`cycle.query` follows state.** When the state in its input changes, the query is asked
  again. While somebody types, it waits for a short pause, and only the answer to the last
  input counts:

  ```jsx
  const text = cycle.state('');
  const found = cycle.query('tasks.find', { text: text.value });
  ```
- **The guide describes** how a page
  [shows a result before the server has answered](language.md#actions), and how
  [one page fades into the next](language.md#from-one-page-to-the-next) with a rule in the
  stylesheet. [`examples/task_app`](../examples/task_app) does both, and keeps the draft of a
  new task.
- `closestName` in `lahg_core` finds the one of several names that somebody probably meant.
- The extension for VS Code, 0.10.0, has the snippets `share` and `keep`.

[Shared state](language.md#shared-state) and [queries](language.md#queries) in the guide have
the rules and more examples.

## Corrected

- `cycle.state()` ignored options it does not have. They are the error LAHG1018 now.
- `Browser.click` of `lahg_testing` failed while one page faded into the next. It waits until
  that is over.

## Updating

Install the new SDK, write `ref: v1.5.0` for all lahg packages in `pubspec.yaml` and run
`lahg sdk use`. The command and the packages have to be of the same minor version: `lahg` 1.4
refuses a project with packages of 1.5, and the other way round.

Two things can differ for an application that worked with 1.4:

- A query with state in its input was asked once, and the server logged a warning. It is asked
  again now whenever that state changes. To ask only once, give it a value that is not state,
  such as a prop.
- A second argument of `cycle.state()` with anything but `share` and `keep` does not compile.
  It did nothing before, so it can be removed.

## Known limitations

- What is kept stays in the tab after signing out. Keep nothing that only one person may read.
- The server does not know a kept value. The page can show the first value for a moment.
- `reset` of an action takes out what is kept. A form that is posted without an action does
  not.
- While a query is asked again because of its input, `isBusy` stays `false` and the page has
  the data from before.
- A query in a component that is brought to life later, with `data-lahg-hydrate`, can stay
  without data. Leave the attribute out for such a component.

What [v1.4.0](release-notes-v1.4.0.md#known-limitations) says about `cycle.navigator` and
addresses remains true, and so does what
[v1.3.0](release-notes-v1.3.0.md#known-limitations) says about names and actions.

This version was not tested on macOS or in Safari before its release. The
[release page](https://github.com/lahgframework/lahg/releases/tag/v1.5.0) says whether there
is an archive for macOS; without one, install from git there.
