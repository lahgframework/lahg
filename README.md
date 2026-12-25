# LAHG

**LAHG** is an independent, modern fullstack web framework built in Dart.
It translates `.lah` files (JSX-like components and pages) into HTML,
CSS and declarative browser instructions — no React, Vue, Angular or
Svelte involved.

```lahg
function Counter(props, cycle) {
  const count = cycle.state(0);
  return <button onClick={() => count.update((n) => n + 1)}>
    Klik: {count.value}
  </button>;
}

export default Counter;
```

```dart
import 'package:lahg_server/lahg_server.dart';

Future<void> main() async {
  await LahgServer(root: 'app', port: 8080).start();
}
```

## Status

The compiler, render and server packages are at **0.4.0**; `lahg_core` and the
database packages at **0.1.0**. Framework milestones reached so far:

* **v0.1.0 — Foundation:** shared contracts, configuration, lifecycle, CI.
* **v0.2.0 — Compiler & server-side rendering.**
* **v0.3.0 — Reactive rendering & hydration.**
* **v0.4.0 — HTTP server & routing.**
* **v0.5.0 — Fullstack integration:** server functions, validation, sessions,
  authorization, CSRF, migrations, PostgreSQL.
* **v0.6.0 — CLI & developer experience:** the `lahg` command, live reload,
  editor support.
* **v0.7.0 — Production optimization (current, unreleased):** optimizing and
  incremental compilation, hashed and minified assets, compression, caching,
  streaming, health checks, structured logs, benchmarks.

See
[docs/architecture.md](docs/architecture.md) for what is *implemented* vs
*planned*.

## Monorepo layout

```text
lahg/
├── packages/
│   ├── lahg_core/        shared contracts: errors, lifecycle, config
│   ├── lahg_compiler/    .lah/.jsx → HTML + CSS + island state
│   ├── lahg_render/      browser runtime (Dart → JS), island engine
│   ├── lahg_server/      HTTP server, routing, RPC, auth
│   ├── lahg_database/    persistence, migrations (SQLite bundled)
│   ├── lahg_database_postgres/  PostgreSQL driver
│   ├── lahg_language_server/    editor support for .lah files
│   └── lahg_cli/                the lahg command
├── apps/todo_app/        example application
├── apps/fullstack_app/   example with accounts, server functions, REST
├── integration_test/     cross-package and browser tests
├── benchmarks/           measurements, compared with stored baselines
├── docs/                 architecture documentation
├── tools/                developer tooling (VS Code extension)
└── .github/workflows/    CI pipeline
```

## Dependency graph

```text
lahg_core  (no LAHG dependencies — the graph root)
   ↑
   ├── lahg_compiler
   ├── lahg_render
   ├── lahg_database ◄── lahg_database_postgres
   ├── lahg_server ──► lahg_compiler, lahg_database
   ├── lahg_language_server ──► lahg_compiler
   └── lahg_cli ──► lahg_server, lahg_render, lahg_language_server
```

Rules: `lahg_core` never depends on other LAHG packages; the compiler
never depends on the HTTP server; the browser runtime never depends on
server implementation. The graph is acyclic by construction and verified
by an integration test.

## Packages

| Package | Responsibility |
| --- | --- |
| `lahg_core` | `FrameworkException` hierarchy, `ApplicationLifecycle`, `ComponentLifecycle`, typed `FrameworkConfiguration`, `Disposable` / `FrameworkModule` contracts |
| `lahg_compiler` | Lexer → parser → AST → HTML codegen, CSS-in-JS, islands, `LahgCompiler` facade with structured `Diagnostic`s |
| `lahg_render` | Client runtime compiled to JS: island engine, hypermedia swap, RPC, `ServiceStub` |
| `lahg_server` | Routing, middleware, server functions, validation, sessions, authorization, CSRF, `LahgServer` with lifecycle |
| `lahg_database` | Async `Database` interface, SQLite driver, `Migrator`, `Repository` |
| `lahg_database_postgres` | PostgreSQL driver with a connection pool |
| `lahg_language_server` | Analysis, completion and formatting of `.lah` files; language server |
| `lahg_cli` | `lahg create`, `dev`, `build`, `start`, `test`, `analyze`, `format`, `doctor` |

## Quick start

```bash
dart install 'lahg_cli@{git: {url: https://github.com/fajarbesari/lahg.git, path: packages/lahg_cli}}'
lahg create shop --template fullstack
cd shop && lahg dev
```

Commands, configuration and editor setup are in the
[lahg_cli README](packages/lahg_cli/README.md). To work on the framework itself:

```bash
# resolve dependencies (per package — the monorepo has no root workspace)
cd packages/lahg_core && dart pub get && dart test
cd ../lahg_compiler && dart pub get && dart run test/engine.dart
cd ../lahg_server && dart pub get && dart run test/test.dart

# run the example app
cd ../../apps/todo_app && dart pub get && dart run main.dart
```

Calling the server from a page:

```dart
lahg.serverFunction(
  'greet',
  access: Access.public,
  input: Field.object({'name': Field.string(min: 1, max: 40)}),
  handler: (context, input) => 'Hello ${input['name']}!',
);
```

```jsx
<button onClick={() => rpc('greet', {name: name}, {data: setGreeting})}>Greet</button>
```

The handler never leaves the server. See the
[lahg_server README](packages/lahg_server/README.md#server-functions) and
[apps/fullstack_app](apps/fullstack_app).

## Testing

```bash
# unit tests (package:test)
dart test                      # in lahg_core, lahg_database, lahg_language_server,
                               # lahg_cli, integration_test

# package harnesses
dart run test/engine.dart      # lahg_compiler engine
dart run test/compiler_test.dart
dart run test/test.dart        # per-package harness
dart run test/auth_test.dart   # lahg_server auth
dart run test/integration.dart # lahg_server end-to-end (todo_app over HTTP)
dart run test/optimizer_test.dart  # lahg_compiler; also assets_test, streaming_test

# cross-package Foundation tests
cd integration_test && dart test
```

`dart test` in `integration_test` drives `apps/fullstack_app` in Chrome. Set
`LAHG_TEST_POSTGRES_URL` to include PostgreSQL there and in
`lahg_database_postgres`; without it those tests are skipped.

How fast it is, and whether that got worse, is measured by
[benchmarks](benchmarks/README.md).

## CI

GitHub Actions (`.github/workflows/ci.yml`) runs, per package: `dart
pub get` → `dart analyze` → tests, plus a repo-wide `dart format` gate,
a job with a PostgreSQL server and Chrome, and an end-to-end job that boots
`apps/todo_app` over HTTP. The Dart SDK is pinned to `3.14.0`.

## Documentation

* [docs/architecture.md](docs/architecture.md) — framework overview,
  contracts, lifecycle, errors, configuration, testing strategy.
* Package READMEs under `packages/*/README.md`.

## License

See repository.
