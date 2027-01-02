# Changelog

## 2.5.0

- No changes since 2.4.0.

## 2.4.0

- No changes since 2.3.0.

## 2.3.0

- No changes since 2.2.0.

## 2.2.0

- No changes since 2.1.0.

## 2.1.0

- `browser.resize(390, 844)` gives the window a size, and `browser.prefer(dark: true,
  reducedMotion: true)` makes the page believe that the visitor prefers that. With
  `paper: true` it is as when it is printed.
- `browser.screenshot()` takes a picture of the whole page, and `browser.difference(a, b)` says
  how much of two is different.
- `browser.hydrationChanges()` does not report the size of the window any more, which the server
  could only guess. Every component that reads `cycle.window` was reported.

## 2.0.1

- No changes since 2.0.0.

## 2.0.0

- No changes since 1.9.0.

## 1.9.0

- No changes since 1.8.0.

## 1.8.0

- No changes since 1.7.0.

## 1.7.0

- With `LAHG_REQUIRE_BROWSER=1`, tests that need Chrome fail where there is none instead of
  being skipped.

## 1.6.0

- `Browser.hover` and `Browser.drag`, with the real mouse of the browser.

## 1.5.1

- No changes since 1.5.0.

## 1.5.0

- `Browser.click` waits while one page fades into the next with `@view-transition`. It failed,
  since nothing can be clicked until then.

## 1.4.0

- No changes since 1.3.0.

## 1.3.0

- No changes since 1.2.0.

## 1.2.0

- No changes since 1.1.0.

## 1.1.0

- No changes since 1.0.2.

## 1.0.2

- `buildClientRuntime` compiles the script once and not again for every test file, which took
  some seconds each.

## 1.0.1

- `renderComponent` and `renderFile` fail for the new warnings of the compiler, too.

## 1.0.0

- No changes since 0.9.0. The interfaces are stable from here on.

## 0.9.0

- `renderComponent` fails for components with lists or conditions that do not follow the
  state in the browser, as for every warning.

## 0.1.0

First version: `renderComponent`, `isAccessible`, `serveFiles`, `TestClient`,
`Browser`, `startPlugins` and `checkPluginLifecycle`.
