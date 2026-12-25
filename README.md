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

The compiler, render and server packages are at **0.4.0**; `lahg_core` and
`lahg_database` at **0.1.0**. Framework milestones reached so far:

* **v0.1.0 — Foundation:** shared contracts, configuration, lifecycle, CI.
* **v0.2.0 — Compiler & server-side rendering.**
* **v0.3.0 — Reactive rendering & hydration.**
* **v0.4.0 — HTTP server & routing (current).**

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
│   └── lahg_database/    pluggable persistence (SQLite bundled)
├── apps/todo_app/        example application
├── integration_test/     cross-package Foundation tests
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
   ├── lahg_server ──► lahg_compiler, lahg_database
   └── lahg_cli       (planned)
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
| `lahg_server` | File-based routing, middleware, RPC registry, auth, `LahgServer` with lifecycle |
| `lahg_database` | Async `Database` interface + bundled SQLite driver |

## Quick start

```bash
# resolve dependencies (per package — the monorepo has no root workspace)
cd packages/lahg_core && dart pub get && dart test
cd ../lahg_compiler && dart pub get && dart run test/engine.dart
cd ../lahg_server && dart pub get && dart run test/test.dart

# run the example app
cd ../../apps/todo_app && dart pub get && dart run main.dart
```

## Testing

```bash
# unit tests (package:test)
dart test                      # in lahg_core, integration_test

# package harnesses
dart run test/engine.dart      # lahg_compiler engine (150 checks)
dart run test/compiler_test.dart
dart run test/test.dart        # per-package harness
dart run test/auth_test.dart   # lahg_server auth
dart run test/integration.dart # lahg_server end-to-end (todo_app over HTTP)

# cross-package Foundation tests
cd integration_test && dart test
```

## CI

GitHub Actions (`.github/workflows/ci.yml`) runs, per package: `dart
pub get` → `dart analyze` → tests, plus a repo-wide `dart format` gate
and an end-to-end job that boots `apps/todo_app` over HTTP. The Dart SDK
is pinned to `3.14.0`.

## Documentation

* [docs/architecture.md](docs/architecture.md) — framework overview,
  contracts, lifecycle, errors, configuration, testing strategy.
* Package READMEs under `packages/*/README.md`.

## License

See repository.
