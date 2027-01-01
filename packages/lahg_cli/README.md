# lahg_cli

The `lahg` command: creates, develops, builds, runs, tests and checks lahg
applications.

## Installation

Needs the [Dart SDK](https://dart.dev/get-dart), 3.14 or newer.

```console
dart install 'lahg_cli@{git: {url: https://github.com/lahgframework/lahg.git, path: packages/lahg_cli}}'
```

Or unpack the [SDK](../../docs/getting-started.md#install-the-command), which has the
command and all packages.

From a checkout of this repository, name the folder instead:

```console
dart install 'lahg_cli@{path: /path/to/lahg/packages/lahg_cli}'
```

`dart install` compiles the command, so it starts at once. It prints the folder
to add to the `PATH`, unless it is there already.

A project depends on `lahg_cli` itself, so `dart run lahg_cli:lahg dev` works
inside of one without any installation.

## Quick start

```console
lahg create shop --template fullstack
cd shop
lahg dev
```

## Commands

| Command | What it does |
|---|---|
| `lahg create <name>` | creates an application |
| `lahg dev` | runs it, and keeps it up to date while you edit |
| `lahg build` | builds it for production |
| `lahg start` | runs what was built |
| `lahg test` | runs its tests |
| `lahg analyze` | checks `.lah` files without running anything |
| `lahg format` | formats `.lah` files |
| `lahg migrate` | turns `.jsx` files and `.html` pages of LAHG 1.x into `.lah` files |
| `lahg doctor` | checks the installation and the project |
| `lahg sdk info`, `verify`, `use` | shows and checks the installed SDK, makes a project use it |
| `lahg language-server` | serves an editor (LSP over standard input and output) |

`lahg help <command>` lists the options. For all commands: `--version`,
`--verbose` (`-v`) and `--quiet` (`-q`, only warnings and errors), before the
name of the command; `--verbose` also after it, except for `lahg test`.

### The SDK

`lahg` of an SDK writes projects whose `pubspec.yaml` names the release in git and whose
`pubspec_overrides.yaml` names the folder of the SDK on this computer. The second file is
in `.gitignore`. Run `lahg sdk use` in the project

- after cloning it,
- after adding another lahg package to `pubspec.yaml`,
- after unpacking a newer SDK; change `ref` in `pubspec.yaml` as well.

It writes the file again and runs `dart pub get`. A `pubspec_overrides.yaml` you wrote
yourself is left alone.

### Exit codes

| Code | Meaning |
|---|---|
| 0 | success |
| 1 | failure |
| 2 | invalid arguments |
| 3 | invalid project or configuration |
| 4 | the application does not compile |
| 5 | something is missing or in the way: the SDK, a dependency, a port in use |

`lahg test` and `lahg start` pass on the exit code of the program they run.

### lahg create

```console
lahg create <name> [--template minimal|ssr|fullstack|api] [--entry <page>]
            [--no-pub] [--lahg-path <folder>]
```

| Template | |
|---|---|
| `minimal` (default) | one page |
| `ssr` | pages rendered from data, shared components, a dynamic route, a 404 page |
| `fullstack` | an interactive component, server functions, a SQLite database |
| `api` | a JSON API without pages |

`--entry` names the page at `/`: with `--entry dashboard` it is `views/dashboard.lah`, without
it `views/home.lah`. The name is in `lib/app.dart`, as `entry`; to change it later, change it
there and rename the file.

The name must be a valid Dart package name (`my_app`). It may be a path; the last
part is the name. An existing folder is only used when it is empty: no file is
ever overwritten.

The lahg packages are not on pub.dev. The project gets them from where the
command was installed from: the same git commit, or the same folder. To use a
checkout instead, name it with `--lahg-path`.

`--no-pub` skips `dart pub get`.

### lahg dev

```console
lahg dev [--host <address>] [--port <number>] [--open]
```

What happens when a file changes:

| Change | Effect |
|---|---|
| `.lah` | pages made of it reload |
| `.css` | the styles are replaced, the page stays as it is |
| static files | all pages reload |
| Dart code | the application is compiled and restarted, then all pages reload |
| `pubspec.yaml` | the configuration is read again and the application restarted |

This is live reload, not hot module replacement: a page that reloads loses the
state of its components, and a restart what the application kept in memory.

New Dart code is compiled while the old version goes on serving. If it does not
compile, the old version stays.

Problems appear in the terminal and over the page, with the file, line and
source, and disappear when they are fixed. An application that cannot start at
all is replaced by a page saying why, on the same address. Only positions the
compilers report are shown; there are no source maps, so an error in the browser
names the place in `lahg.js`.

Not watched: `build/`, `test/`, hidden folders, `node_modules` and temporary
files of editors. Folders outside of the project can be added with `watch`.

The connection to the browser (`/_lahg/dev/…`) exists under `lahg dev` only. It
carries source code, so it is refused to other sites and to host names that are
not this computer's. With `--host 0.0.0.0` everyone on the network can see
your errors, and with them parts of your source.

### lahg build

```console
lahg build [--out-dir <folder>] [--strict] [--no-minify] [--source-maps]
           [--no-cache] [--clear-cache] [--report <file>]
```

All `.lah` files are checked first; with `--strict`, warnings fail the build too. Code that is
neither LAH nor Dart is [an error](../../docs/language.md#only-lah-and-dart). The output:

```text
build/
  lahg.json         what is in here; read by `lahg start`
  assets.json       static files, their addresses and sizes
  lahg.js           browser runtime (when there are pages)
  islands.js        its code for islands, when loading that later pays
  bin/server[.exe]  the application, compiled
  lib/              native libraries it needs, such as SQLite
  app/              pages, components, styles and static files
```

- The folder is complete: running it needs neither the project nor the Dart SDK.
  It runs on the operating system and processor it was built on.
- Pages are rendered per request, so their source is in `app/`. The server never
  sends it to anyone.
- Static files are copied if the server would serve them. Hidden files such as
  `.env` are not.
- Nothing of `lahg dev` is in it.
- The output is checked before it is put in place, as a whole. A failed build
  leaves the previous one alone. A folder `lahg build` did not make is never
  replaced.
- The same source gives the same files, byte for byte.

What is optimized; each part can be turned off in the
[configuration](#configuration):

| | |
|---|---|
| Unused modules | Modules, components and declarations no page can reach are left out. Whatever the application's Dart code mentions by name stays, and nothing is removed when it puts file names together. |
| Addresses | `/style.css` becomes `/style.3f2a….css` in pages, stylesheets and `lahg.asset('/style.css')`. Such an address is cached for a year; it changes with the content. The files keep their names, and the plain address works too. |
| Styles | Minified. The result was compared with the original in Chrome for five large style libraries. |
| Browser runtime | Minified by `dart compile js`. When some page has no islands, or only ones that wait (`data-lahg-hydrate`), the code for islands is a script of its own. Other pages would only make one request more, so then it stays one script. |

Your own `.js` files are copied as they are: there is no JavaScript minifier for
them here. Addresses scripts put together themselves are not rewritten.

A warning names files that modules load but `public/` does not have.

**Cache.** The compiled server and browser runtime are kept in
`.dart_tool/lahg/cache/` and used again when the SDK, the packages and the Dart
code are the same, judged by content. A damaged entry is made again, and builds
may run at the same time. Projects with a build hook of their own always compile
the server, because what a hook reads is not known. `--clear-cache` empties it.

**Report.** `--report build-report.json` writes the sizes of scripts and styles,
raw and compressed, each asset with its address, the modules left out, and how
long each step took.

**Source maps.** With `--source-maps` those of the browser runtime are published
next to it. They show framework code, not the application's.

Other files the application opens by itself are not copied. Paths are relative
to the folder it is started in.

### lahg start

```console
lahg start [--host <address>] [--port <number>] [--out-dir <folder>]
```

Runs the build with `LAHG_ENV=production`. Without one it says so and ends; it
never falls back to development. Ctrl+C lets open requests finish.

The server reads its [settings](../lahg_server/README.md#production) from the
environment: `LAHG_LOG_FORMAT=json`, `LAHG_HEALTH_CHECKS=true` and others.

On a machine without `lahg`, start `bin/server` yourself; `LAHG_HOST` and
`LAHG_PORT` work there too.

### lahg test

```console
lahg test [arguments of "dart test"]
```

Runs `dart test` with `LAHG_ENV=test`. All arguments are passed on.

### lahg analyze, lahg format

```console
lahg analyze [--strict] [--json]
lahg format [--check] [files or folders]
```

`format` corrects indentation, trailing space and blank lines; it does not break
or join lines. With `--check` it changes nothing and fails when something is not
formatted.

### lahg migrate

```console
lahg migrate [--check]
```

Since 2.0, LAHG accepts LAH and Dart only. This command renames `.jsx` files to `.lah`, writes
`.html` pages as `.lah` pages, and changes the imports and the paths in Dart that name them. A
page is changed only if the result is without errors. What it cannot do, such as replacing a
script, it lists, and ends with 1. With `--check` it changes nothing and ends with 1 when there
is something to do. See [From v1.x to v2.0](../../docs/migration-v2.0.md).

### lahg doctor

Checks the SDK, the configuration, the dependencies, the source and the port, and
says what to do about each problem. It changes nothing and does not use the
network. Outside of a project it only checks the installation.

An SDK takes the place of the lahg packages on your computer only. When `pubspec.yaml` names
a release of another minor version, others would get that one, so `doctor`, `dev` and
`build` stop: write the new `ref` there.

## Configuration

In `pubspec.yaml`. Everything is optional; these are the defaults:

```yaml
lahg:
  entry: bin/server.dart   # the program that starts the LahgServer
  root: .                  # folder of views, components and public files
  views: views             # pages, relative to root
  public: public           # static files, relative to root
  output: build            # where `lahg build` writes
  strict: false            # treat warnings as errors in `build` and `analyze`
  watch: []                # more folders for `lahg dev`, such as ../shared
  minify: true             # `lahg build`: shorten styles and the browser runtime
  treeShaking: true        # … leave out what no page uses
  codeSplitting: true      # … load the code for islands separately where it pays
  assetHashing: true       # … addresses that change with the content
  compilationCache: true   # … reuse what earlier builds compiled
  sourceMaps: false        # … publish source maps of the browser runtime
  plugins: lib/plugins.dart  # no default: the file with createPlugins()
  # host: localhost        # without these two, what the application says
  # port: 8080
```

A wrong or unknown setting is an error that names it. Paths must stay inside the
project, except for `watch`.

`plugins` names a Dart file with `PluginRegistry createPlugins()`, the plugins of the
application. `dev`, `build` and `analyze` run those that extend the compiler or the
build, in a process of their own. See the [guide](../../docs/plugins.md).

`host`, `port` and `strict` can be set in several places. The first one wins:

1. the command line (`--host`, `--port`, `--strict`)
2. the environment (`LAHG_HOST`, `LAHG_PORT`, `LAHG_COMPILER_STRICT`)
3. `pubspec.yaml`
4. what the application passes to `LahgServer`

`LAHG_OPEN_BROWSER=true` is the same as `lahg dev --open`. `LAHG_ENV` is
`development`, `test` or `production` depending on the command, unless you set
it.

`views` and `public` must be the ones the application passes to `LahgServer`;
`lahg dev` warns when they differ. The application itself needs nothing special:
the commands supply the browser runtime, so there is no need for `ClientRuntime`.

## Editors

[The VS Code extension](../../tools/lahg_vs_code_extension) shows problems while
you type, completes names and writes tags with the attributes they need, jumps to definitions
and formats. Other editors can
run `lahg language-server` for `.lah` files; see
[lahg_language_server](../lahg_language_server).

## Troubleshooting

**`lahg` is not found.** Add the folder `dart install` printed to the `PATH` and
open a new terminal.

**The first `lahg dev` takes long.** It compiles the browser runtime once, into
`.dart_tool/lahg/`.

**"cannot tell where the lahg packages are".** The command was not installed in one
of the ways above. Use `--lahg-path`.

**The port is in use.** Something else is running there, perhaps another
`lahg dev`. Stop it or use `--port`; `--port 0` takes any free one.

**A change is not noticed.** `lahg dev --verbose` lists the folders it watches.
Files outside of the project need `watch`.

**"the previous build cannot be replaced".** On Windows a running program cannot
be replaced. Stop `lahg start` first.

**Anything else.** Run `lahg doctor`, then the command again with `--verbose`.

## Tests

```console
dart test
```

The whole way from `lahg create` to production, in a browser, is
`integration_test/test/cli_test.dart`; what a production build does there,
`integration_test/test/production_test.dart`.
