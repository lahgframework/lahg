# LAHG v2.3.0

The editor explains what you are looking at, and knows your application: the server functions and
pages it can propose come from your own Dart code and `views/`.

## New

- **Explanations.** Put the mouse on a component, and the editor shows what it takes, what it needs,
  what its props may be, and the comment above it. Suggestions say the same. That works for
  `lahg_ui`, for your own components, and also for props, functions, `cycle` and hooks. See
  [Explanations](../packages/lahg_language_server/README.md#explanations).
- **Server functions are proposed** in `cycle.query('')`, `cycle.action('')`, `reload` and `rpc('')`,
  with what each of them takes.
- **Pages are proposed** in `cycle.navigator.to('')`, `open`, `href` and `action`: those in `views/`,
  and the addresses your Dart code registers.
- **"Go to definition"** leads from such a name to the Dart code of the function, or to the page.
- **Misspelled names are reported** in the editor, `lahg analyze` and `lahg build`: LAHG2007 for a
  server function, LAHG2008 for an address, as in `there is no server function "tasks.lst"`, with
  the name that was probably meant.

The Dart code is read and not run. What is proposed and reported, and what is not, is described in
[Server functions and pages](../packages/lahg_language_server/README.md#server-functions-and-pages).

## Size and speed

Pages are compiled, rendered and served by the code of v2.2.0: only the version and the codes of the
new warnings differ. How fast pages are rendered was not measured again.

## Updating

Install the new SDK, write `ref: v2.3.0` for all lahg packages in `pubspec.yaml` and run
`lahg sdk use`. The command and the packages have to be of the same minor version. The editor uses
the installed command, so restart it afterwards. The extension for VS Code stays the same. From
v1.x, follow [From v1.x to v2.0](migration-v2.0.md) first.

One thing can differ: `lahg analyze` and `lahg build` may warn of LAHG2007 or LAHG2008 where they said
nothing. With `--strict`, a warning is a failure. Write the name as the Dart code has it.

## Known limitations

- A name that is like no other is not reported by the editor and `lahg analyze`, since it may come
  from a package. The server still logs a warning for it.
- Names of `lahg_*` packages, and names that are worked out while the server runs, are not proposed.
  One function with such a name in your code turns LAHG2007 off.
- Changes in a Dart file count once it is saved and a `.lah` file is changed or saved after it.
- Misspelled attributes and props, such as `<a hreff="/">`, are not reported.
- The editor does not know what comes from the server: after `tasks.data.` it proposes nothing.

There is no archive for macOS, and this version was not tested on macOS or in Safari. Install
v2.3.0 from git there.

What [v2.1.0](release-notes-v2.1.0.md#known-limitations) says remains true.
