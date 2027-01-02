# From v1.x to v2.0

LAHG 2.0 accepts applications written in LAH and Dart, and nothing else. It takes away what
1.x warned of. An application for which `lahg analyze` of v1.9 has no warnings needs no
changes.

Prepare with v1.9, which has the tool for it and still runs everything old:

1. Update to v1.9.0 and run `lahg sdk use`.
2. Commit your work, so that you can see and undo what the tool does.
3. Run `lahg migrate --check` to see what would change, then `lahg migrate`.
4. Do by hand what it lists, until `lahg migrate --check` says there is nothing to do.
5. Run `lahg analyze` and your tests, and open the pages.
6. Update to v2.5.0: install its SDK, write `ref: v2.5.0` for all lahg packages in
   `pubspec.yaml` and run `lahg sdk use`.

`lahg migrate` is in v2.0 as well, but there you cannot compare with how the old pages looked.

## What goes, and what to do

| Gone in 2.0 | Instead | `lahg migrate` |
|---|---|---|
| `.jsx` files | the same file as `.lah` | renames them, and changes imports and paths in Dart |
| pages in `.html`, with or without `module="…"` | a `.lah` page | writes them anew, and changes paths in Dart |
| `404.html`, `500.html` | `404.lah`, `500.lah` | the same |
| `<script>` with code of your own, `onclick="…"`, `href="javascript:…"`, `.js` among the static files | [state](language.md#in-the-browser), [queries](language.md#queries), [actions](language.md#actions), [elements, keys and the window](language.md#elements-keys-and-the-window) | lists them |
| `HtmlDocument` and `rewriteHtmlAssets` of `lahg_compiler` | a `.lah` page | |
| `Lahg.render()` without a path showing `index.html` | it shows the `entry`, which is `index.lah` when you set none | |
| `islandDropsAttribute` of `lahg_render` | `attributeText` answers `null` | |

A `<script>` of another site, and one that holds data, are [still
possible](language.md#scripts-of-others).

## A script of your own

`lahg migrate` of v2.1 and later also says what a script does, line by line, and what does the
same in LAH. It cannot write it for you. Go through the script one behaviour at a time, and
move each into the component whose elements it is about:

| In a script | In LAH |
|---|---|
| `element.addEventListener('click', …)` | `onClick={…}` on the element, and so for [every event](language.md#events) |
| `window.addEventListener('scroll', …)` | `cycle.on('scroll', …)` |
| `new IntersectionObserver(…)` | [`onEnterView` and `onLeaveView`](language.md#events); `animation-timeline: view()` in CSS when something only moves |
| `setInterval`, `setTimeout` | [`cycle.every`, `cycle.after`](language.md#time) |
| `requestAnimationFrame` | state and a `transition` in CSS, or `cycle.every(40, …)` |
| `querySelector`, `classList`, `innerHTML` | [state](language.md#in-the-browser) that the markup shows; `cycle.element()` to measure, focus or scroll |
| `fetch` | [`cycle.query`](language.md#queries) to show something, [`cycle.action`](language.md#actions) to change something |
| `localStorage` | [`keep: true`](language.md#state-that-is-kept) for the tab; a cookie that a server function sets for longer, which the page can be sent with |
| `matchMedia` | `@media` in CSS, or [`cycle.window`](language.md#the-window) |
| `location`, `history` | [`cycle.navigator`](language.md#navigation) |

[electronic_shop](../examples/electronic_shop) is an application whose script of 329 lines went
that way.

## A page that was a skeleton

A page that returns `<html>` says itself what the document is like, since v1.9:

```html
<!DOCTYPE html>
<html lang="id">
<head><title>Shop</title></head>
<body class="app"><div module="app.jsx"></div></body>
</html>
```

becomes

```lahg
import App from './app.lah';

function Index() {
  return (
    <html lang="id">
      <head>
        <title>Shop</title>
      </head>
      <body className="app">
        <div><App /></div>
      </body>
    </html>
  );
}

export default Index;
```

See [the document](language.md#the-document) in the description of the language.

## What v2.0 does with what is left

It never fails silently:

- `lahg analyze`, `lahg dev` and `lahg build` report it as an error, LAHG2004, at the file or at
  the line that imports it.
- An `.html` page or a `.jsx` file in the folder of pages has no address. The server names it
  when it starts.
- Neither is ever sent as a file, as before.

## What to look at afterwards

- **Components in the folder of pages.** A `.jsx` file has no address, a `.lah` file in `views/`
  has one. So `views/card.jsx` becomes `views/_card.lah`: names that start with `_` are not
  pages. You may move it out of `views/` instead.
- **Addresses that end with `.html`.** `/about.html` was the page as well as `/about`; now only
  the second is there. `lahg migrate` lists links to it in the application. For links from
  elsewhere, add a route that redirects.
- **`entry`.** It says which page is at `/`. Before, that was always the one called `index`, and
  `entry` was only for `Lahg.render()`. If you set it to another page, that page is at `/` now
  and `index.lah` at `/index`.
- **Pages without a `lang`** get `lang="en"`. Write the language of the page into its `<html>`.
- **Props.** The function `data` of `LahgServer` is asked for pages in `.lah`, and was not for
  those in `.html`.
- **Pages that `lahg migrate` leaves alone.** It changes a page only if the result is without
  errors; for the others it says what is in the way. A script has to go first.
- **Dart code that puts file names together**, such as `'$name.jsx'`, is not found by the tool.
