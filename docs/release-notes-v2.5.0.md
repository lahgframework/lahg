# LAHG v2.5.0

Pages weigh less: styles are sent once, and no longer with every page. Applications need no changes.

## New

- **Pages after the first one link their styles.** `lahg build` writes imported stylesheets of 4 KB or
  more to files that browsers keep. The first page somebody opens still contains its styles, so it is
  shown as early as before, and the browser fetches the files when it has nothing else to do. Pages that
  links and forms of the site lead to only link them. See [Styles](deployment.md#styles).
- **`export { a, b as c } from './b.lah'`** exports names of another module. `default` stands for its
  default export: `export { default as Card } from './card.lah'`. `import { default as Card }` works,
  too. The editor reports names that the other module does not have, and completes them.
- **A benchmark of page weight**, for those who work on LAHG: `benchmark weight` builds the example shop
  and measures what five pages weigh, and when Chrome shows them on a slow connection.

## Size and speed

The shop in `examples/electronic_shop`, built by `lahg build` and compressed, on a connection with
1.6 Mbit/s and 150 ms until an answer starts:

| | v2.4.0 | v2.5.0 |
|---|---|---|
| the first page | 21.0 KB | 21.1 KB |
| five pages with their styles | 86.3 KB | 58.5 KB |
| the first page is shown after | 292 ms | 292 ms |
| the next page is shown after | 284 ms | 229 ms |

The server answers as many requests per second as before, and about 10 % more for pages that link their
styles.

Somebody who looks at one page only loads 10 KB of styles for a second one that never comes, after the
page is complete. An application with little CSS gains little: what is smaller than 4 KB stays in the
pages.

The script of the browser has 77.2 KB, as before.

## Updating

Install the new SDK, write `ref: v2.5.0` for all lahg packages in `pubspec.yaml` and run
`lahg sdk use`. The command and the packages have to be of the same minor version. The editor uses
the installed command, so restart it afterwards. The extension for VS Code stays the same. From
v1.x, follow [From v1.x to v2.0](migration-v2.0.md) first.

Two things can differ:

- A Content-Security-Policy that a proxy adds has to allow `style-src 'self'`, as `hydrationSafeCsp`
  does. One that the application sets is known to the server, which then leaves styles in the pages.
- Tests that look for CSS rules in a page find them as long as they do not send
  `Sec-Fetch-Site: same-origin`, which only browsers do.

## Known limitations

- Styles stay in the pages with `assetHashing: false`, in pages with `CachePolicy.public`, and for
  stylesheets with `@import`, `@charset`, `@namespace`, `image-set` or an address relative to the page.
- Safari does not fetch the files ahead. There, the second page loads them.
- `export * from './b.lah'` is not supported. `route` and `routes` have to be written in the page
  that they are for.

There is no archive for macOS, and this version was not tested on macOS. The styles were checked in
WebKit, the engine of Safari. Install v2.5.0 from git there.

What [v2.4.0](release-notes-v2.4.0.md#known-limitations) says remains true, except that
`export { a } from './b.lah'` works now.
