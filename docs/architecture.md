# LAHG Framework Architecture

> **Milestone:** v2.4.0 (sections below
> describe the v0.1.0 Foundation unless they say otherwise)
> **Status legend:** ✅ Implemented · 🟡 Partially implemented · 📋 Planned

---

## 1. Framework overview

LAHG is a fullstack web framework. A `.lah` file is a JSX
module that can act as a page entry point; the compiler turns it into
HTML + CSS + serialised island state + declarative `data-lahg-*`
instructions; the server routes HTTP traffic to rendered pages; the
browser runtime executes the instructions to make pages interactive.

```text
 .lah source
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
│   ├── lahg_dom/          ✅ elements, events and the window: contract and browser code
│   ├── lahg_render/       ✅ browser runtime
│   ├── lahg_server/       ✅ HTTP server
│   ├── lahg_database/     ✅ persistence, migrations
│   ├── lahg_database_postgres/  ✅ PostgreSQL driver
│   ├── lahg_language_server/    ✅ editor support for .lah files
│   ├── lahg_cli/                ✅ the lahg command
│   └── lahg_{ui,forms,validation,db,session,auth,cache,testing}/  ✅ official packages
├── apps/landing_page/     ✅ the website of LAHG
├── examples/              ✅ example apps
│   ├── todo_app/          ✅ used by e2e tests
│   ├── task_app/          ✅ components with `cycle`
│   ├── electronic_shop/   ✅ a shop with animations, a theme and a basket
│   ├── fullstack_app/     ✅ used by browser tests
│   └── library_app/       ✅ every official package
├── integration_test/      ✅ cross-package and browser tests
├── benchmarks/            ✅ measurements and their baselines
├── docs/                  ✅ this document and the guides
├── tools/                 ✅ release check, VS Code extension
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
| `language.dart` | operators, methods, attributes and styles of `.lah` expressions, used by the compiler on the server and by the runtime in the browser |

### lahg_compiler ✅

| Stage | File | Role |
| --- | --- | --- |
| Front-end | `src/jsx/{lexer,parser,ast}.dart` | source → tokens → AST |
| Optimizer | `src/optimizer/` | constant folding, dead code, static markup; `shakeModules` for whole applications |
| Middle-end | `src/jsx/interpreter.dart` | evaluate module (scope, hooks, islands) |
| Codegen | same emitter | HTML (escaped) + `data-lahg-*` + CSS |
| Assembly | `src/page.dart` | the document, head hoisting |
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

### lahg_dom ✅ (v1.6.0)

| Module | Role |
| --- | --- |
| `lib/lahg_dom.dart` | what components can do with elements, events, keys and the window, as plain Dart: the compiler checks against it, the language server completes from it |
| `lib/browser.dart` | the code that does it, used by `lahg_render` only |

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
| `src/page_styles.dart` | styles in the page or in files of their own |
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
| `sdk/`, `tool/build_sdk.dart` | the SDK: its manifest, finding it, packing it |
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

**The SDK** is a folder: `bin/lahg` with the libraries it loads, `packages/`, `docs/` and
`sdk.json`, which has the version, the platform and a SHA-256 of every file. The program
finds the folder from its own place; there is no variable to set. A project made with it
names the release in git in `pubspec.yaml`, the same for everybody, and the folder in
`pubspec_overrides.yaml`, which is not committed. The archive is the same for the same
source, Dart and platform; on macOS all but the program, into which Dart writes the random
name of a temporary folder.

**Versions are compared** before anything is compiled: generated programs use internal
interfaces of `lahg_server` and `lahg_cli`, so these and the command have to be of one
minor version.

**Dart code changes** start a new process next to the running one. It replaces
the old one only after it compiled. A change meanwhile drops the attempt. All
other files are read by the running server anyway, so for them it is enough to
check them and to tell the pages concerned.

---

## 4. Dependency architecture ✅

```text
lahg_core
   ↑
   ├── lahg_compiler ──► lahg_dom
   ├── lahg_render ──► lahg_dom
   ├── lahg_validation, lahg_cache
   ├── lahg_database ◄── lahg_database_postgres
   ├── lahg_server ──► lahg_compiler, lahg_database, lahg_validation, lahg_core
   │      ↑
   │      └── lahg_db, lahg_session, lahg_auth, lahg_forms, lahg_testing
   ├── lahg_language_server ──► lahg_compiler, lahg_dom, lahg_core
   └── lahg_cli ──► lahg_server, lahg_compiler, lahg_render, lahg_language_server

lahg_dom ──► nothing
lahg_ui ──► nothing

examples/todo_app ──► lahg_server, lahg_core, lahg_database, lahg_render
examples/task_app ──► lahg_server, lahg_database, lahg_ui, lahg_testing
examples/electronic_shop ──► lahg_server, lahg_testing
examples/library_app ──► lahg_server and the official packages
integration_test ──► all of the above
```

Enforced rules:

1. `lahg_core` has **no** `lahg_*` dependencies (verified by
   `integration_test` structural canary).
2. The compiler does not import the server.
3. The browser runtime does not import server implementation (it imports
   only `lahg_core`, which is pure Dart — safe under `dart compile js` —
   and `lahg_dom`, whose browser code nothing else imports).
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

Since v1.0.1 origins name the state cell itself, not a name, and components with state are
followed in the same way. Constants, destructuring, the results of hooks and what a context
provides each have an origin; reducers and functional updates are written out as one
expression. State cells and rows whose names clash get names of their own (`n_2`).

`LahgProject.check` finds the warnings without running the application: `tryPage` renders a
module with no props, where a missing list has one item, both sides of a condition on
missing data are rendered, and a component that fails is skipped.

### Islands inside of islands (v1.8.0)

An island has state of its own, and may use what belongs to those around it: their state,
and the items of their lists. `RenderContext.linkTo` gives each a name in every island on
the way (`n$`, `task$`), and `data-lahg-props` says what it stands for one island further
out. So expressions and handlers are written in terms of one island, as everywhere else.

The values are not in the page a second time. The browser fills them in when it binds the
outer island, which binds the inner ones (`_bindInner`). State is one value under two keys
then, as with `share`, so a change in either is one in both. An item is set again when its
row gets another one, and the inner island stays as it is.

The links are known only when all of an island is rendered, and its marker comes first. So
the markup of an inner island is collected before it is written; the outermost one is not.

### One language, two evaluators (v0.9.0)

An expression that reads state is evaluated on the server for the first page and in the
browser after that. The interpreter works on the syntax tree, the runtime on the text the
compiler printed (`src/jsx/print.dart`). What operators, methods, conversions and
attributes mean is in `package:lahg_core/language.dart`, which both use. Tests compare
several thousand expressions in both.

### Blocks (v0.9.0)

Conditions and lists are markup between comments, followed by `<template>`s for branches
that are not shown and for new rows. `_islandChild` in the interpreter decides for each
child of an island whether it becomes a bound text, a condition, a list or stays as it is;
branches and rows go through it again, so blocks nest in any way. Templates are rendered
as examples, where a method of a missing value gives nothing.

In the browser each island, shown branch and row is a *part*: it owns its effects and the
parts inside, and ending one ends all of them. Effects run oldest first, so a condition
ends what it shows before that would read values that are gone. `blocks_test.dart` does
random things to a page with many combinations and compares it with what the server
renders for the same state.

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
(`lahg_core/language.dart`) instead of having its own.

**Incremental compilation.** `ModuleGraph` knows the importers of each module. A
changed file drops itself and them from the cache. In production files are not
looked at again (`watchFiles: false`).

**Static files** keep their names in the output. The address with a digest exists
in `assets.json` only; the server resolves it and serves the file with
`immutable`. The address of an earlier build answers `404`: its content is gone,
and other content under that address would stay in caches. A page that was open
during an update therefore misses files it has not loaded yet until it is
reloaded. Styles are the exception: see below.

**Styles** are in the page while developing. `lahg build` also writes each imported
stylesheet of 4 KB or more to `styles/`, and `PageStyles` of the server decides per
request which form a page gets:

| Request | Styles |
|---|---|
| somebody opens the first page (`Sec-Fetch-Site` is not `same-origin`) | in the page, with a `prefetch` for each file |
| a link or a form of the site leads there | `<link rel="stylesheet">` |
| no `Sec-Fetch-*` headers, or not a navigation | in the page |
| the answer may be kept by a shared cache | in the page |
| a Content-Security-Policy without `'self'` for styles | in the page |

A linked stylesheet costs the first page a round trip, which is why it is not linked
there. The rules and their order are the same in every form. What stays in the page:
smaller stylesheets, `` css`…` `` templates, and files with `@import`, `@charset`,
`@namespace`, `image-set` or an address relative to the page. All forms have one weak
`ETag`, so a browser that has either is told `304`.

Style files are answered before any middleware runs: a page that is shown without
signing in needs them, too. The address of an earlier build answers with the
stylesheet of the same name, `no-cache`, so that a page that came from it has its
looks.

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

This is a vocabulary for tools that host components. The framework does not use it: on the
server a component is a function that is called once, and in the browser an island is bound
when it is hydrated and ended when its element leaves the page
(`lahg_render/lib/src/browser/islands.dart`).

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
  (`LAHG1001`–`LAHG1018`, `LAHG2001`–`LAHG2013`) with line/column — a separate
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
| Unit (core) | `packages/lahg_core/test` | `dart test` | errors, both lifecycles, all config domains, the language, plugins |
| Unit (compiler) | `packages/lahg_compiler/test` | harness executables | engine, facade, page assembly |
| Security (compiler) | `packages/lahg_compiler/test/security_test.dart` | harness executable | hostile data in every place of a page, recursion, size, broken source |
| Unit (render) | `packages/lahg_render/test` | harness executables | expressions, reactive core, reconciliation, building the runtime |
| Browser runtime | `packages/lahg_render/test/{runtime,hydration}_*_test.dart` | `dart test -p chrome`, `firefox`, `safari` | binding, events, swaps, RPC, focus, dialogs; memory (Chrome) |
| Unit (server) | `packages/lahg_server/test` | harness executables + `dart test` | server, accounts, HTTP and routing, what stays in memory |
| Same result | `integration_test/test/{expressions,blocks}_test.dart` | `dart test` | server and browser agree on expressions, and on a page after random actions |
| Browsers | `integration_test/test/browsers_test.dart` | `dart test` | a production build of `examples/library_app` in every installed browser |
| Public API | `integration_test/test/api_test.dart` | `dart test` | exports are those recorded in `integration_test/api/`, and documented |
| Fullstack (server) | `packages/lahg_server/test/{fullstack,session,example}_test.dart` | `dart test` | server functions, REST, validation, access, sessions, CSRF, services, examples |
| Unit (database) | `packages/lahg_database/test` | harness + `dart test` | driver contract, migrations, repositories |
| Unit (PostgreSQL) | `packages/lahg_database_postgres/test` | `dart test` | the same contract against a real server, pool, TLS settings |
| Browser | `integration_test/test/fullstack_test.dart` | `dart test` | `examples/fullstack_app` in Chrome on SQLite and PostgreSQL, user isolation, nothing of the server in the browser |
| Integration (server e2e) | `packages/lahg_server/test/integration.dart` | harness | boots `examples/todo_app` over HTTP |
| Unit (language server) | `packages/lahg_language_server/test` | `dart test` | analysis, completion, formatting, the protocol |
| Unit (CLI) | `packages/lahg_cli/test` | `dart test` | exit codes, configuration, watcher, browser channel, `dev`, `build`, `start`, every template |
| Browser (CLI) | `integration_test/test/cli_test.dart` | `dart test` | from `lahg create` through `dev`, `build` and `start` to `test`, in Chrome |
| Unit (optimizer, assets, streaming) | `packages/lahg_compiler/test/{optimizer,assets,streaming}_test.dart` | harness executables | each pass, output with and without, invalidation, CSS minifier, deferred content |
| Delivery (server) | `packages/lahg_server/test/{delivery,build_assets,page_styles}_test.dart` | `dart test` | gzip, `ETag`, `Cache-Control`, streaming, limits, health, JSON log |
| SDK | `integration_test/test/sdk_test.dart` | `dart test` | the packed SDK, through its program alone: verify, create, dev, build, start, in Chrome |
| Browser (production) | `integration_test/test/production_test.dart` | `dart test` | the output of `lahg build` in Chrome: split runtime, islands, streaming, caching, graceful stop |
| Unit (official packages) | `packages/lahg_{validation,cache,forms,db,session,auth,ui,testing}/test` | `dart test` | behavior, plugin lifecycle, settings, failures; forms and components also in Chrome |
| Compiler plugins, props | `packages/lahg_compiler/test/{plugins,props}_test.dart` | harness executables | every hook, positions in changed text, state behind props |
| Browser (ecosystem) | `integration_test/test/ecosystem_test.dart` | `dart test` | a production build of `examples/library_app` in Chrome |
| Documentation | `integration_test/test/docs_test.dart` | `dart test` | links, pages and programs in `docs/` |
| Performance | `benchmarks/` | `bin/benchmark.dart` | compared with a stored baseline by hand; CI only tests the arithmetic |
| Editor | `tools/lahg_vs_code_extension/test` | `node test/run.js` | the extension in VS Code; not part of CI |
| Integration (cross-package) | `integration_test/test` | `dart test` | config→server, compiler↔server, lifecycle, error propagation, API surface, acyclic canary |

Principles applied: deterministic (no network beyond loopback), no
execution-order dependence, real package interaction in integration
tests (no excessive mocking).

---

## 11. Development workflow ✅

```bash
dart run tools/check_release.dart --only lahg_server   # one package
dart run tools/check_release.dart --quick              # analysis, formatting, all tests
dart run tools/check_release.dart                      # what a release needs
```

Changelogs collect what the next version brings under `## Unreleased`. The last command
refuses that, `--unreleased` allows it.

The program finds packages and test files by itself. It ends with 0 when everything
passed, 1 when something failed and 3 when something could not be checked on this
computer. CI runs it for each package; [CONTRIBUTING.md](../CONTRIBUTING.md) has the
rules. The Dart SDK is pinned to `3.14.0`.

---

## 12. Milestone status summary

| Foundation item | Status |
| --- | --- |
| Monorepo structure | ✅ |
| Inter-package contracts | ✅ (`Disposable`, `FrameworkModule`, `FrameworkDiagnostic`) |
| Standardized error handling | ✅ (`FrameworkException` hierarchy + codes) |
| Application lifecycle | ✅ (state machine + `LahgServer` integration) |
| Component lifecycle | ✅ contracts; islands in the browser have their own |
| Configuration system | ✅ typed domains, validation, precedence |
| Unit testing | ✅ all packages |
| Integration testing | ✅ `integration_test/` + server e2e |
| CI/CD | ✅ GitHub Actions; publishes the website with each release |
| Architecture documentation | ✅ this file + root README |
| `lahg_cli` package | ✅ since v0.6.0 |
| SDK archives with checksums | ✅ since v1.0.0 |
| Deployment automation | not part of the framework; see [deployment](deployment.md) |

---

## 13. What is deliberately not there

* JavaScript of the application in the browser: components are evaluated on the server,
  and the runtime carries out what the compiler wrote into the page.
* Hot module replacement: `lahg dev` reloads pages.
* A dependency injection container and an ORM.
* Sessions, caches or limits shared between processes, except sessions in a database.
