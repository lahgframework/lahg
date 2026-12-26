# Changelog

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
