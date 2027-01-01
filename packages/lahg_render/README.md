# lahg_render

The **browser render runtime** for [lahg](../../) — the half of the
framework that runs **in the browser**, turning the HTML, CSS and
`data-lahg-*` instructions [`lahg_compiler`](../lahg_compiler) emits into a
visual, interactive page. Written **100% in Dart** (`package:web` +
`dart:js_interop`) and compiled to JS by the Dart SDK. There is no
hand-written JavaScript in the framework: sources are Dart, `build/lahg.js`
is a build artifact, exactly like Sass → CSS.

The full pipeline: `lahg_compiler` (source → target) → `lahg_server`
(serves target + strategies) → **this package** (target → pixels).

```bash
dart run build.dart            # build build/lahg.js (skips when fresh)
dart run build.dart --force    # always rebuild
dart analyze .
dart run test/test.dart
```

## What it does

`lahg_server` serves the compiled artifact at `/_lahg/runtime.js` and injects

```html
<script defer src="/_lahg/runtime.js"></script>
```

into any rendered document containing a `data-lahg-` marker. Pages without
markers — the majority — never load it.

Once loaded, the runtime turns declarative attributes into fetch-and-swap
interactions:

| Attribute | Meaning |
| --- | --- |
| `data-lahg-get="url"` | GET `url` and swap the response in |
| `data-lahg-post="url"` | POST (form body serialized as `x-www-form-urlencoded`) |
| `data-lahg-put="url"` / `data-lahg-patch="url"` / `data-lahg-delete="url"` | other methods, same machinery |
| `data-lahg-target="#sel"` | element receiving the swap (default: the element itself) |
| `data-lahg-swap="outerHTML"` | `outerHTML` (default), `innerHTML` or `beforeend` |
| `data-lahg-on="click"` | trigger event (default: `click`, `submit` for forms) |
| `data-lahg-confirm="Yakin?"` | `window.confirm` before sending |
| `data-lahg-loading="cls"` | class added to the target while in flight |

The pipeline:

1. click/submit/change is delegated from `document`,
2. the nearest ancestor carrying a `data-lahg-*` method decides the URL,
   method, target and swap mode,
3. the request goes out with the `X-Lahg: 1` header; a `303` from the server
   is followed **inside the runtime**,
4. the final document is parsed with `DOMParser` and only the target node is
   replaced — routing and rendering on the server stay untouched,
5. swaps are serialized (one at a time), so concurrent clicks cannot
   interleave.

**Progressive enhancement**: everything above is optional. Without JavaScript
the same markup posts normally and the server answers with a full-page
redirect (Post/Redirect/Get) — one set of handlers, both modes.

### Copying text

```html
<div>
  <p><button type="button" data-lahg-copy="pre" data-lahg-copied="Copied"
    data-lahg-uncopied="Selected, but not copied">Copy</button> <span role="status"></span></p>
  <pre>dart pub get</pre>
</div>
```

| Attribute | Meaning |
| --- | --- |
| `data-lahg-copy="pre"` | a click copies the text of the nearest element matching this CSS selector: the first in the closest element around the button that has one. Of a field it copies the value |
| `data-lahg-copied`, `data-lahg-uncopied` | what the element with `role="status"` next to the button says for two seconds afterwards |

White space at the end of the text is left out, so that a command does not run when it is
pasted into a terminal. Browsers copy on `https:` and `localhost` only. Where they refuse,
the text is selected. Handlers of the button run as well. The attributes also work in HTML
that does not come from a component, like the one of a Markdown file.

### Showing an item of a long list

```html
<nav style="max-height: 20rem; overflow-y: auto" data-lahg-scroll-to="[aria-current]">
  <a href="/a">A</a>
  <a href="/b" aria-current="page">B</a>
</nav>
```

`data-lahg-scroll-to` scrolls the element so that the first item in it matching this CSS
selector is in the middle, as far as that is possible. It happens once, when the page loads or
when a swap brings the element; afterwards the visitor scrolls. The page itself does not move.
Nothing happens when the element is hidden or everything fits.

## Dragging

```html
<li draggable="true" data-lahg-drag="task 7">Plan</li>
```

Dragging the element brings the text of `data-lahg-drag`, which a handler of the drop
reads as `e.data`, and other programs as plain text.

## Islands

Stateful components (`useState`) rendered by `lahg_server` become **islands**:
the server serialises their state and derives declarative updates from the
handler code, and this runtime evaluates them in the browser — no component
bundle, no virtual DOM.

| Attribute | Meaning |
| --- | --- |
| `data-lahg-island="id"` | island root; its id keys the live state |
| `data-lahg-state='{"count":0}'` | serialised initial state |
| `data-lahg-share='{"open":"panel"}'` | state key → the name under which islands share it: a change in one is a change in all |
| `data-lahg-props='{"task$":"task"}'` | on an island inside of another one: state key → what it stands for there, state or an item of a list. Such an island is bound with the one around it |
| `data-lahg-first='{"title":"task$.title"}'` | on an island in a `<template>`: state key → expression for the first value in a copy |
| `data-lahg-keep="draft step"` | names of shared state that is kept in `sessionStorage` for the other pages, until the user signs out |
| `data-lahg-on='{"click":["count"]}'` | DOM event → the state keys that event updates |
| `data-lahg-update='{"count":"count + 1"}'` | state key → expression evaluated on update; `"blur form"` as key is for `form` on `blur` only, where two events update one key |
| `data-lahg-rpc='{"click":{"action":"todos.toggle","args":"{id: 1}"}}'` | event → RPC: POST `/_lahg/rpc/<action>` with the evaluated args, apply the returned state. `data`, `error` and `busy` name state keys for the outcome; `into` the one of a `cycle.action()`, with `key` for one of its rows, `open` for the page after a success, and `expect:<key>` for what a state, or the `data` of a query, will be: made of `$was` and `$input` |
| `data-lahg-go='{"click":{"method":"to","address":"\"/tasks/:id\"","values":"{id: 1}"}}'` | event → another page of the site: `method` is `to`, `replace`, `back` or `setQuery`; `address` and `values` are expressions, evaluated when the event happens |
| `data-lahg-run='{"click":[{"if":"!title","then":[{"stop":true}]},{"set":"title","to":"\"\""}]}'` | event → the steps of a handler that does several things, or some under a condition: `set` state, `let` keep a value, `if` with `then` and `else`, `call` as in `data-lahg-rpc`, `go` as in `data-lahg-go`, `do` for a function, `dom` calls a method of an element, `read` keeps what one of its values is, `window` calls a method of the window and `read` keeps its answer, `prevent` keeps the browser from its own action, `stop` |
| `data-lahg-events="keydown focus"` | the events of its handlers that not every page listens to |
| `data-lahg-ref="e1"` | the name under which steps, listeners and timers find the element |
| `data-lahg-window='{"window_width":"width"}'` | on the root: state key → what of the window it follows. Such an island is bound at once |
| `data-lahg-listen='[{"on":"keydown","keys":["Escape"],"steps":[…]}]'` | events of the whole page, while the element is there: `on` with `keys`, `inside` or `outside` of elements, `when` an expression is true |
| `data-lahg-timers='[{"after":"5000","when":"note","steps":[…]}]'` | steps that are done once, `after` some milliseconds, or `every` so many, `when` an expression is true |
| `data-lahg-bind="count"` | expression rendered as the element's text |
| `data-lahg-value="query"` | expression rendered as the field's value |
| `data-lahg-class="..."` | expression rendered as the element's class |
| `data-lahg-attrs='{"placeholder":"q.length > 2 ? q : \'\'"}'` | attribute name → expression |
| `data-lahg-modal` | on a `<dialog>` whose `open` is bound: opens it as a modal one |

* The expression grammar lives in `lib/src/island.dart` — pure Dart with **no
  DOM**, so the engine runs and is tested anywhere; only `lib/src/browser/`
  knows elements exist.
* Conditions and lists are what stands between two comments, `<!--lahg:block:…-->` or
  `<!--lahg:each:…-->`, with `<template>`s for the parts that are not on the page. A row
  is an element with `data-lahg-k`, or stands between comments of its own. Rows that stay
  keep their elements; what leaves is let go of.
* `data-lahg-hydrate="visibility"`, `"interaction"` or `"idle"` on the root
  element of a component delays that island. An event that arrives earlier is
  kept and handled afterwards.
* The subset matches what `lahg_compiler`'s `printExpression` emits: literals,
  island state identifiers, `$event`, member access, whitelisted
  String/Array/Number methods, operators, ternaries, arrays, objects with
  spreads and template literals. Anything else raises an `IslandException`
  that the runtime reports instead of silently doing nothing.
* An explicit `data-lahg-get/post/...` action **always wins** over an island
  update on the same element, so hypermedia pages behave exactly as before;
  an `rpc()` binding wins over a local update of the same event — the server
  decides the state, the client never guesses.
* Islands are re-bound after every hypermedia swap — the response carries
  fresh state and bindings.
* `blur` and `close` reach the elements that listen, although they do not bubble. The
  `close` of a dialog that the state itself closed is not reported.
* Of an event, expressions can read `$event.type` and of its target `name`, `value`,
  `checked`, `type`, `href` and `validationMessage`, what the browser has to say about a
  field.
* `constructor`, `prototype` and `__proto__` reads are refused: markup can
  never reach the host JavaScript object model.

## Building

`lahg build` calls `ClientRuntime.buildForProduction()`, which can split the
runtime: `lahg.js` (navigation, swaps, forms; about 46 KB gzipped) and
`islands.js` (37 KB), fetched when the page has an island that is due. Together
they are larger than one script, so `lahg build` only does this where a page
gains from it.

```bash
dart compile js -O4 -o build/lahg.js bin/runtime.dart
```

...which is exactly what `ClientRuntime` runs for you:

```dart
import 'package:lahg_render/lahg_render.dart';

final runtime = ClientRuntime();
final result = await runtime.ensureBuilt();   // no-op when fresh
print('${result.bytes} raw / ${result.gzipBytes} gzip');

// Wire it into the server:
await LahgServer(root: 'app', clientRuntime: runtime.artifact.path).start();
```

* **Staleness**: the artifact is rebuilt when a source is newer than
  `build/lahg.js`, has another content or comes from another folder.
* `build/lahg.js` is **git-ignored** — sources are the truth, the artifact is
  reproducible on any machine with the Dart SDK.
* The size gate (enforced in tests) is **78 KB gzipped**; the current build
  has about 77 KB.
