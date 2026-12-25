# Changelog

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
