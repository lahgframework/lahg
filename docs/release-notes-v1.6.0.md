# LAHG v1.6.0

Components can work with the page: elements, keys, events, time and the window. Handlers can
decide and do several things. An application still has LAH and Dart only, and the tools now
say where something else is.

## New

- **Handlers** may have `if`, an early `return`, `&&`, `? :`, constants, variables and
  functions of your own, and do several things one after the other. All of this was reported
  and did nothing before:

  ```jsx
  const submit = () => {
    const text = title.value.trim();
    if (!text) return problem.set('Write what there is to do');
    add.run({ title: text });
  };
  ```
- **`cycle.element()`** stands for an element. A handler moves the focus to it, scrolls,
  selects, shows a popover, puts it next to another element, or reads its size:

  ```jsx
  const field = cycle.element();
  return <><input ref={field} aria-label="Name" /><button onClick={() => field.focus()}>Write</button></>;
  ```
- **`cycle.on`** hears an event of the whole page:
  `cycle.on('keydown', open, { key: 'Mod+K' })`, or
  `cycle.on('click', close, { outside: panel })`.
- **`cycle.after` and `cycle.every`** do something once after a while, or again and again.
- **`cycle.window`** has the size, the scrolling, the network and what the visitor prefers.
  The page follows it like state.
- **Every event of the browser** can be handled: keys, pointers, dragging, pasting, scrolling,
  popovers, media.
- **Six components in `lahg_ui`**: `Menu`, `Tooltip`, `Toast`, `Tabs`, `Combobox` and
  `SortableList`. They work with mouse and keyboard.
- **LAHG2004** warns of what is neither LAH nor Dart: `.jsx` files, pages in `.html`, and
  scripts. The guide says [what to use instead](language.md#only-lah-and-dart), and
  [how scripts of others behave](language.md#scripts-of-others) where there is no other way.
- Lists have `toSpliced`.
- `Browser.hover` and `Browser.drag` in `lahg_testing`.
- The new package `lahg_dom` has what there is of elements, events and the window. An
  application does not need it in its `pubspec.yaml`.
- The editor completes all of this, and the extension for VS Code, 0.11.0, has snippets for
  it.

[Handlers](language.md#handlers) and
[elements, keys and the window](language.md#elements-keys-and-the-window) in the guide have
the rules and more examples.

## Corrected

- `onKeyDown`, `onFocus`, `onMouseEnter` and other events that the page did not listen to were
  written into it and never ran. They do now, and a name that is no event is reported.
- What a handler gives a function is read before that function changes state:
  `commit(title.value)` got an empty text when `commit` emptied the title first.
- A field that follows state and opened another page shows the state again when the visitor
  comes back.
- `lahg build` could fail on Windows with "Access is denied" while a virus scanner read the
  new files. It waits a moment.
- The editor could show the problems of a file as it was before, after two changes at the same
  moment.

## Deprecated

`.jsx` files, pages and skeletons in `.html`, and scripts of an application end with 2.0.
They work until then, with a warning.

## Updating

Install the new SDK, write `ref: v1.6.0` for all lahg packages in `pubspec.yaml` and run
`lahg sdk use`. The command and the packages have to be of the same minor version.

Two things can differ for an application that worked with 1.5:

- `lahg analyze --strict` and `lahg build --strict` fail for the new warning LAHG2004.
- Handlers that did nothing before run now: those that were reported and left out, and those
  of events that no page listened to, such as `onKeyDown`.

## Known limitations

- Loops and `try` cannot run in a handler.
- A component that reads `cycle.window` is an island of its own and cannot change the state
  of the one around it. Read it in the page and pass the value on.
- The server does not know the window. It sends the page for 1280 × 800 and light colors, and
  the script corrects what differs.
- `Menu`, `Combobox` and `Tooltip` need a browser with `popover`: Chrome 114, Firefox 125,
  Safari 17 or newer.

What [v1.5.0](release-notes-v1.5.0.md#known-limitations) says remains true. Above all, what is
kept stays in the tab after signing out: keep nothing that only one person may read.

This version was not tested on macOS or in Safari before its release. The
[release page](https://github.com/lahgframework/lahg/releases/tag/v1.6.0) says whether there
is an archive for macOS; without one, install from git there.
