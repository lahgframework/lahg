# LAHG v2.2.0

The editor helps you write, and says what is missing. Pick an element or a component, and its
required attributes are there to fill in, with the import if the file does not have it yet.

## New

- **Tags come with what they need.** Picking `img` writes `<img src="" alt="" />`, and
  `ConfirmDialog` writes `open`, `title`, `onConfirm` and `onCancel`. Tab goes from one to the next.
  In the list of attributes, what is missing comes first.
- **Components are imported when you pick them.** The editor proposes the components of your
  application and of the packages in `dependencies`, `lahg_ui` among them, and adds the import or
  extends the one that is there.
- **LAHG2006 warns of what is missing**, in the editor, `lahg analyze` and `lahg build`: an `<img>`
  without `src` or `alt`, or a component without a prop it asks for, as in `<Menu> needs "label"`.
- **Completion knows where you are.** It proposes what an attribute may be (`type="email"`,
  `variant="outline"`), classes of your stylesheets, ids, the properties of `style={{ }}`, the tag to
  close, files of packages, and after a dot what state, queries, actions, elements and events have.
- **Your components can say what they need**, with `required`, `expected`, `named` and `oneOf` of
  `package:lahg_ui/utilities/check.lah`. See [Components](components.md#writing-a-reusable-component).

What the editor can do is described in
[lahg_language_server](../packages/lahg_language_server/README.md#completion).

## Fixed

- Inside of quotes, comments and the text between tags, the editor proposed names such as `useState`
  and `NaN`. It also proposed `rest` as a prop of a component that has `{...rest}`.
- Components of `lahg_ui` say by their own name what is missing: `FormField: label is missing`
  instead of `Field: label is missing`.

## Size and speed

Pages are compiled, rendered and served by the code of v2.1.0: only the version and the code of the
new warning differ. The script of the browser has 76.5 KB, compressed, as before. How fast pages
are rendered was not measured again.

## Updating

Install the new SDK, write `ref: v2.2.0` for all lahg packages in `pubspec.yaml` and run
`lahg sdk use`. The command and the packages have to be of the same minor version. The editor uses
the installed command, so restart it afterwards. The extension for VS Code stays the same. From
v1.x, follow [From v1.x to v2.0](migration-v2.0.md) first.

One thing can differ: `lahg analyze` and `lahg build` may warn of LAHG2006 where they said nothing.
With `--strict`, a warning is a failure. Give the element what it needs; a picture that says nothing
new gets `alt=""`.

## Known limitations

- The editor does not know what comes from the server: after `tasks.data.` it proposes nothing. It
  does not know the names of server functions and routes either.
- Misspelled attributes and props, such as `<a hreff="/">`, are not reported.
- Classes of a component that imports no stylesheet are proposed from all stylesheets of the
  application.

There is no archive for macOS, and this version was not tested on macOS or in Safari. Install
v2.2.0 from git there.

What [v2.1.0](release-notes-v2.1.0.md#known-limitations) says remains true.
