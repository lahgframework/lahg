# LAHG v2.0.1

Two corrections. Nothing has to change in an application.

## Corrected

- **A page with state did nothing in some layouts.** When a layout had state of its own and
  returned `<html>`, and the page had state too, the page was shown but did not react to
  anything. Every page and component works in such a layout now, and the attributes of `<html>`
  and `<body>` follow their state.
- **`cycle.window` was late in handlers.** In `cycle.on('scroll', …)`, `cycle.window.scrollY` was
  where the page had been before. The same was true for `isVisible` in `visibilitychange`, and
  for a click right after scrolling. Handlers and timers see the values of the moment they run.

[The document](language.md#the-document) and [The window](language.md#the-window) in the guide
have the rules.

## Updating

Install the new SDK, write `ref: v2.0.1` for all lahg packages in `pubspec.yaml` and run
`lahg sdk use`. From v1.x, follow [From v1.x to v2.0](migration-v2.0.md) first.

## Known limitations

There is no archive for macOS, and this version was not tested on macOS or in Safari. Install
v2.0.1 from git there.

What [v2.0.0](release-notes-v2.0.0.md#known-limitations) says remains true.
