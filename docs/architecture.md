# LAHG Framework Architecture

> **Milestone:** v0.8.0 ecosystem and plugins (sections below
> describe the v0.1.0 Foundation unless they say otherwise)
> **Status legend:** ✅ Implemented · 🟡 Partially implemented · 📋 Planned

---

## 1. Framework overview

LAHG is an independent fullstack web framework. A `.lah` file is a JSX
module that can act as a page entry point; the compiler turns it into
HTML + CSS + serialised island state + declarative `data-lahg-*`
instructions; the server routes HTTP traffic to rendered pages; the
browser runtime executes the instructions to make pages interactive.

```text
 .lah / .jsx source
        │
        ▼
 ┌────────────────┐   ┌─────────────────┐   ┌──────────────────┐
 │ lahg_compiler  │──▶│  lahg_server    │──▶│  HTTP client     │
 │ lexer→parser→  │   │  routing, RPC,  │   │  + lahg_render   │
 │ AST→HTML+CSS   │   │  lifecycle      │   │  (browser JS)    │
 └────────────────┘   └─────────────────┘   └──────────────────┘
        │                     │
        └──────────┬──────────┘
                   ▼
            ┌────────────┐
            │ lahg_core  │  errors · lifecycle · config · contracts
            └────────────┘
```

---

## 2. Monorepo structure

```text
lahg/
├── packages/
│   ├── lahg_core/         ✅ shared contracts
│   ├── lahg_compiler/     ✅ compilation pipeline
│   ├── lahg_render/       ✅ browser runtime
│   ├── lahg_server/       ✅ HTTP server
│   ├── lahg_database/     ✅ persistence, migrations
│   ├── lahg_database_postgres/  ✅ PostgreSQL driver
│   ├── lahg_language_server/    ✅ editor support for .lah files
│   ├── lahg_cli/                ✅ the lahg command
│   └── lahg_{ui,forms,validation,db,session,auth,cache,testing}/  ✅ official packages
├── apps/todo_app/         ✅ example app (used by e2e tests)
├── apps/fullstack_app/    ✅ example app (used by browser tests)
├── apps/library_app/      ✅ example app with every official package
├── integration_test/      ✅ cross-package and browser tests
├── benchmarks/            ✅ measurements and their baselines
├── docs/                  ✅ this document and the guides
├── tools/                 ✅ VS Code extension
└── .github/workflows/     ✅ CI pipeline
```

There is **no root pubspec/workspace**: each package resolves its own
dependencies (`dart pub get` per package). This keeps package boundaries
explicit and avoids accidental coupling through a shared resolution scope.

---

## 3. Package responsibilities

### lahg_core ✅

Zero LAHG dependencies (Dart SDK only). Contains:

| Module | Contents |
| --- | --- |
| `src/errors.dart` | `FrameworkException` + categories |
| `src/lifecycle.dart` | `ApplicationLifecycle`, `ComponentLifecycle` |
| `src/config.dart` | typed config domains + `FrameworkConfiguration` |
| `src/contracts.dart` | `Disposable`, `FrameworkModule`, `FrameworkDiagnostic` |
| `src/server_only.dart` | `ServerOnly<T>`, a value that refuses to be serialized |
| `src/plugins/` | `LahgPlugin`, settings, `PluginRegistry` |

### lahg_compiler ✅

| Stage | File | Role |
| --- | --- | --- |
| Front-end | `src/jsx/{lexer,parser,ast}.dart` | source → tokens → AST |
| Optimizer | `src/optimizer/` | constant folding, dead code, static markup; `shakeModules` for whole applications |
| Middle-end | `src/jsx/interpreter.dart` | evaluate module (scope, hooks, islands) |
| Codegen | same emitter | HTML (escaped) + `data-lahg-*` + CSS |
| Assembly | `src/page.dart` | document skeleton, head hoisting |
| State behind props | `src/jsx/origin.dart` | which state a value inside a component without state comes from |
| Plugins | `src/plugins/` | `CompilerPlugin`, `BuildPlugin`, `SourceEditor` |
| Module graph | `src/module_graph.dart` | who imports whom; what an edited file concerns |
| Streaming | `src/render/deferred.dart` | `Deferred` values, shown with `<Await>` |
| Assets | `src/css/css_minifier.dart`, `src/html/html_assets.dart`, `src/assets/` | CSS minifier, addresses of static files in CSS and HTML |
| Facade | `src/compiler.dart` | `LahgCompiler` + `CompilationResult` |
| Diagnostics | `src/diagnostics/diagnostic.dart` | `Diagnostic`, `LahgErrorCodes` |

### lahg_render ✅

| Module | Role |
| --- | --- |
| `lib/src/island.dart` | pure island engine (attribute contract, expression evaluator) |
| `lib/src/service_stub.dart` | browser `ServiceStub` (RPC proxy, busy/error state) |
| `lib/src/browser/page.dart` | navigation, swaps, forms |
| `lib/src/browser/islands.dart` | binding islands to their elements |
| `lib/src/browser/island_loader.dart` | loads the island layer on demand and keeps events until then |
| `bin/runtime.dart`, `bin/runtime_split.dart` | entry points → `build/lahg.js`, in one script or two |
| `lib/src/build.dart` | artifact location / staleness / build |

### lahg_server ✅

| Module | Role |
| --- | --- |
| `src/lahg.dart` | `Lahg` (render + routing) and `LahgServer` (HTTP + lifecycle) |
| `src/routing/` | route patterns, file-based + declared + code-first routes |
| `src/rpc.dart`, `src/service.dart` | RPC registry, `service()` groups |
| `src/server_function.dart` | server functions; their input is checked by `lahg_validation` |
| `src/server_plugin.dart` | `ServerPlugin`, `ServerExtensions` |
| `src/access.dart`, `src/session.dart` | `Principal`, `Access`, sessions, CSRF |
| `src/auth.dart` | `AuthService`: accounts, passwords, bearer tokens |
| `src/middleware.dart`, `src/request.dart` | pipeline, request helpers |
| `src/errors.dart` | `NotFoundException`, `ApiException` (HTTP-mapped) |
| `src/delivery.dart`, `src/cache_policy.dart` | compression, `ETag`, `Cache-Control` |
| `src/build_assets.dart`, `src/bundle.dart` | the output of `lahg build`: addresses of static files, running it |
| `src/log.dart`, `src/health.dart` | text and JSON log, health checks |

### lahg_database ✅

Async `Database` interface + registry (`Database.connect('sqlite:…')`)
with a bundled SQLite driver that also exposes a synchronous API for the
render path, `Migrator` and `Repository`.

### lahg_database_postgres ✅

`PostgresDatabase` over `package:postgres`. It passes the same contract tests as
SQLite (`lahg_database/test/contract.dart`).

### Official packages ✅ (v0.8.0)

| Package | Depends on | Role |
| --- | --- | --- |
| `lahg_validation` | core | rules for input; moved out of `lahg_server`, which exports it |
| `lahg_cache` | core | `Cache` over a `CacheStore`; one store, in memory |
| `lahg_forms` | server, validation | `FormDefinition`, `formFunction`, `Control` for pages |
| `lahg_db` | database, server | `DatabasePlugin`: configuration, retries, migrations, health |
| `lahg_session` | server | `SessionPlugin` over the sessions of the server, typed values |
| `lahg_auth` | server | `AuthPlugin`: providers, routes, guard; needs `lahg.session` |
| `lahg_ui` | nothing | components as `.lah` files, styles as custom properties |
| `lahg_testing` | render, server | components, servers, plugins and Chrome in tests |

Nothing in the framework depends on them, except the server on `lahg_validation`.

### lahg_language_server ✅

Static analysis of `.lah` files on top of the compiler's lexer, parser and import
resolver: `LahgProject` (diagnostics, import graph), completion, definitions,
`formatSource`, and a language server using them. `lahg_cli` uses the same
library to check pages, so terminal, browser and editor report the same.

### lahg_cli ✅

The `lahg` command. User documentation is in its
[README](../packages/lahg_cli/README.md).

| Path (`lib/src/`) | Role |
| --- | --- |
| `cli.dart`, `commands/` | arguments in, exit code out |
| `config/`, `project/` | the `lahg:` section of `pubspec.yaml`, project files, templates |
| `development/` | `lahg dev`: session, watcher, app process, browser channel, overlay |
| `production/` | `lahg build` |
| `diagnostics/` | one `Problem` type for terminal, overlay and `--json` |

**Applications run in a process of their own.** `lahg dev` and `lahg build`
generate a small program into `.dart_tool/lahg/` that imports the application's
entry point and calls its `main()` inside a `LahgHost`
(`package:lahg_server/host.dart`). `LahgServer` asks the current host for its
settings and hands it requests and finished documents. That is the only
connection between the server and the tools:

- under `lahg dev` the host adds the browser channel, and is part of `lahg_cli`;
- in a build the host only knows where the files are, and is part of
  `lahg_server`. Development code is not switched off there, it is absent.

The command and the application talk over standard input and output. When the
command ends, however it does, the application's input closes and it stops too.

**Dart code changes** start a new process next to the running one. It replaces
the old one only after it compiled. A change meanwhile drops the attempt. All
other files are read by the running server anyway, so for them it is enough to
check them and to tell the pages concerned.

---

## 4. Dependency architecture ✅

```text
lahg_core
   ↑
   ├── lahg_compiler
   ├── lahg_render
   ├── lahg_validation, lahg_cache
   ├── lahg_database ◄── lahg_database_postgres
   ├── lahg_server ──► lahg_compiler, lahg_database, lahg_validation, lahg_core
   │      ↑
   │      └── lahg_db, lahg_session, lahg_auth, lahg_forms, lahg_testing
   ├── lahg_language_server ──► lahg_compiler
   └── lahg_cli ──► lahg_server, lahg_compiler, lahg_render, lahg_language_server

lahg_ui ──► nothing

apps/todo_app ──► lahg_server, lahg_core, lahg_database, lahg_render
apps/library_app ──► lahg_server and the official packages
integration_test ──► all of the above
```

Enforced rules:

1. `lahg_core` has **no** `lahg_*` dependencies (verified by
   `integration_test` structural canary).
2. The compiler does not import the server.
3. The browser runtime does not import server implementation (it imports
   only `lahg_core`, which is pure Dart — safe under `dart compile js`).
4. No cycles exist; the graph is a DAG by construction (also verified there).
5. The build of the browser runtime fails if a server package is among its
   inputs.

`lahg_server` re-exports `lahg_core` and `lahg_compiler`, so an
application needs a single import for the whole server-side surface.

---

### Plugins (v0.8.0)

`PluginRegistry` in `lahg_core` knows order, settings and lifecycle, and nothing of
compiling or serving. What a plugin extends is a mixin next to the thing extended:
`CompilerPlugin` and `BuildPlugin` in `lahg_compiler`, `ServerPlugin` in `lahg_server`.

- `Lahg` starts the registry before services are created and disposes it after they are
  closed. What plugins add is kept apart from what the application adds, asked later,
  and dropped at a stop.
- The compiler calls plugins at five places in its pipeline (`PluginPipeline`). Text
  edits keep a `SourceMapping`, so spans refer to the file as written.
- `lahg build` and `lahg dev` run the `createPlugins()` of the application in a process of
  its own, since the tool is not compiled with it. What compiler plugins made of the
  modules is stored in the build, and not computed again when it runs.

[plugins.md](plugins.md) is the guide.

### Props that are state (v0.8.0)

Components without state are not islands; their markup belongs to the island around them.
While one renders, the interpreter keeps for each name where its value came from
(`Origin`): an expression over the state of the island, a value fixed at render time, or
unknown. Bindings and handlers are printed in terms of the island's state, however many
components lie between. What cannot be expressed becomes a fixed value where that is
right, and a warning where something would silently not work.

---

## 5. Public API contracts ✅

### Disposable / FrameworkModule / FrameworkDiagnostic

```dart
abstract interface class Disposable {
  Future<void> dispose();
}

abstract interface class FrameworkModule {
  bool get isInitialized;
  Future<void> initialize();
  Future<void> dispose(); // idempotent
}

abstract interface class FrameworkDiagnostic {
  String get code;
  String get message;
  bool get isError;
  int? get line;
  int? get column;
  String? get file;
}
```

**Consumers (implemented):**

* `LahgCompiler implements FrameworkModule` — `initialize()` /
  `dispose()` are idempotent; `dispose()` then `initialize()` throws
  `LifecycleError`.
* `ServiceStubException extends FrameworkException` — browser RPC
  failures share the framework error shape.

**Ownership:** callers own what they construct. `LahgServer` owns its
`HttpServer`; `LahgCompiler` owns its module cache; configuration objects
are immutable values (no global mutable state).

---

## 6. Application lifecycle ✅

States (`LifecycleState`):

```text
created → initialized → starting → running → stopping → stopped
   │          │            │          │          │
   └──────────┴────────────┴──────────┴──────────┴──→ failed → (reset) → created
```

Rules enforced by `ApplicationLifecycle`:

* Illegal transitions throw `LifecycleError` and **leave state unchanged**.
* Same-state transition is a no-op (idempotent).
* `fail()` works from any non-terminal state; `fail` from `stopped`/`failed`
  throws; only `failed` can `reset()` to `created`.
* `onStateChange(from, to)` notifies every successful move.

**`LahgServer` integration (implemented):**

| Operation | Lifecycle effect |
| --- | --- |
| first `start()` | `created → initialized → starting → running` |
| `start()` while running | returns the live `HttpServer` (no rebind) |
| `start()` after `stop()` | `stopped → initialized → starting → running` |
| bind failure | `fail(cause, stackTrace)` — cause preserved |
| `stop()` | `running → stopping → stopped`, after active requests finished or timed out |
| `stop()` when never started | no-op, state unchanged |
| `stop()` twice | second call no-op |

---

### Request flow (`lahg_server`)

```text
LahgServer (server.dart)      bind, track active requests, drain, onStop
 └─ Lahg.serve (lahg.dart)    never throws, always closes the response
     └─ global middleware     middleware.dart — each next() once
         └─ route resolution  code-first → declared → page file → asset
             ├─ group + route middleware → handler → RouteResult
             ├─ page file     PageCompiler (lahg_compiler)
             └─ asset         static_files.dart
     └─ failures              onError → ApiException / 404 / 500 mapping
```

| File | Responsibility |
| --- | --- |
| `server.dart` | transport and lifecycle |
| `lahg.dart` | page discovery, rendering, dispatch, error mapping |
| `routing/route.dart` | patterns, conflicts, priority, results |
| `request.dart`, `context.dart` | body and query access, per-request state |
| `middleware.dart`, `security.dart` | pipeline, logging, CORS, headers, redirect rule |
| `static_files.dart` | which paths may leave the app, sending files |

Declared routes come from `ModuleMetadata` in `lahg_compiler`; the server does
not parse `.lah` itself.

### Fullstack request (v0.5.0)

```text
browser: rpc('notes.add', {title}, {data, error, busy})
 └─ runtime.dart              POST /_lahg/rpc/notes.add + session cookie + CSRF token
     └─ SessionManager        load session → check CSRF → context.principal
         └─ RpcRegistry       registered names only (404)
             ├─ Access        401 / 403
             ├─ Validator     422 with a message per field
             └─ handler       context.read<Notes>() → Repository → Database
 ◄─ {"success": true, "data": ...} or {"success": false, "error": {...}}
```

REST routes (`lahg.api`) take the same path with `authorize(...)` and
`context.validBody(...)` instead of the registry.

**Server-only boundary.** Pages and components are evaluated on the server. The
browser receives HTML, `data-lahg-*` attributes, the initial state of islands and
the one runtime shared by all apps. No application code is compiled to
JavaScript, so there is no bundle a handler could end up in; what a page passes
to an island's `useState` is public. `ServerOnly<T>` makes a secret in there an
error.

**Services.** `lahg.provide` ties databases and repositories to the server: they
are created in order before the port is bound, disposed in reverse after the last
request.

---

### Production build (v0.7.0)

```text
lahg build (packages/lahg_cli/lib/src/production)
 ├─ ProjectConfig       pubspec.yaml + flags
 ├─ ModuleCheck         every page compiles, imports resolve
 ├─ AppModules          shakeModules; split the browser runtime or not
 ├─ BuildCache          server and browser runtime, compiled or taken from
 │                      .dart_tool/lahg/cache by a digest of what goes in
 ├─ StaticAssets        minifyCss, digests, addresses → assets.json
 ├─ _verify             every file there, digests right, modules compile again
 └─ _putInPlace         rename; the previous build stays until then
```

**What is optimized where.** There is no application JavaScript: browsers get
HTML, one shared runtime and static files. So "tree shaking" and "dead code"
concern `.lah` modules, which the server evaluates, and dart2js does the same
for the runtime. The passes over a module run whenever it is loaded, in
development too, so both behave alike; only `shakeModules`, which needs to see
the whole application, belongs to the build.

**Correctness.** Each pass has to give the same document as no pass at all;
the compiler tests render every sample both ways. A pass leaves alone what it
cannot decide. Constant folding calls the operators of the interpreter
(`src/jsx/operators.dart`) instead of having its own.

**Incremental compilation.** `ModuleGraph` knows the importers of each module. A
changed file drops itself and them from the cache. In production files are not
looked at again (`watchFiles: false`).

**Static files** keep their names in the output. The address with a digest exists
in `assets.json` only; the server resolves it and serves the file with
`immutable`. The address of an earlier build answers `404`: its content is gone,
and other content under that address would stay in caches. A page that was open
during an update therefore misses files it has not loaded yet until it is
reloaded.

### Delivery (v0.7.0)

```text
RouteResult ─► sendBody ─► CachePolicy.apply ─► ETag / 304 ─► gzip ─► client
page with a Deferred ─► renderStreamed ─► GzipPieces, flushed per piece ─► client
static file ─► sendFile ─► ETag / 304 / Range ─► CompressedFiles (LRU, 32 MB)
```

Streaming keeps the order of the document: content is sent up to the first value
that is not there yet. Out-of-order streaming would need inline scripts, which
the recommended Content-Security-Policy forbids.

Overload is answered, not queued: beyond `maxConcurrentRequests` a request gets
`503` at once. Stopping goes `/health/ready` → 503, `drainDelay`, close the port,
wait for open requests, dispose services.

---

## 7. Component lifecycle ✅ (contracts only)

States (`ComponentState`):

```text
created → initialized → mounted ⇄ updated
              │           │
              │           ▼
              │       unmounted → disposed (terminal)
              │           │  (may re-mount: unmounted → mounted)
              └───────────┴──→ disposed
```

`ComponentLifecycle` enforces the same "invalid transition throws,
state unchanged" rule as the application lifecycle.

**Scope note (v0.1.0):** this establishes *contracts only*. DOM
reconciliation, hooks scheduling, hydration and partial hydration are
**planned** for later milestones and will map onto these states.

---

## 8. Error handling ✅

### Hierarchy

```text
FrameworkException (Exception)
 ├── ConfigurationError   LAHG_CORE1001
 ├── CompilerError        LAHG_CORE1002
 ├── RuntimeError         LAHG_CORE1003
 ├── RenderingError       LAHG_CORE1004
 ├── ServerError          LAHG_CORE1005
 └── LifecycleError       LAHG_CORE1006
```

Every error carries:

* `code` — stable `LAHG_*` identifier (immutable across releases),
* `message` — actionable human text,
* `cause?` / `stackTrace?` — original failure preserved, never dropped,
* `toString()` — `Type(code): message` + `caused by:` block.

### Conventions

* **Expected operational failures → `Exception`** (the hierarchy above,
  plus existing `ApiException` / `NotFoundException` / `ParseException` /
  `LexerException` / `LahgException`).
* **Programming defects → Dart `Error`** (e.g. `StateError` for internal
  misuse) — not part of the framework hierarchy.
* Compiler diagnostics use `Diagnostic` + `LahgErrorCodes`
  (`LAHG1001`–`LAHG1015`, `LAHG2001`) with line/column — a separate
  namespace from the `LAHG_CORE*` runtime codes.

### Cross-package propagation (tested)

* `ServiceStubException` (render) **is a** `FrameworkException` (core).
* Lifecycle misuse in `LahgCompiler` throws `LifecycleError` (core).
* `LahgServer` bind failures wrap cause + stack in `fail(...)`.
* `lahg_server` re-exports the whole `lahg_core` surface.

---

## 9. Configuration system ✅

### Domains

| Type | Key fields | Env prefix examples |
| --- | --- | --- |
| `ApplicationConfig` | `name`, `environment`, `debug` | `LAHG_APP_NAME`, `LAHG_ENV`, `LAHG_DEBUG` |
| `CompilerConfig` | `cacheModules`, `warningsAsErrors`, `optimize` | `LAHG_COMPILER_CACHE`, `LAHG_COMPILER_STRICT`, `LAHG_COMPILER_OPTIMIZE` |
| `RenderConfig` | `clientRuntime`, `islands` | `LAHG_RENDER_RUNTIME`, `LAHG_RENDER_ISLANDS` |
| `ServerConfig` | `host`, `port`, `exposeErrors`, `serveStatic`, compression, log, limits | `LAHG_HOST`, `LAHG_PORT`, … ([all](../packages/lahg_server/README.md#production)) |
| `DevConfig` | `watch`, `openBrowser` | `LAHG_WATCH`, `LAHG_OPEN_BROWSER` |
| `FrameworkConfiguration` | aggregate of all five | `fromEnv()` builds + validates all |

### Precedence (documented contract)

```text
explicit runtime configuration   >   environment variables   >   framework defaults
```

Callers construct explicit objects (highest precedence); `fromEnv` is
the middle layer; plain constructors carry defaults (lowest). There is
**no mutable global configuration**.

### Validation

* Runs eagerly in constructors / `fromEnv` / `copyWith` — invalid values
  throw `ConfigurationError` **before** any resource is acquired.
* `LahgServer(config: …)` validates before binding a port, then applies
  `host`, `port`, `exposeErrors` and `serveStatic`; an explicit constructor
  argument wins over the same setting in `config`.
* `LahgCompiler(config: …)` validates at construction.
* Port `0` is legal (ephemeral); negative / >65535 is rejected.
* `debug: true` + `environment: 'production'` is rejected.

---

## 10. Testing strategy ✅

| Layer | Location | Runner | Coverage |
| --- | --- | --- | --- |
| Unit (core) | `packages/lahg_core/test` | `dart test` | errors, both lifecycles, all config domains, helpers (43 tests) |
| Unit (compiler) | `packages/lahg_compiler/test` | harness executables | engine 150, facade 59, PageCompiler 42 |
| Unit (render) | `packages/lahg_render/test` | harness + `dart test` | island/runtime 81, ServiceStub 16 |
| Unit (server) | `packages/lahg_server/test` | harness executables + `dart test` | server 232, auth 48, HTTP server and routing 72 |
| Fullstack (server) | `packages/lahg_server/test/{fullstack,session,example}_test.dart` | `dart test` | server functions, REST, validation, access, sessions, CSRF, services, examples |
| Unit (database) | `packages/lahg_database/test` | harness + `dart test` | driver contract, migrations, repositories |
| Unit (PostgreSQL) | `packages/lahg_database_postgres/test` | `dart test` | the same contract against a real server, pool, TLS settings |
| Browser | `integration_test/test/fullstack_test.dart` | `dart test` | `apps/fullstack_app` in Chrome on SQLite and PostgreSQL, user isolation, nothing of the server in the browser |
| Integration (server e2e) | `packages/lahg_server/test/integration.dart` | harness | boots `apps/todo_app` over HTTP (51 checks) |
| Unit (language server) | `packages/lahg_language_server/test` | `dart test` | analysis, completion, formatting, the protocol |
| Unit (CLI) | `packages/lahg_cli/test` | `dart test` | exit codes, configuration, watcher, browser channel, `dev`, `build`, `start`, every template |
| Browser (CLI) | `integration_test/test/cli_test.dart` | `dart test` | from `lahg create` through `dev`, `build` and `start` to `test`, in Chrome |
| Unit (optimizer, assets, streaming) | `packages/lahg_compiler/test/{optimizer,assets,streaming}_test.dart` | harness executables | each pass, output with and without, invalidation, CSS minifier, deferred content |
| Delivery (server) | `packages/lahg_server/test/{delivery,build_assets}_test.dart` | `dart test` | gzip, `ETag`, `Cache-Control`, streaming, limits, health, JSON log |
| Browser (production) | `integration_test/test/production_test.dart` | `dart test` | the output of `lahg build` in Chrome: split runtime, islands, streaming, caching, graceful stop |
| Unit (official packages) | `packages/lahg_{validation,cache,forms,db,session,auth,ui,testing}/test` | `dart test` | behavior, plugin lifecycle, settings, failures; forms and components also in Chrome |
| Compiler plugins, props | `packages/lahg_compiler/test/{plugins,props}_test.dart` | harness executables | every hook, positions in changed text, state behind props |
| Browser (ecosystem) | `integration_test/test/ecosystem_test.dart` | `dart test` | a production build of `apps/library_app` in Chrome |
| Documentation | `integration_test/test/docs_test.dart` | `dart test` | links, pages and programs in `docs/` |
| Performance | `benchmarks/` | `bin/benchmark.dart` | compared with a stored baseline by hand; CI only tests the arithmetic |
| Editor | `tools/lahg_vs_code_extension/test` | `node test/run.js` | the extension in VS Code; not part of CI |
| Integration (cross-package) | `integration_test/test` | `dart test` | config→server, compiler↔server, lifecycle, error propagation, API surface, acyclic canary (13 tests) |

Principles applied: deterministic (no network beyond loopback), no
execution-order dependence, real package interaction in integration
tests (no excessive mocking).

---

## 11. Development workflow ✅

```bash
# per-package validation (no root workspace)
cd packages/<pkg>
dart pub get
dart analyze
dart test            # or: dart run test/<harness>.dart

# formatting gate (repo-wide)
dart format --output=none --set-exit-if-changed \
  packages/lahg_core packages/lahg_compiler packages/lahg_render \
  packages/lahg_server packages/lahg_database packages/lahg_database_postgres \
  packages/lahg_language_server packages/lahg_cli \
  packages/lahg_{validation,cache,forms,db,session,auth,ui,testing} \
  integration_test benchmarks apps/todo_app apps/fullstack_app apps/library_app

# end-to-end
cd packages/lahg_server && dart run test/integration.dart
```

CI (`.github/workflows/ci.yml`): a matrix over the packages
(`pub get` → `analyze` → tests), a format job, a `fullstack` job with a
PostgreSQL server and Chrome, and an e2e job that runs the server integration
suite. Dart SDK pinned to `3.14.0`.

---

## 12. Milestone status summary

| Foundation item | Status |
| --- | --- |
| Monorepo structure | ✅ |
| Inter-package contracts | ✅ (`Disposable`, `FrameworkModule`, `FrameworkDiagnostic`) |
| Standardized error handling | ✅ (`FrameworkException` hierarchy + codes) |
| Application lifecycle | ✅ (state machine + `LahgServer` integration) |
| Component lifecycle | ✅ contracts (rendering engine later) |
| Configuration system | ✅ typed domains, validation, precedence |
| Unit testing | ✅ all packages |
| Integration testing | ✅ `integration_test/` + server e2e |
| CI/CD | ✅ GitHub Actions (no deployment — per scope) |
| Architecture documentation | ✅ this file + root README |
| `lahg_cli` package | ✅ since v0.6.0 |
| Deployment automation | 📋 out of scope for Foundation |

---

## 13. What is deliberately NOT in v0.1.0

* DOM reconciliation / reactive rendering engine (component lifecycle
  *contracts* exist; the engine is a later milestone).
* Dependency injection container (composition is enough today).
* CLI (`lahg_cli`) scaffolding and dev server commands (added in v0.6.0).
* Deployment pipelines.
* Browser end-to-end tests (added in v0.5.0).
