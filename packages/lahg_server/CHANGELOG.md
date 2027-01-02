# Changelog

## Unreleased

- **Pages after the first one link their styles** instead of containing them, in a build of
  `lahg build`. Five pages of the example shop weigh 59 KB instead of 86, and the first one is shown as
  early as before. Apps need no changes; `docs/deployment.md` has the details.
- Such pages have a weak `ETag`.

## 2.4.0

- No changes since 2.3.0.

## 2.3.0

- No changes since 2.2.0.

## 2.2.0

- No changes since 2.1.0.

## 2.1.0

- `ApiException.notFound()` in `data:` shows `404.lah` to a browser. It sent JSON, which clients
  that ask for JSON still get.
- `404.lah` and `500.lah` get what `data:` returns, as other pages do. When it fails, they are
  shown without.

## 2.0.1

- No changes since 2.0.0.

## 2.0.0

- **Breaking:** `entry` of `Lahg` and `LahgServer` says which page is at `/`, whatever its name.
  It was only for `Lahg.render()`. The server says so when it starts and that page is missing.
- **Breaking:** without `entry`, that page is `index.lah`; the default was `index.html`. New
  projects set `home.lah`.
- **Breaking:** pages are `.lah` files. An `.html` or `.jsx` file in the folder of pages has no
  address and is named when the server starts; `404.html` and `500.html` are not used. Run
  `lahg migrate`.
- A page with an ending like `.LAH` has the same address where file names keep case apart, as
  on Linux.

## 1.9.0

- `Lahg.render()` without a path shows `index.lah` when there is no `index.html`. The default of
  `entry` will be `index.lah` in 2.0.0.

## 1.8.0

- No changes since 1.7.0.

## 1.7.0

- Pages for a signed-in user have `<meta name="lahg-user">`, and answers that sign somebody
  in or out the header `X-Lahg-User`: a tag that tells users apart, not the id. The browser
  runtime deletes kept state with it.

## 1.6.0

- No changes since 1.5.1.

## 1.5.1

- No changes since 1.5.0.

## 1.5.0

- No changes since 1.4.0.

## 1.4.0

- New warning when a rendered page opens an address with `cycle.navigator` where nothing
  answers, with its place and the closest page.

## 1.3.0

- New warning when a rendered page calls a server function that does not exist, in
  `cycle.query`, `cycle.action`, `reload` or `rpc`, with its place and the closest name.
- **Security:** with a root such as `.`, which new applications have, the styles of a page
  named the full path of the folder on the server in a comment. They name the file relative
  to the root now, as with other roots. Builds made with `lahg build` were not affected.

## 1.2.0

- No changes since 1.1.0.

## 1.1.0

- No changes since 1.0.2.

## 1.0.2

- No changes since 1.0.1.

## 1.0.1

- No changes since 1.0.0.

## 1.0.0

- No changes since 0.9.0. The interfaces are stable from here on.

## 0.9.0

- A request whose body ends early is answered `400 incomplete_body` and logged in one line.
  It filled the log with an error of the server before.
- The documentation says that Safari refuses the session cookie on `http://localhost`, and
  that the `token` cookie of `AuthService` has no protection against forged requests of its
  own.

## 0.8.0

### Milestone v0.8.0 — Ecosystem & Plugins

Added:

- `LahgServer(plugins:)`, `Lahg(plugins:)` and `ServerPlugin`.
- Asynchronous rules in `context.validBody` and in the input of server functions.
- `Lahg.pageAddressOf()`: the one address of a page, whatever spelling a request used.

Changed:

- Validation is the package `lahg_validation`, exported as before. **Breaking:**
  `Validator.parse()` throws a `ValidationException`, no longer an `ApiException`. The
  answer to the client is the same.
- `Field.boolean()` also accepts `true` and `false` where texts are read, as in forms.

### Milestone v0.7.0 — Production optimization

Added:

- Answers are compressed with gzip when the client accepts it.
- `ETag` and `304` for pages, JSON and text, not only for static files.
- `CachePolicy` and the middleware `cache()`.
- Pages with a `Deferred` value are streamed.
- `HealthChecks`, `/health/live` and `/health/ready`.
- One JSON object per log entry with `logFormat: LogFormat.json`; `lahg.log`.
- Limits: `maxConcurrentRequests`, `bodyTimeout`, `responseTimeout`,
  `idleTimeout`, `drainDelay`.
- `lahg.asset(path)`: the address of a static file in this build.

Changed:

- **At most 10000 requests are answered at the same time**; more get `503`. Set
  `maxConcurrentRequests: 0` for no limit.
- **A request body that pauses for 30 seconds is given up**, with `408`. Set
  `bodyTimeout: Duration.zero` to wait forever.
- CSRF tokens look different in every answer, because pages are compressed now.
  Those of open pages stay valid.
- `lahg start` reads every setting of `ServerConfig` from the environment. An
  application started another way passes `ServerConfig.fromEnv(...)` itself.

### Milestone v0.6.0 — CLI & Developer Experience

Added:

- `package:lahg_server/host.dart`: `LahgHost`, with which a program such as
  `lahg dev` runs an application under its own settings, and `runBundle`, which
  runs the output of `lahg build`. Applications do not need it.

Changed:

- Errors in `.lah` files are logged with their file, line and column.

Fixed:

- With `root: '.'`, or any path containing `./`, no page was found.

### Milestone v0.5.0 — Fullstack integration

Added:

- `lahg.serverFunction()`: functions the browser calls by name, with a required
  access rule and validated input.
- `lahg.api()`: route groups that always fail as JSON.
- `Field` validators; `context.validBody`, `validQuery`, `validParams`.
- `Principal`, `Access`, `authorize()`, `authenticate()`, `context.ensure()`.
- `lahg.useSessions()` with `SessionManager`, `MemorySessionStore`,
  `DatabaseSessionStore` and CSRF protection; `context.cookie`,
  `setCookie`, `deleteCookie`.
- `lahg.provide()` and `context.read()`: services created before the port is
  bound and disposed after the last request.
- `LahgContext.current`, `id`, `onDone`, `isCancelled`, `cancelled`.
- `rateLimit()`, `randomToken()`; `ApiException.validation`, `unauthenticated`,
  `forbidden`, `notFound`, `conflict`, `rateLimited`.
- `AuthService.login`, `register`, `principalOf`, `principalById`,
  `authenticator` and `rolesOf:`. `AuthSchema` also supports PostgreSQL.

Changed:

- RPC failures, requests with `Accept: application/json` and `lahg.api` routes
  answer the JSON error envelope for every error, not only `ApiException`.
- Database errors that nothing handles answer `409` or `503` where that fits,
  instead of `500`.
- Every response carries `X-Request-Id`; RPC answers are `Cache-Control:
  no-store`.
- Password and token hashing uses `package:crypto` instead of code of its own.
  Stored hashes stay valid.

Fixed:

- `Lahg(root: '../app')` found no pages.

### Milestone v0.4.0 — HTTP server & routing

Added:

- Route, group and error middleware (`middleware:`, `group.use`,
  `lahg.onError`), route `metadata:`, and `request.context`.
- `patch`, `options` and `route(methods:)`; automatic `OPTIONS`; `501` for
  unknown methods.
- `BytesResult`, `EmptyResult`, `StreamResult`; `headers:` on every result
  except redirects.
- `request.bytes()`, `body()`, `readStream()`, `query`, `queryAll`;
  `maxBodyBytes`.
- Custom `500.html`/`500.lah`.
- `ETag`, `Last-Modified`, `Cache-Control` and `304` for assets;
  `assetCacheControl`.
- `cors(credentials:, exposedHeaders:)`, `securityHeaders()`,
  `hydrationSafeCsp`, `isLocalRedirect()`.
- `stop(timeout:)`, `shutdownTimeout`, `onStop`, `activeRequests`.

Fixed:

- `stop()` did not wait for active requests.
- A code-first `POST /x` hid the page at `/x` from `GET`.
- An exact route lost to a wildcard matching nothing (`/a` and `/a/*rest`).
- A group child without a leading slash was glued to the prefix.
- A handler failing after a partial write looked like a complete `200`.
- Malformed paths, queries and forms answered `500` instead of `400`.
- A broken `404` page answered `500`.
- Symbolic links could serve files from outside the app.
- The missing-runtime `404` named a path on the server.

Behaviour changes to check when upgrading:

- **Priority is strict**: any matching code-first route beats a declared one,
  even a more specific one.
- **Redirects to other sites need `allowExternal: true`**, and `:name` in a
  redirect target must be a parameter of its pattern.
- **Pages in `data/` or dot directories are private**; `500.*` is no longer a
  public page.
- `/users/:id` and `/users/:name` for one method, and patterns that could never
  match, throw at registration.
- Declared routes must be string literals; an `export const routes` with other
  content is an error. Conflicts fail `start()` when `views` is set.
- An unknown path answers `404` instead of `405` for `POST` and the like.
- CORS method and header lists are only sent with preflights.

### Hardening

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
