# LAHG v0.9.0

A release candidate: no new areas, but the existing ones examined, corrected and tested.
What you have to know when updating is in the [migration guide](migration-v0.9.md); each
package has a changelog.

## Security

Three ways for data to become part of a page were found and closed. If you show data of
visitors, update.

- **Names of attributes** in `<div {...values}>` were written as they were. A name with a
  space or `>` in it could start a script.
- **Values in `` css`…` ``** could end the `<style>` element and start a script.
- **`javascript:` addresses** that come from data ran when somebody followed the link.

Besides, errors inside of a page no longer reach the visitor in one case where they did
(`cycle.query`), and pages with endless recursion or absurd list indexes give an error
instead of taking the server down. Each has a regression test in
`packages/lahg_compiler/test/security_test.dart`. Sessions, tokens against forged
requests, accounts, static files and the HTTP server were reviewed and attacked in tests,
without a finding that needed a change there. No dependency has a known vulnerability
(OSV, December 2026).

## Correctness

- **The browser shows what the server would.** Lists inside of conditions, conditions
  inside of rows, rows of several elements, `||` and `??` around markup, `children`, and
  callbacks with a body or a pattern now follow the state. Many of these did nothing, or
  showed the wrong row, silently. What still cannot follow is reported.
- **One definition of the language.** Server and browser had two, which disagreed in more
  than a third of the compared cases. Now both use the same, close to JavaScript, and
  [the differences](language.md#differences-from-javascript) are written down.
- `({ a, b }) => …` works, and so do `?.` in handlers and `style` that depends on state.

## Reliability

- Parts of a page that come and go no longer stay in the memory of the browser.
- Aborted uploads are one line in the log.
- The browser runtime is replaced in one step while others may be reading it.
- Parsing long texts takes time in proportion to their length.

## Browsers

The browser runtime and a production build of a complete application are tested in Chrome,
Firefox and WebKit, the engine of Safari.

## Performance

Compared with v0.8.0 on one computer (Windows, 12 threads), in alternation:

| | v0.8.0 | v0.9.0 |
|---|---|---|
| append to a list of 1,024 rows, in Chrome | 221 ms | 18 ms |
| remove 1,025 rows | 78 ms | 11 ms |
| change what all 1,025 rows show | 32 ms | 27 ms |
| 50 islands coming to life | 21.9 ms | 21.8 ms |
| browser runtime, compressed | 56.7 KiB | 60.2 KiB |
| memory of a page with 50 islands | 9.1 MiB | 9.5 MiB |

Rendering, compiling and requests per second are as before, within what the measurements
vary by (6 % for rendering and compiling, 12 % for HTTP). The runtime grew by 6 % for what
it does correctly now.

## Interfaces

Every exported name is recorded and documented, and a test fails when one changes.
[What is stable](api.md#stability), how something is deprecated and what a version number
means is written down. All packages have one version now. One function is deprecated:
`islandDropsAttribute`.

## For those who work on LAHG

`dart run tools/check_release.dart` checks everything a release needs, locally and in CI,
and names what it could not check. See [CONTRIBUTING.md](../CONTRIBUTING.md).

## Known limitations

- `filter` and other methods that take a function, and functions of your own, are evaluated
  on the server only; a condition in the row does the job of `filter`.
- An `if` or early `return` of a component is decided on the server, once.
- A component with state inside of a list starts, in new rows, with the state the first row
  was sent with.
- `lahg analyze` does not render pages, so it cannot see what only a render shows, such as
  handlers the browser cannot run.
- Safari refuses the session cookie on `http://localhost`:
  [set `SESSION_SECURE=false`](troubleshooting.md#sessions-and-forms) for development.
- Tests with `openBrowser` of `lahg_testing` use Chrome only.
- Limits for requests and logins count per process.
- Without a proxy in front, slow clients can hold connections for up to twice the idle
  timeout.
- The packages are not on pub.dev, and there is no license file yet.
