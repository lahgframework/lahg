# LAHG

LAHG is an independent fullstack web framework for Dart. Pages and components are written in
`.lah` files, a language like JSX. The server renders them to HTML, and the browser only gets a
script where something is interactive. Server functions, sessions, databases, forms, tests and the
`lahg` command come with it. It needs no Node.js and no other frontend framework.

**[Website and documentation](https://lahgframework.github.io/lahg/)** (in Indonesian) ·
[Getting started](docs/getting-started.md) ·
[Guides in English](docs) ·
[Examples](examples) ·
[Download](https://github.com/lahgframework/lahg/releases/latest)

## Changelog

What each version brought. Its number leads to the release notes.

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
