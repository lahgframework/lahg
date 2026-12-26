# Changelog

## Unreleased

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
