# LAHG v1.2.0

Long lists show their current item by themselves. Nothing has to change in an application.

## New

- **`data-lahg-scroll-to="[aria-current]"`** on an element that scrolls, such as a menu,
  shows the first item in it that matches the CSS selector:

  ```html
  <nav style="max-height: 20rem; overflow-y: auto" data-lahg-scroll-to="[aria-current]">
    <a href="/a">A</a>
    <a href="/b" aria-current="page">B</a>
  </nav>
  ```

  The item is in the middle, as far as that is possible. It happens once, when the page loads
  or when a swap brings the element; afterwards the visitor scrolls. The page itself does not
  move. The [README of lahg_render](../packages/lahg_render/README.md#showing-an-item-of-a-long-list)
  has the details.

## Updating

Install the new SDK, write `ref: v1.2.0` for all lahg packages in `pubspec.yaml` and run
`lahg sdk use`. The command and the packages have to be of the same minor version: `lahg` 1.1
refuses a project with packages of 1.2, and the other way round.

## Known limitations

`data-lahg-scroll-to` does nothing without JavaScript: the list then begins at its top.

This version was not tested on macOS or in Safari before its release. The
[release page](https://github.com/lahgframework/lahg/releases/tag/v1.2.0) says whether there
is an archive for macOS; without one, install from git there.

What [v1.0.1](release-notes-v1.0.1.md#known-limitations) says about the browser and the time
rendering takes remains true.
