# Changelog

## Unreleased

- **`lahg build` writes imported stylesheets of 4 KB or more to files**, `styles/` in the output, which
  pages link after the first one. With `assetHashing: false` they stay in the pages.

## 2.4.0

- No changes since 2.3.0.

## 2.3.0

- `lahg analyze` and `lahg build` warn of server functions and addresses that are misspelled, LAHG2007
  and LAHG2008.

## 2.2.0

- `lahg analyze` and `lahg build` warn of LAHG2006: an element or a component goes without something
  it needs. With `--strict` they fail for it.

## 2.1.0

- `lahg migrate` says what a script of the application does, line by line, and what does the same
  in LAH.

## 2.0.1

- No changes since 2.0.0.

## 2.0.0

- `lahg create` begins with `views/home.lah` as the page at `/`, no longer `views/index.lah`.
- New option `lahg create --entry <name>` gives that page another name.
- **Breaking:** `lahg analyze`, `lahg dev` and `lahg build` fail for `.jsx` files, `.html` pages
  and scripts of the application (LAHG2004). `lahg migrate` turns the first two into `.lah`.
- `lahg format` formats `.lah` files only.

## 1.9.0

- `lahg migrate` turns `.jsx` files and `.html` pages into `.lah` files, with the imports and
  the paths in Dart that name them, and lists what is left to do for LAHG 2.0. `--check` only
  lists.

## 1.8.0

- No changes since 1.7.0.

## 1.7.0

- No changes since 1.6.0.

## 1.6.0

- `lahg analyze`, `lahg dev` and `lahg build` warn of code that is neither LAH nor Dart, as
  LAHG2004, also of scripts among the static files. With `--strict` that fails.
- `lahg build` waits a moment when Windows does not let the build be put in place, as while
  a virus scanner reads it. It failed.

## 1.5.1

- No changes since 1.5.0.

## 1.5.0

- No changes since 1.4.0.

## 1.4.0

- New applications of the template `fullstack` use `cycle.state` and `cycle.action` in place
  of `useState` and `rpc()`.

## 1.3.0

- No changes since 1.2.0.

## 1.2.0

- No changes since 1.1.0.

## 1.1.0

- No changes since 1.0.2.

## 1.0.2

- After an update, `lahg dev` compiles the browser runtime and its own client again. It kept
  those of the version before when both came from an SDK. `lahg build` was not affected.
- `lahg doctor` no longer says that `pubspec.yaml` changed when the clock was set back a
  little, as happens in virtual machines and containers.
- New projects take the packages from `github.com/lahgframework/lahg`.

## 1.0.1

- `lahg analyze` and `lahg build` report what does nothing in the browser, as LAHG2001 with
  its place. With `--strict` that fails. Pages are tried without their data for this, so
  what only shows up with data is still reported by `lahg dev` and by tests alone.
- `lahg dev`, `build` and `doctor` compare the release that `pubspec.yaml` names with the
  installed one. A project for another minor version passed as long as an SDK took its place.
  `lahg sdk use` says so, too.
- `lahg dev` and `build` warn about different patch versions, as `doctor` did.
- `lahg --version` names the Dart SDK that is installed, not the one the program was
  compiled with.

## 1.0.0

- `lahg sdk info`, `verify` and `use`, for the SDK: the command, all packages and the
  documentation in one archive. `lahg create` of an SDK writes projects that take their
  packages from it.
- `lahg dev`, `build` and `doctor` stop when the lahg packages of a project have different
  minor versions, or not that of the command. Such a mix failed later, with errors of the
  Dart compiler.
- New projects keep `pubspec_overrides.yaml` out of version control.

## 0.9.0

- The terminal of `lahg dev` shows warnings for lists and conditions that do not follow the
  state in the browser.

## 0.8.0

- `plugins` in the `lahg` section: compiler and build plugins of the application take
  part in `build`, `dev` and `analyze`. What they made of the modules is part of the
  build; a build machine needs no database or secret for it.
- Handlers the browser cannot run are warnings in the terminal of `lahg dev`.

## 0.7.0

- `lahg build` leaves out modules no page uses, minifies stylesheets, gives
  static files addresses with a digest, and splits the browser runtime where
  that saves a page something. New settings: `minify`, `treeShaking`,
  `codeSplitting`, `assetHashing`, `compilationCache`, `sourceMaps`.
- Compiled programs are kept and reused: `--no-cache`, `--clear-cache`.
- `--report <file>` writes sizes, addresses and durations as JSON.
- The output is verified before it replaces the previous build, and two builds
  at the same time do not disturb each other.
- Warnings for files that modules load but the project does not have. With
  `--strict` they fail the build.
- `assets.json` and, sometimes, `islands.js` are new in the output.

## 0.6.0

First version: `lahg create`, `dev`, `build`, `start`, `test`, `analyze`,
`format`, `doctor` and `language-server`.
