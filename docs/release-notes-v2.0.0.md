# LAHG v2.0.0

An application is written in two languages: LAH for components and their state, Dart for the
server. LAHG 2.0 takes away the rest, which 1.x still accepted with a warning, and lets you
name the first page of your application.

**Do you have to change something?** Not if `lahg analyze` of v1.9 has no warnings and your
application does not set `entry`. Otherwise see [Updating](#updating).

## New

- **A new project begins with `home`.** `lahg create shop` makes `views/home.lah`, the page at
  `/`. There is no `index.lah` any more.
- **You choose the name.** `lahg create shop --entry dashboard` makes `views/dashboard.lah`
  instead. To change it later, rename the file and `entry` in `lib/app.dart`.
- **`entry` says which page is at `/`**, in `Lahg` and `LahgServer`. Before, it was always the one
  called `index`. When there is no such page, the server says so as it starts.
- **The address of a script of another site may be put together**, as in
  ``src={`https://maps.example/js?key=${key}`}``. How it begins says whose it is.
- **A page called `Big.LAH` has the address `/Big`** on Linux as well, as on Windows.

## Removed (breaking)

| Gone | Instead |
|---|---|
| `.jsx` files | the same file as `.lah`; the syntax is the same |
| pages in `.html`, also `404.html` and `500.html` | a `.lah` page, which may return [`<html>`](language.md#the-document) |
| scripts of an application: `<script>` with code, `onclick="…"`, `href="javascript:…"`, `.js` among the static files | [state, queries, actions and elements](language.md#only-lah-and-dart) of LAH |
| `HtmlDocument` and `rewriteHtmlAssets` of `lahg_compiler` | a `.lah` page |
| `Scope.given` of `lahg_compiler` | nothing; it was deprecated |
| `islandDropsAttribute` of `lahg_render` | `attributeText`, which answers `null` |

What stays: CSS in files and as objects, a `<script>` that holds data, and one of another site,
with a warning.

## Changed (breaking)

- **What is gone is an error now**, LAHG2004, in `lahg analyze`, `lahg dev`, `lahg build` and the
  editor, with the file and the line. The server names the files among the pages that it does
  not serve.
- **An application that does not set `entry`** has `index.lah` at `/`, as before. The default of
  `entry` was `index.html`.
- **An application that sets `entry`** has that page at `/` now, and `index.lah` at `/index`.
  Before, `entry` was only for `Lahg.render()`.

## Updating

[From v1.x to v2.0](migration-v2.0.md) has the steps. In short: update to
[v1.9.0](release-notes-v1.9.0.md) and run `lahg migrate` there, do what it lists, and compare
the pages. Then install the new SDK, write `ref: v2.0.0` for all lahg packages in
`pubspec.yaml` and run `lahg sdk use`. The command and the packages have to be of the same
minor version.

Nothing is deprecated in 2.0. [The policy](api.md) stays: what is stable goes only with the next
major version, after a deprecation.

## Known limitations

What [v1.9.0](release-notes-v1.9.0.md#known-limitations) says remains true.

This version was not tested on macOS or in Safari before its release. The
[release page](https://github.com/lahgframework/lahg/releases/tag/v2.0.0) says whether there
is an archive for macOS; without one, install from git there.
