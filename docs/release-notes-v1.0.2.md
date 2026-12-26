# LAHG v1.0.2

Corrections. Nothing has to change in an application.

## Corrected

- **Dialogs.** A dialog that the state closed, opened and closed again at once reported that
  the visitor had closed it. A `ConfirmDialog` then called `onCancel` once too often.
- **`lahg dev` after an update.** With an SDK it kept the browser runtime of the version
  before, so corrections like the one above were missing during development. `lahg build` was
  not affected.
- **`lahg doctor`** said that `pubspec.yaml` had changed when the clock was set back a
  little, as happens in virtual machines and containers.
- **Tests.** `buildClientRuntime` compiled its script for every test file, some seconds each.
  Now it does so once.

## The repository has moved

It is public now, at <https://github.com/lahgframework/lahg>. GitHub forwards the old address,
`fajarbesari/lahg`, for now. Better write the new one, for all lahg packages in
`pubspec.yaml` at the same time: Dart takes two addresses for two different sources.

## Updating

Install the new SDK, write `ref: v1.0.2` and the new address in `pubspec.yaml` and run
`lahg sdk use`.

## Known limitations

This version was not tested on macOS or in Safari before its release. The
[release page](https://github.com/lahgframework/lahg/releases/tag/v1.0.2) says whether there
is an archive for macOS by now; without one, install from git there.

What [v1.0.1](release-notes-v1.0.1.md#known-limitations) says about the browser and the time
rendering takes remains true.
