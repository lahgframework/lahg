# LAHG v1.1.0

A component for source code, and buttons that copy text. Nothing has to change in an
application.

## New

- **`CodeBlock`** in `lahg_ui` shows source code with a title or its language, and a button
  that copies it:

  ```jsx
  import CodeBlock from 'package:lahg_ui/composites/code-block.lah';

  function Page() {
    return <main><CodeBlock title="Terminal">{'dart pub get'}</CodeBlock></main>;
  }
  export default Page;
  ```

  It does not color code. What was colored on the server goes inside. All its texts can be
  replaced; the [README](../packages/lahg_ui/README.md#composites) lists its props.
- **`data-lahg-copy="pre"`** makes any button copy the text of the nearest `pre`, or of
  another element. It also works in HTML that does not come from a component. The
  [README of lahg_render](../packages/lahg_render/README.md#copying-text) has the details.
- **`--lahg-font-mono`**, the font of code, is a new token of `lahg_ui`.

## Updating

Install the new SDK, write `ref: v1.1.0` for all lahg packages in `pubspec.yaml` and run
`lahg sdk use`. The command and the packages have to be of the same minor version: `lahg` 1.0
refuses a project with packages of 1.1, and the other way round.

## Known limitations

Browsers copy on `https:` and `localhost` only. Elsewhere the button selects the text and
says so. Without JavaScript `CodeBlock` has no button.

This version was not tested on macOS or in Safari before its release. The
[release page](https://github.com/lahgframework/lahg/releases/tag/v1.1.0) says whether there
is an archive for macOS; without one, install from git there.

What [v1.0.1](release-notes-v1.0.1.md#known-limitations) says about the browser and the time
rendering takes remains true.
