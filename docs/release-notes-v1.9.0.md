# LAHG v1.9.0

The last version before 2.0, which accepts applications in LAH and Dart only. This one has the
tool that prepares an application for it, and still runs everything old. An application needs
no changes to update.

## New

- **`lahg migrate`** renames `.jsx` files to `.lah`, writes `.html` pages as `.lah` pages, and
  changes the imports and the paths in Dart that name them. A page is changed only if the
  result is without errors. What is left to do by hand, such as replacing a script, is listed.
  `lahg migrate --check` only says what would happen. See
  [From v1.x to v2.0](migration-v2.0.md).
- **A page may return `<html>`**, itself or through a component, and decides on its attributes,
  those of `<body>` and the content of `<head>`. They follow state, so a button can change
  `data-theme` of the whole page. Before, every page in `.lah` was marked as English. See
  [the document](language.md#the-document).
- `Lahg.render()` without a path shows `index.lah` when there is no `index.html`.

## Size and speed

- The script of the browser has 76.1 KB instead of 80.0 KB, compressed.
- A page has the state of its components once. It had it twice, so pages that show much data
  are up to half as large.
- Compared with v1.8.0, on one computer with Windows and Chrome: components come to life in the
  browser about 17 % faster. Pages are rendered as fast.

## Deprecated

These go in 2.0, and `lahg analyze` warns of the first three:

- `.jsx` files, pages in `.html`, and scripts of an application. `onclick="…"` and
  `href="javascript:…"` are reported now, too.
- `HtmlDocument` of `lahg_compiler`, and `index.html` as the default for `entry` of `Lahg` and
  `LahgServer`. It will be `index.lah`.
- `islandDropsAttribute` of `lahg_render`; use `attributeText`.

## Updating

Install the new SDK, write `ref: v1.9.0` for all lahg packages in `pubspec.yaml` and run
`lahg sdk use`. The command and the packages have to be of the same minor version.

Two things can differ:

- A component that returned `<html>` ended up inside of `<body>`. Now it is the document.
- The element `#__lahg_hydration__` at the end of a page is gone, except in pages that are sent
  in parts. Its content was internal; `RenderResult.hydration` still has it.

`ClientPayload`, `planHydration` and what belongs to them are no longer part of `lahg_render`.
They were meant for tools, and may change in minor versions.

## Known limitations

- `lahg migrate` does not find names of files that Dart code puts together, such as
  `'$name.jsx'`. Scripts have to be replaced by hand.
- `<html>` has to be the outermost element of the page.

What [v1.8.0](release-notes-v1.8.0.md#known-limitations) says remains true.

This version was not tested on macOS or in Safari before its release. The
[release page](https://github.com/lahgframework/lahg/releases/tag/v1.9.0) says whether there
is an archive for macOS; without one, install from git there.
