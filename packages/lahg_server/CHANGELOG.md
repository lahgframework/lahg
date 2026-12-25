# Changelog

## Unreleased

- **Security: static files** — new `publicDir`; without it only known web
  asset types are served. Dotfiles, `data/` in any letter case and names
  Windows maps onto another file (`x.lah.`, `x.lah::$DATA`) answer 404.
- **Breaking: RPC requires `Content-Type: application/json`** (else 415).
- **Breaking: sessions are stored as an HMAC under `secret`** — sessions from
  earlier versions stop working, users sign in again once. An empty `secret`
  is refused.
- Passwords are hashed in a separate isolate; login takes the same time for
  unknown emails and is rate limited (`429 too_many_attempts`).
- `requireAuth` lets `login`, `register`, the client runtime and `public:`
  paths through.
- `LahgServer(config: ...)` is applied instead of only validated.
- Non-string auth arguments answer 400 instead of 500.

## 0.4.0

- **Package restructure** — the rendering engine (JSX/CSS/HTML,
  `LahgRuntime`) now lives in `lahg_compiler` together with `PageCompiler`,
  so the server depends on two packages instead of three: `lahg_compiler`
  (source → target) and `lahg_render` (browser runtime, formerly
  `lahg_client`). `lahg_server`'s barrel re-exports `lahg_compiler`.
- `clientRuntime` docs and the missing-artifact 404 now point at
  `packages/lahg_render`; `lahgRenderVersion` is replaced by
  `lahgCompilerVersion` ('0.4.0') in the rendered document, matching
  `lahgServerVersion` in `X-Lahg-Version`.
- Depends on `lahg_compiler ^0.4.0` only.

## 0.3.0

- **RPC** — `lahg.rpc('todos.toggle', handler)` registers a Dart action an
  island calls with `rpc('name', args)` in a JSX handler. The handler returns
  the island's **full new state**; the runtime assigns it over the live state
  and re-binds — the server stays the source of truth. Two doors, one
  registry: the mounted `POST /_lahg/rpc/<name>` route (405 + `Allow` for a
  wrong method, middleware sees it) and the `POST /_lahg/rpc` dispatcher
  (`{"name": ..., "args": {...}}`), both answering `{"state": {...}}` with
  the `ApiException` envelope on failure. Names are URL-safe and unique —
  a duplicate or invalid name throws a `LahgException` at registration.
- **Middleware pipeline** — `lahg.use((request, next) async { ... })` wraps
  every request; skipping `next` short-circuits routing. Helpers
  `logRequests()` and `cors()` ship in the package. Middleware exceptions are
  mapped like any other failure (404/500), never left hanging.
- **Typed errors** — `ApiException(status:, code:, message:, details:)`
  answers its own status with a `{"error": {...}}` JSON envelope instead of a
  blanket 500; `NotFoundException` (a `LahgException`) answers the app's
  `404.html`. Both are exported.
- **Request helpers** — `request.text()`, `request.form()`,
  `request.json()` buffer the body once and share it (413 over `maxBytes`,
  400 `invalid_json`, 415 `unsupported_media_type`), plus
  `request.isRuntimeRequest` (the `X-Lahg` marker) and
  `request.effectiveMethod`.
- **Method override** — opt-in `Lahg(methodOverride: true)` reads a form's
  `_method` field before routing, so a no-JavaScript `POST _method=delete`
  matches a `DELETE` route while `request.method` still reports `POST`.
- **Server lifecycle** — `LahgServer.stop()`, `server`, `isRunning`,
  `idleTimeout` and `log`.
- **Routing fixes** — nested `group()` prefixes now stack
  (`admin.group('/api', ...)` → `/admin/api/x`, not `/api/x`), and
  registering the same pattern with an overlapping method set twice throws a
  `LahgException` instead of silently keeping the first.
- **Faster file resolution** — one walk of the root is cached (500 ms TTL,
  `invalidate()` to force) instead of re-scanning per request; a file
  deleted under the cache answers 404, never 500.
- **Runtime reads `Content-Type`** — a JSON response to a hypermedia action
  is logged instead of being fed to the HTML swap (it used to paint raw JSON
  into the page); island RPC responses are parsed as state.

## 0.2.0

- **Async page data** — `PageDataProvider` returns `FutureOr<Map<String,
  Object?>>`; the sync `renderPage` throws a `LahgException` pointing at
  `renderPageAsync` when the provider returns a Future.
- **Async serving** — `serve` renders pages and the 404 document through
  `renderPageAsync`; `Lahg` implements both `RouteHost` and the new
  `AsyncRouteHost`, and `PageRoute.handle` prefers the async path.
- **Version traceability** — every response carries an `X-Lahg-Version`
  header (from `lahgServerVersion`), matching `lahgRenderVersion` in the
  rendered document.
- Depends on `lahg_render ^0.2.0` and `lahg_compiler ^0.2.0`; compiler
  warnings are reported on stderr via `onWarning`.
