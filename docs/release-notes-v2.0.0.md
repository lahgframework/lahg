# LAHG v2.0.0

An application is written in two languages: LAH for components and their state, Dart for the
server. This version takes away everything else that 1.x still accepted with a warning. An
application for which `lahg analyze` of v1.9 has no warnings, and which does not set `entry`,
needs no changes in its code.

## New

- **The page at `/` can have any name.** `entry` of `Lahg` and `LahgServer` says which one it is,
  such as `entry: 'home.lah'`. Before, it was always the one called `index`. The server says so
  when the page is not there.
- **`lahg create --entry dashboard`** begins a project with `views/dashboard.lah`. Without
  `--entry` the page is `views/home.lah`; new projects have no `index.lah`.

## Removed

- **`.jsx` files.** Components are `.lah` files; the syntax is the same.
- **Pages and skeletons in `.html`**, also `404.html` and `500.html`. A `.lah` page may return
  [`<html>`](language.md#the-document) where it matters what the document is like.
- **Scripts of an application**: `<script>` with code, `onclick="…"`, `href="javascript:…"`
  and `.js` among the static files. [Only LAH and Dart](language.md#only-lah-and-dart) says
  what to use instead.
- `HtmlDocument`, `rewriteHtmlAssets` and `Scope.given` of `lahg_compiler`, and
  `islandDropsAttribute` of `lahg_render`.

CSS stays, in files and as objects. A `<script>` of another site stays a warning, and one that
holds data is fine. The address of a script may be put together now, as in
``src={`https://maps.example/js?key=${key}`}``: how it begins says whose it is.

## Changed

- `entry` is `index.lah` unless you set it; it was `index.html`. When you set another page,
  `index.lah` is a page as any other, at `/index`.
- What is left of the above in an application is an error, LAHG2004, in `lahg analyze`,
  `lahg dev`, `lahg build` and the editor, with the place of the import. The server names the
  files in the folder of pages that it does not serve.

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
