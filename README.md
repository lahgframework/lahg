# LAHG

LAHG is a fullstack web framework for Dart. Its pages and components are written in
LAH, in files that end with `.lah`.

> **LAH (Logic-Augmented Hypertext)** is a declarative programming language that combines
> application logic with hypertext markup to build interactive web interfaces.

The server renders LAH to HTML, and the browser loads a script only when a page has something
interactive. LAHG also brings server functions, sessions, databases, forms, testing and the `lahg`
command, and it does not need Node.js.

**[Website and documentation](https://lahgframework.github.io/lahg/)** (in Indonesian) ·
[Getting started](docs/getting-started.md) ·
[Guides in English](docs) ·
[Examples](examples) ·
[Download](https://github.com/lahgframework/lahg/releases/latest)

## Changelog

What each version brought. Its number leads to the release notes.

### [2.5.0](docs/release-notes-v2.5.0.md) (2027-01-02)

- Pages after the first one link their styles: a visit of five pages of the example shop weighs a
  third less, and the next page is shown earlier.
- `export { a } from './b.lah'`.
- A benchmark of what a visitor downloads and waits for.

### [2.4.0](docs/release-notes-v2.4.0.md) (2027-01-02)

- `view` shows one thing for each status of a query or an action: `idle`, `busy`, `error`, `success`.
- Mistakes that run are reported, and all syntax errors of a file at once.
- `export default function`, `export { … }`, `**`, `sort`, `flat` and some of `Math`.
- Pages with islands render faster.

### [2.3.0](docs/release-notes-v2.3.0.md) (2027-01-02)

- The editor explains components, props and `cycle`, in suggestions and under the mouse.
- It knows the names of your server functions and pages, from your Dart code and `views/`.
- LAHG2007 and LAHG2008 warn of a misspelled one, in the editor, `lahg analyze` and `lahg build`.

### [2.2.0](docs/release-notes-v2.2.0.md) (2027-01-01)

- The editor writes an element with the attributes it needs, and imports the component you pick.
- LAHG2006 warns of a missing one, in the editor, `lahg analyze` and `lahg build`.
- Completion of values, classes, files of packages, and of what comes after a dot.

### [2.1.0](docs/release-notes-v2.1.0.md) (2027-01-01)

- `onEnterView` and `onLeaveView` run when an element comes into view, and when it has left it.
- `Counter`, `Countdown`, `Carousel`, `Parallax` and `Reveal` in `lahg_ui`.
- `lahg migrate` says what a script does, and what does the same in LAH.
- Error pages get the data of pages, and `defaultValue` is reported.
- Tests can set the size of the window and take pictures of a page.

### [2.0.1](docs/release-notes-v2.0.1.md) (2027-01-01)

- A page with state of its own works in a layout that has state and returns `<html>`.
- A handler sees the window as it is when it runs, also while the visitor scrolls.

### [2.0.0](docs/release-notes-v2.0.0.md) (2026-12-31)

- **Breaking:** an application is written in LAH and Dart
- To update, run `lahg migrate` with v1.9.0 first: [From v1.x to v2.0](docs/migration-v2.0.md).

### [1.9.0](docs/release-notes-v1.9.0.md) (2026-12-31)

- `lahg migrate` turns `.jsx` files and `.html` pages into `.lah` files, for LAHG 2.0.
- A page may return `<html>`, and so decide on its language and the attributes of `<body>`.
- Pages and the script of the browser are smaller.

### [1.8.0](docs/release-notes-v1.8.0.md) (2026-12-31)

- A component with state of its own follows its props and may change the state around it, so
  a row of a list can have state.
- `cycle.window.confirm` and `ConfirmButton` ask before something is done, and `expect` shows
  what an action is going to change before the server has answered.
- `filter`, `find`, `some`, `every` and `map` with a function follow the state.

### [1.7.0](docs/release-notes-v1.7.0.md) (2026-12-31)

- What a signed-in user wrote into state with `keep: true` is deleted after they sign out.
- Pages with many components that have state are rendered about 15 % faster, and the script
  of the browser is 4 % smaller.

### [1.6.0](docs/release-notes-v1.6.0.md) (2026-12-30)

- Handlers can have conditions and several steps, and hear every event of the browser.
- `cycle.element`, `cycle.on`, `cycle.window`, `cycle.after` and `cycle.every`: focus, keys,
  the window and time without any JavaScript.
- `lahg_ui` has a menu, tooltip, toast, tabs, combobox and a list to put in order.
- The tools warn of code that is neither LAH nor Dart.

### [1.5.1](docs/release-notes-v1.5.1.md) (2026-12-30)

- State with `keep: true` no longer hides newer data of the server after it was saved.

### [1.5.0](docs/release-notes-v1.5.0.md) (2026-12-30)

- Components share state with `cycle.state(false, { share: 'panel' })`. With `keep: true` it is
  there on the next page and after a reload, too.
- `cycle.query` follows the state in its input, such as the text of a search.

### [1.4.0](docs/release-notes-v1.4.0.md) (2026-12-30)

- `cycle.navigator` opens another page from an event handler, and keeps filters and page
  numbers in the address.
- `cycle.action` can open a page after a success, such as the one of a new task.
- Addresses where nothing answers are reported.

### [1.3.0](docs/release-notes-v1.3.0.md) (2026-12-29)

- `cycle.query` and `cycle.action` call server functions by name and keep track of idle, busy,
  success and error.
- After an action, other components of the page load their data again.
- Coming back to a page shows what was typed, and new data.
- Security: a server that runs from its source no longer names its folder in pages.

### [1.2.0](docs/release-notes-v1.2.0.md) (2026-12-27)

- `data-lahg-scroll-to` shows the current item of a long list that scrolls.

### [1.1.0](docs/release-notes-v1.1.0.md) (2026-12-27)

- `CodeBlock` in `lahg_ui` shows source code with a button that copies it.
- `data-lahg-copy` makes any button copy text.

### [1.0.2](docs/release-notes-v1.0.2.md) (2026-12-27)

- Dialogs no longer report twice that they were closed.
- `lahg dev` uses the new browser runtime after an update.

### [1.0.1](docs/release-notes-v1.0.1.md) (2026-12-26)

- State behind hooks, constants and contexts works in the browser.
- What cannot work there is reported, and fails a build with `--strict`.

### [1.0.0](docs/release-notes-v1.0.0.md) (2026-12-26)

- The first stable version, with an SDK to download and
  [rules for what may change](docs/api.md#stability).

### [0.9.0](docs/release-notes-v0.9.0.md) (2026-12-26)

- The release candidate: a security review, corrections, and tests in Chrome, Firefox and WebKit.

### 0.1.0 to 0.8.0

- Development versions, no longer available: the compiler, state in the browser, the server,
  server functions and sessions, the `lahg` command, production builds, plugins and the official
  packages.

Each package also has a `CHANGELOG.md` with the details.

## Contributing and license

[CONTRIBUTING.md](CONTRIBUTING.md) says how to work on LAHG, and
[docs/architecture.md](docs/architecture.md) what is where. LAHG has the [MIT](LICENSE) license.
