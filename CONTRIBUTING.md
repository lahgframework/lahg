# Contributing

## Set up

Dart 3.14 or newer, Chrome for tests in the browser, Docker if you want to test PostgreSQL.
There is no workspace: resolve each package you work on.

```bash
git clone https://github.com/lahgframework/lahg.git
cd lahg/packages/lahg_compiler
dart pub get
```

[docs/architecture.md](docs/architecture.md) explains what is where.

## Rules

- **Independent.** No frontend framework from elsewhere, and no
  JavaScript written by hand: what runs in the browser is Dart. A new dependency needs a
  reason.
- **One direction.** `lahg_core` depends on no other package, the compiler not on the
  server, the browser runtime not on server code. A test checks this.
- **Server and browser agree.** Both evaluate expressions; operators, methods and
  attributes live in `lahg_core/lib/language.dart` for that reason. Change them there.
- **A fix comes with the test that failed before it.** For a security fix that is without
  exception.
- **Say it when something cannot work.** A warning or an error that names the place, not
  silence.
- **Do not break the public API** without need; see
  [stability](docs/api.md#stability). `integration_test/api/` records it, and a change shows
  up in the diff.

## Test

| Where | How |
|---|---|
| `lahg_compiler` | `dart run test/engine.dart` and the other files in `test/` |
| `lahg_render` | `dart run test/test.dart`; in browsers `dart test -p chrome test/runtime_*_test.dart`, also with `-p firefox` |
| `lahg_server` | `dart run test/test.dart`, `dart test test/<name>_test.dart` |
| `integration_test` | `dart test`: every package together, in real browsers |
| everything else | `dart test` |

Tests that need PostgreSQL are skipped unless `LAHG_TEST_POSTGRES_URL` names a database, such as
`postgres://postgres:lahg@127.0.0.1:5432/postgres`. Without Chrome the tests in it are skipped;
with `LAHG_REQUIRE_BROWSER=1`, as in CI, they fail.

Before a pull request:

```bash
dart run tools/check_release.dart --quick   # analysis, formatting, tests
```

Without `--quick` it checks what a [release](#release) needs. `--only
lahg_compiler,tests` runs a part.

When you change exports, update their record and say why:

```bash
cd integration_test && LAHG_UPDATE_API=1 dart test test/api_test.dart
```

Code is formatted with `dart format` and free of analyzer messages. Every exported name has
a doc comment. Comments say why, not what.

## Commits and pull requests

Branch from `master`. Begin the subject with `feat:`, `fix:`, `docs:`, `test:` or
`refactor:`. Describe in the pull request what was wrong, how to see it, and what changes
for applications. Add a line to `CHANGELOG.md` of the package, and to the
[migration guide](docs/migration-v1.0.md) if somebody has to change code. What people who use
LAHG can see goes into `docs/`, in English. The website,
`apps/landing_page/content/docs/`, is a short guide in Indonesian: change it when something it
shows changes, or when every developer needs what is new.

## Performance

[benchmarks/README.md](benchmarks/README.md) shows how to compare two versions. Do not claim
an improvement without numbers from there.

## Release

1. `dart run tools/check_release.dart` ends with exit code 0, on a clean checkout. CI runs
   the same steps on Linux and Windows and tests Chrome and Firefox. Safari and the SDK
   for macOS are in the workflow "macOS", which you start by hand: often no machine comes
   for it. Say in the release notes when it did not run.
2. Compare the benchmarks with the last baseline and store a new one.
3. Versions, changelogs and release notes agree. All packages have the same version. The
   changelog in [README.md](README.md) begins with it too, in a line or two that say what is new,
   and the website names no other version. `--only versions` checks all of that.
4. Tag the commit `v<version>`: projects made with the SDK name this tag.
5. Attach the SDK archives and their checksums to the release on GitHub. The CI run of the
   tagged commit has them, built and tested on each platform (job `sdk`). Nothing is
   published to pub.dev.
6. Publishing the release also publishes the
   [website](apps/landing_page/README.md#publishing), from the tag.

Build an SDK for the platform you are on with

```bash
cd packages/lahg_cli && dart run tool/build_sdk.dart   # into build/sdk/
```

A failed check blocks the release. It is fixed, not skipped.
