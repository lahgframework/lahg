# Changelog

## 2.5.0

- No changes since 2.4.0.

## 2.4.0

- The browser marks a query once it has asked it, for the `idle` of `view`.
- The browser evaluates `**`, `sort` and `flat`, the functions of `Math` and spreads in the arguments of
  a method.

## 2.3.0

- No changes since 2.2.0.

## 2.2.0

- No changes since 2.1.0.

## 2.1.0

- `onEnterView` and `onLeaveView`: a part of the element comes into view, and none of it is in
  view any more.

## 2.0.1

- A page with state of its own comes to life in a layout that has state and returns `<html>`.
- In handlers, timers and `cycle.on`, `cycle.window` has the values of that moment. In the
  handler of `scroll` or `visibilitychange` they were those from before the event.

## 2.0.0

- **Breaking:** `islandDropsAttribute`, deprecated in 0.9.0, is gone. `attributeText` answers
  `null` for an attribute that is not written.

## 1.9.0

- The script of the browser is smaller: 76.1 KB instead of 80.0 KB, compressed. Its limit is
  78 KB now, before 82.
- Islands start from the state in their attributes alone. `ClientPayload`, `planHydration` and
  what belongs to them are gone, with the messages `LAHG3001` to `LAHG3008` in the console of
  the browser.

## 1.8.0

- An island inside of another one has what it uses of that one, and changes it there:
  `data-lahg-props`. `data-lahg-first` has the first values for a copy that a list or a
  condition makes.
- What an action answers after its component has left the page no longer overwrites what
  happened to its other rows since.
- `cycle.window.confirm`: a step of a handler keeps the answer. `IslandPage.onWindow` returns
  it.
- Rows that the browser adds have ids of their own for `useId`. Before, they shared one, so a
  label could belong to the field of another row. `data-lahg-ids` lists them.
- Expressions may give the methods of a list a function: `items.filter(item => item.done)`.
- `expect:` in `data-lahg-rpc` is what a state or query will be. It is shown at once and taken
  back when the server refuses: `ExpectedValues`.
- `?.` before a method of something that is `null` gives `null`. Before, the browser logged a
  warning.

## 1.7.0

- The script of the browser is 4 % smaller: it uses the functions of the browser for
  addresses, times and headers instead of those of Dart.
- State with `keep: true` that a signed-in user wrote is deleted when the next page is for
  nobody or for somebody else. What was written before signing in stays.

## 1.6.0

- `data-lahg-run` has the steps of a handler that does several things, or some under a
  condition. `runIslandSteps` runs them.
- `data-lahg-events`, `-ref`, `-window`, `-listen` and `-timers` are what `cycle.element()`,
  `cycle.window`, `cycle.on`, `cycle.after` and `cycle.every` become. The page listens to an
  event only when something on it handles that.
- `data-lahg-drag` is the text that dragging an element brings.
- A field that follows state and opened another page shows the state again when the visitor
  comes back, not what was chosen to leave.

## 1.5.1

- Kept state that a page is sent with as its first value is no draft any more. It hid what
  the server said on later pages, after a save without `reset`.
- `reset` of an action takes back a kept list or object also when the visitor left the page
  and came back while the action was running.

## 1.5.0

- `data-lahg-share` names state that islands have together; `SharedValues` keeps it. An
  island with it is bound at once.
- A query is asked again when the state in its `args` changes, after a pause while somebody
  types. Queries with the same new input share one request.
- `data-lahg-keep` names shared state that is kept in the `sessionStorage` of the tab.

## 1.4.0

- Runs `cycle.navigator`: `data-lahg-go` says which page an event opens. Only addresses of
  the own site are opened.
- Runs `open` of `cycle.action()`. While the page is loaded, the action cannot run again.
- A field that opens a page shows what the page was sent with when a visitor comes back,
  and not what was chosen on leaving.

## 1.3.0

- Runs `cycle.action()`: `into` in `data-lahg-rpc` names the state that says how the call
  goes, `key` tells the rows of a list apart, and `reset` and `reload` say what follows a
  success. `islandActions` reads them.
- Text in a field that the visitor typed before the script ran, or that the browser filled
  in when they came back to the page, reaches the state through the field's own handler. It
  was deleted, or stood in the field while the state was empty.
- A page that the browser had kept and shows again asks its queries again. It showed the
  data from before.
- Queries with the same name and input that are asked together share one request.
- The error of a query is `{code, message, status, fields}`.
- A query that is asked again keeps its data until the answer is there. Of several answers
  the one to the last question counts.

## 1.2.0

- `data-lahg-scroll-to="[aria-current]"` on an element that scrolls shows the first match
  in it when the page loads.

## 1.1.0

- `data-lahg-copy="pre"` on a button copies the text of the nearest `pre`, and an element
  with `role="status"` next to it says how it went.

## 1.0.2

- A dialog that the state closed, opened and closed again at once no longer reports that the
  visitor closed it.
- `ClientRuntime.isStale` compares the content of the sources and the folders of their
  packages, not only dates. Everything in an SDK has the same date, so after an update the
  script of the version before stayed in use.

## 1.0.1

- No changes since 1.0.0.

## 1.0.0

- No changes since 0.9.0. The interfaces are stable from here on.

## 0.9.0

- Lists inside of conditions, conditions inside of rows and lists inside of lists are bound,
  with the values of their row. Rows may consist of several elements.
- Rows whose item has not changed are left alone.
- What leaves the page is let go of: a branch that was shown and hidden stayed in memory,
  and islands in it stayed active.
- A condition is updated before what it shows, which no longer reads values that are gone.
- Operators, methods and attributes are the same as on the server. `aria-*` get `true` and
  `false` as words, and a `javascript:` address is made harmless.
- The browser runtime is built in one step: a server never sees half a file, and builds at
  the same time do not disturb each other.
- **Deprecated:** `islandDropsAttribute`. Will be removed in 2.0.0.
- Tested in Chrome, Firefox and WebKit.

## 0.8.0

### Milestone v0.8.0 — Ecosystem & Plugins

- `<dialog open={open} data-lahg-modal="" onClose={…}>` is a modal dialog: the focus
  moves in and back, Escape closes it.
- `onBlur` and `onClose` work. Two events of an element can update the same state in
  different ways.
- Handlers can read `e.target.validationMessage`.
- The build of the browser runtime also refuses the server side of the official packages.

### Milestone v0.7.0 — Production optimization

- `ClientRuntime.buildForProduction()`: the runtime as one script or as two,
  with source maps if wanted. The second has the code for islands and is loaded
  when a page needs it; events that come earlier are kept.
- The runtime is made of `lib/src/browser/`; `bin/runtime.dart` starts it.

### Before


- `ClientRuntime` takes `output`, `packages` and `dart`, and
  `ClientRuntime.compileForBrowser()` compiles any program for the browser.
- `rpc()` reports its outcome: the state keys named by `data`, `error` and
  `busy` receive the answer, the failure and whether the call is running.
- Handlers inside a list row can use the row's item and index.
- Requests to the own site carry the session's CSRF token. An expired token is
  renewed and the request repeated once.
- `ServiceStub.invoke` returns any JSON value; `ServiceStubException.error` is
  the server's error object.
- The build fails if server packages end up in the browser runtime.
- Fixed: `ClientRuntime(packageRoot:)` with a relative path wrote the artifact to
  the wrong directory.
- Islands outside a swapped fragment stay interactive and keep their state;
  swapped-in islands start from the state the response carries instead of the
  original page's payload.
- `&&`, `||` and `??` short-circuit, and `%` keeps the sign of its left side.

## 0.4.0

- **Renamed from `lahg_client`** — this package is now `lahg_render`, the
  browser render runtime: the half of the framework that runs in the
  browser and turns the HTML, CSS and `data-lahg-*` instructions
  `lahg_compiler` emits into a visual, interactive page (islands,
  bindings, hypermedia swap, RPC). The rendering *engine* moved to
  `lahg_compiler`.
- Entry point is `package:lahg_render/lahg_render.dart`; the artifact is
  still `build/lahg.js` (`dart run build.dart`), served by `lahg_server`
  as `/_lahg/runtime.js`. Package discovery in `ClientRuntime` looks for
  `name: lahg_render` / `packages/lahg_render`.

## 0.2.0

- **Island engine** — `lib/src/island.dart` is a pure, DOM-free evaluator
  for the declarative attributes `lahg_server` writes: `data-lahg-state`,
  `-on`, `-update`, `-bind`, `-value`, `-class`, `-attrs`. It parses the
  island expression subset (literals, state identifiers, `$event`, member
  access, whitelisted String/Array/Number methods, operators, ternaries,
  arrays, objects with spreads, template literals) and refuses anything
  else with an `IslandException`.
- **DOM glue** — `bin/runtime.dart` binds islands at start-up and after
  every hypermedia swap, applies bindings from live island state, and lets
  an explicit `data-lahg-get/post/...` action always win over an island
  update on the same element.
- **Safety** — `constructor`, `prototype` and `__proto__` property reads
  are refused; only whitelisted methods can be called from markup.
