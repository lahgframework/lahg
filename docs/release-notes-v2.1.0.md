# LAHG v2.1.0

What moves on a page no longer needs code of your own, and mistakes that went unnoticed are
reported. They were found by moving a real shop to LAHG 2.0.

## New

- **`onEnterView` and `onLeaveView`** on any element run when a part of it comes into view, and
  when none of it is in view any more. See [Events](language.md#events).
- **Components that move** in `lahg_ui`: `Counter` counts up when it is seen, `Countdown` shows
  the time that is left, `Carousel` shows one of several slides, `Parallax` lags behind while
  the page scrolls, and `Reveal` lets its content come in. Apart from the `Countdown`, they hold
  still for visitors who prefer less motion. The
  [guide of lahg_ui](../packages/lahg_ui/README.md) has an example.
- **`lahg migrate` explains scripts.** For a script of the application it names the lines, what
  they do, and what does the same in LAH. See
  [A script of your own](migration-v2.0.md#a-script-of-your-own).
- **The browser of `lahg_testing`** can have the size of a phone, prefer dark colours, less
  motion or paper, take pictures, and say how much of two is different. See
  [Testing](testing.md).

## Fixed

- **Error pages had no data.** `404.lah` and `500.lah` get what `data:` returns, as other pages
  do. A layout with a menu or a cart shows it there too.
- **`ApiException.notFound()` in `data:`** shows `404.lah` to a browser. It showed JSON.
- **A style with another one in it follows the state.** With
  `style={{ ...look, left: x.value }}`, the browser did not change anything, and nobody said so.
- `browser.hydrationChanges()` reported every component that reads `cycle.window`.

## Size and speed

The script of the browser has 76.5 KB instead of the 76.3 KB of v2.0.1, compressed. How fast pages
are rendered was not measured again.

## Updating

Install the new SDK, write `ref: v2.1.0` for all lahg packages in `pubspec.yaml` and run
`lahg sdk use`. The command and the packages have to be of the same minor version. From v1.x,
follow [From v1.x to v2.0](migration-v2.0.md) first.

Three things can differ:

- `data:` is also called for `views/404.lah` and `views/500.lah`. When it fails for them, they
  are shown without data.
- `lahg analyze` warns of `defaultValue` and `defaultChecked` (LAHG2005), which no browser
  knows. Write `value` and `checked`. With `--strict`, a warning is a failure.
- Clients that ask for JSON get JSON from `ApiException.notFound()` in `data:`, as before. A
  browser gets the page, with the same status 404.

## Known limitations

- A `Reveal` inside an element with `overflow: hidden` waits for that element to be scrolled.
  Write `overflow: clip` there. Browsers that do not know `animation-timeline` show what is
  inside at once.
- `cycle.on` does not take `enterview` and `leaveview`: they are about one element, and are
  written on it.

There is no archive for macOS, and this version was not tested on macOS or in Safari. Install
v2.1.0 from git there.

What [v2.0.0](release-notes-v2.0.0.md#known-limitations) says remains true.
