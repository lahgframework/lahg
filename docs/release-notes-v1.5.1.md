# LAHG v1.5.1

Corrections for state with `keep: true`. Nothing has to change in an application.

## Corrected

- **An old draft hid newer data.** When a kept value was saved without `reset`, the browser
  went on storing it. Later pages showed it in place of what the server said by then. A value
  that a page is sent with as its first value is no draft any more now, and is not stored any
  longer. A draft that differs from the page is still there.
- **`reset` left a kept list or object as it was** when the visitor left the page while the
  action was running and came back before it was done. A text was reset.

[State that is kept](language.md#state-that-is-kept) in the guide has the rules.

## Updating

Install the new SDK, write `ref: v1.5.1` for all lahg packages in `pubspec.yaml` and run
`lahg sdk use`.

## Known limitations

There is no archive for macOS, and this version was not tested on macOS or in Safari. Install
v1.5.1 from git there.

What [v1.5.0](release-notes-v1.5.0.md#known-limitations) says remains true. Above all, what is
kept stays in the tab after signing out: keep nothing that only one person may read.
