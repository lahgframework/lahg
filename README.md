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

**1.2.0.** All packages have this version; use them from the same
release. What you can rely on is in [docs/api.md](docs/api.md#stability), what changed in the
[release notes](docs/release-notes-v1.2.0.md). Milestones so far:

* **v0.1.0 — Foundation:** shared contracts, configuration, lifecycle, CI.
* **v0.2.0 — Compiler & server-side rendering.**
* **v0.3.0 — Reactive rendering & hydration.**
* **v0.4.0 — HTTP server & routing.**
* **v0.5.0 — Fullstack integration:** server functions, validation, sessions,
  authorization, CSRF, migrations, PostgreSQL.
* **v0.6.0 — CLI & developer experience:** the `lahg` command, live reload,
  editor support.
* **v0.7.0 — Production optimization:** optimizing and incremental compilation,
  hashed and minified assets, compression, caching, streaming, health checks,
  structured logs, benchmarks.
* **v0.8.0 — Ecosystem & plugins:** plugins for the server,
  the compiler and the build; official packages for components, forms, validation,
  databases, sessions, sign-in, caching and testing.
* **v0.9.0 — Release candidate:** security review, one definition of the language for
  server and browser, tests in Chrome, Firefox and WebKit, a recorded public API, a
  repeatable release check.
* **v1.0.0 — Stable:** an SDK with checksums for each platform, versions that are checked,
  stable interfaces.
* **v1.0.1 — Corrections:** state behind hooks, constants and contexts in the browser;
  what cannot work there fails a strict build.
* **v1.0.2 — Corrections:** dialogs closed twice; the browser runtime after an update.
* **v1.1.0 — Code blocks:** `CodeBlock` in `lahg_ui`, and buttons that copy text.
* **v1.2.0 — Long lists:** `data-lahg-scroll-to` shows the current item of a list that scrolls.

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
│   ├── lahg_cli/                the lahg command
│   └── lahg_{ui,forms,validation,db,session,auth,cache,testing}/
│                                official packages, used where wanted
├── apps/landing_page/    the website of LAHG
├── examples/             example applications
│   ├── todo_app/         a list of tasks
│   ├── fullstack_app/    accounts, server functions, REST
│   └── library_app/      every official package and a plugin
├── integration_test/     cross-package and browser tests
├── benchmarks/           measurements, compared with stored baselines
├── docs/                 guides, API reference, architecture
├── tools/                release check, VS Code extension
└── .github/workflows/    CI pipeline
```

## Dependency graph

```text
lahg_core  (no LAHG dependencies — the graph root)
   ↑
   ├── lahg_compiler
   ├── lahg_render
   ├── lahg_validation, lahg_cache
   ├── lahg_database ◄── lahg_database_postgres
   ├── lahg_server ──► lahg_compiler, lahg_database, lahg_validation
   │      ↑
   │      └── lahg_db, lahg_session, lahg_auth, lahg_forms, lahg_testing
   ├── lahg_language_server ──► lahg_compiler
   └── lahg_cli ──► lahg_server, lahg_render, lahg_language_server
```

`lahg_ui` consists of `.lah` files and depends on nothing.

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
| `lahg_ui` | Accessible components: primitives, composites, design tokens |
| `lahg_forms`, `lahg_validation` | State, errors and sending of forms; rules for input |
| `lahg_db`, `lahg_session`, `lahg_auth` | Plugins for a database, sessions, signing in |
| `lahg_cache` | A cache for data, with tags |
| `lahg_testing` | Tests of components, servers, plugins and pages in Chrome |

[docs/ecosystem.md](docs/ecosystem.md) shows how to begin with the last five rows, and
[docs/plugins.md](docs/plugins.md) how to extend all of this.

## Quick start

```bash
dart install 'lahg_cli@{git: {url: https://github.com/lahgframework/lahg.git, path: packages/lahg_cli}}'
lahg create shop --template fullstack
cd shop && lahg dev
```

There is also an [SDK to download](docs/getting-started.md#install-the-command), which needs
no access to this repository.

[docs/getting-started.md](docs/getting-started.md) goes on from here. Commands and editor
setup are in the [lahg_cli README](packages/lahg_cli/README.md). To work on the framework
itself, see [CONTRIBUTING.md](CONTRIBUTING.md):

```bash
# resolve dependencies (per package — the monorepo has no root workspace)
cd packages/lahg_core && dart pub get && dart test
cd ../lahg_compiler && dart pub get && dart run test/engine.dart
cd ../lahg_server && dart pub get && dart run test/test.dart

# run the example app
cd ../../examples/todo_app && dart pub get && dart run main.dart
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
[examples/fullstack_app](examples/fullstack_app).

## Testing

```bash
# everything, the way a release is checked
dart run tools/check_release.dart           # --quick for analysis and tests only
dart run tools/check_release.dart --only lahg_compiler

# unit tests (package:test)
dart test                      # in lahg_core, lahg_database, lahg_language_server,
                               # lahg_cli, the official packages, integration_test

# package harnesses
dart run test/engine.dart      # lahg_compiler engine
dart run test/compiler_test.dart
dart run test/test.dart        # per-package harness
dart run test/auth_test.dart   # lahg_server auth
dart run test/integration.dart # lahg_server end-to-end (todo_app over HTTP)
dart run test/optimizer_test.dart  # lahg_compiler; also assets_test, streaming_test,
                               # props_test, hooks_test, plugins_test, security_test

# the browser runtime, in lahg_render
dart test -p chrome test/runtime_blocks_test.dart   # or -p firefox, -p safari

# cross-package Foundation tests
cd integration_test && dart test
```

`dart test` in `integration_test` drives `examples/fullstack_app` and `examples/library_app` in
Chrome. Set `LAHG_TEST_POSTGRES_URL` to include PostgreSQL there, in `lahg_db` and in
`lahg_database_postgres`; without it those tests are skipped.

How fast it is, and whether that got worse, is measured by
[benchmarks](benchmarks/README.md).

## CI

GitHub Actions (`.github/workflows/ci.yml`) runs `tools/check_release.dart` for each
package, the command on Linux and Windows, the browser runtime in Chrome, Firefox and
Safari, everything that needs PostgreSQL, a production build that has to come out the
same twice, and a check for known vulnerabilities. The Dart SDK is pinned to `3.14.0`.

## Documentation

| | |
|---|---|
| [Getting started](docs/getting-started.md) | from nothing to a page that calls the server |
| [The language](docs/language.md) | what `.lah` files can contain, and what works in the browser |
| [Server](packages/lahg_server/README.md) | routes, middleware, data, server functions, sessions, security |
| [Compiler](packages/lahg_compiler/README.md), [browser runtime](packages/lahg_render/README.md) | using them directly |
| [Command](packages/lahg_cli/README.md) | `lahg create`, `dev`, `build`, `start` … |
| [Ecosystem](docs/ecosystem.md) | official packages; [components](docs/components.md), [plugins](docs/plugins.md), [testing](docs/testing.md) |
| [Configuration](docs/configuration.md) | every setting |
| [Deployment](docs/deployment.md) | proxies, services, containers, more than one server |
| [Troubleshooting](docs/troubleshooting.md) | |
| [API and stability](docs/api.md) | what may change, and how |
| [Migration](docs/migration-v1.0.md), [release notes](docs/release-notes-v1.2.0.md) | |
| [Architecture](docs/architecture.md), [contributing](CONTRIBUTING.md) | for work on LAHG itself |

## License

[MIT](LICENSE).
