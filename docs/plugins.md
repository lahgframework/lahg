# Plugins

A plugin adds something to an application without the application knowing how: routes,
middleware, a service, new syntax, a check, a file in the build.

- [Using plugins](#using-plugins)
- [Writing one](#writing-one)
- [Settings](#settings)
- [Lifecycle](#lifecycle)
- [Server plugins](#server-plugins)
- [Compiler plugins](#compiler-plugins)
- [Build plugins](#build-plugins)
- [Errors](#errors)
- [Testing](#testing)
- [Publishing](#publishing)

## Using plugins

```dart
import 'dart:io';

import 'package:lahg_server/lahg_server.dart';
import 'package:lahg_session/lahg_session.dart';

PluginRegistry createPlugins() => PluginRegistry(environment: Platform.environment)
  ..register(SessionPlugin(), config: {'idleMinutes': 60});

LahgServer createApp() => LahgServer(root: '.', plugins: createPlugins());
```

`LahgServer` starts them before anything else and disposes them after the last request.

Plugins that change how pages are compiled, or take part in `lahg build`, are also
needed by the `lahg` command. Tell it where they are:

```yaml
# pubspec.yaml
lahg:
  plugins: lib/plugins.dart   # has PluginRegistry createPlugins()
```

The command then starts only compiler and build plugins, and what those require, so no
database or secret is needed to build. **Without this key, compiler plugins work only
while the application compiles its pages itself**, `lahg build` does not know of them.

## Writing one

```dart
import 'package:lahg_server/lahg_server.dart';

class Greeting extends LahgPlugin with ServerPlugin {
  @override
  PluginInfo get info => const PluginInfo(
    id: 'acme.greeting',
    version: '1.0.0',
    description: 'Says hello.',
  );

  @override
  PluginConfigSchema get configSchema => const PluginConfigSchema({
    'text': PluginSetting.string(defaultValue: 'Hello'),
  });

  @override
  void install(ServerExtensions server) => server.route(
    '/hello',
    handler: (request, params) => TextResult(config.string('text')),
  );
}
```

What it extends is said by what it mixes in: `ServerPlugin`, `CompilerPlugin`,
`BuildPlugin`, or several. A plugin without any of them can still acquire something
others use.

Three small ones to run: [a plugin](../packages/lahg_core/example/plugin.dart),
[for the server](../packages/lahg_server/example/server_plugin.dart),
[for the compiler](../packages/lahg_compiler/example/compiler_plugin.dart). A compiler
and build plugin of an application is
[house_rules.dart](../examples/library_app/lib/house_rules.dart).

## Settings

`PluginSetting.string`, `integer`, `boolean`, `strings` and `secret` take `required`,
`env`, and what fits their type (`allowed`, `min`, `max`, `defaultValue`). What the
application writes wins over the environment variable, which wins over the default.
They are checked in `register()`: unknown names, wrong types and missing values are
reported together, before anything runs.

A `secret` reads as `ServerOnly<String>`; its value appears in no message, log or page.

## Lifecycle

| Stage | What happens |
|---|---|
| `registered` | id, version and settings are valid |
| `initializing` | `initialize(context)` runs, after the plugins it `requires` |
| `active` | hooks may be called |
| `disposing` | what `context.onDispose` was given, last one first; then `dispose()` |
| `disposed` | may be initialized again |
| `failed` | `initialize` failed; everything acquired so far was released |

Plugins start in the order they were registered, except that those required come first,
and stop in reverse. If one fails, those already running are released and the
application does not start. If one fails to stop, the others still are, and then the
failure is reported.

```dart
import 'dart:async';

import 'package:lahg_core/lahg_core.dart';

class Ticker extends LahgPlugin {
  @override
  PluginInfo get info => const PluginInfo(
    id: 'acme.ticker',
    version: '1.0.0',
    description: 'Ticks.',
  );

  @override
  void initialize(PluginContext context) {
    final timer = Timer.periodic(
      const Duration(minutes: 1),
      (_) => context.log('tick'),
    );
    context.onDispose(timer.cancel); // also runs when starting fails later on
  }
}
```

`context.plugin<T>()` returns a plugin named in `requires`.

## Server plugins

`install(server)` adds things; they go away when the server stops.

| | |
|---|---|
| `use(middleware)` | around every request, **before** the application's middleware |
| `route(pattern, handler:)` | for what the application has no route, page or file for |
| `provide<T>(create, dispose:)` | a service; those of the application may use it |
| `onRequest(hook)`, `onResponse(hook)` | look at a request, change headers of the answer |
| `onError(handler)` | failures the application did not handle |

`onStart(app)` runs when all services exist, `onStop(app)` while they still do.

- A route of the application always wins over that of a plugin.
- Security headers, body and time limits of the framework cannot be switched off.
- `onResponse` does not run for what a handler writes to `request.response` itself.
- Middleware of the application, `cors()` for example, comes after that of plugins.

## Compiler plugins

For each module, in this order: `transformSource` changes the text, `transformModule`
the syntax tree, `check` reports problems. `transformStylesheet` runs for each imported
stylesheet, `transformDocument` for each finished page.

```dart
import 'package:lahg_core/lahg_core.dart';
import 'package:lahg_compiler/lahg_compiler.dart';

class Stamp extends LahgPlugin with CompilerPlugin {
  @override
  PluginInfo get info => const PluginInfo(
    id: 'acme.stamp',
    version: '1.0.0',
    description: 'Replaces @year by a year.',
  );

  @override
  void transformSource(SourceEditor source) =>
      source.replaceAll('@year', (_) => '2026');
}
```

- The same input must give the same result, whatever ran before. `lahg build` keeps
  results, and in development each text is transformed twice to find out.
- Errors are reported where the original text was, not in the changed one.
- Exports, `data-lahg-*` attributes and the hydration payload must survive; a plugin
  that removes them is stopped with a message.
- The editor and the language server do not run plugins: new syntax is an error there.
- They get modules of packages, too; `module.path` then starts with `package:`.

## Build plugins

`beforeBuild` may write files into the project. `processFile` changes one static file,
`finishFiles` adds, replaces or removes several, before they are minified and get their
final address. `afterBuild` runs when the new build is in place and gets a
`BuildSummary`. A failure in any but the last leaves the previous build as it was.

```dart
import 'package:lahg_server/lahg_server.dart';

class Robots extends LahgPlugin with BuildPlugin {
  @override
  PluginInfo get info => const PluginInfo(
    id: 'acme.robots',
    version: '1.0.0',
    description: 'Writes a robots.txt.',
  );

  @override
  void finishFiles(StaticFiles files, BuildContext build) =>
      files.writeText('/robots.txt', 'User-agent: *\nAllow: /\n');
}
```

## Errors

Every failure is a `PluginException` that names the plugin; `cause` is what it failed
with.

| Code | |
|---|---|
| `LAHG_PLUGIN1001` | id or version malformed, or made for another plugin contract |
| `LAHG_PLUGIN1002` | two plugins with one id |
| `LAHG_PLUGIN1003` | settings not valid |
| `LAHG_PLUGIN1004` | a required plugin is missing, or its version does not fit |
| `LAHG_PLUGIN1005` | plugins that require each other |
| `LAHG_PLUGIN1006`, `1007` | `initialize`, `dispose` failed |
| `LAHG_PLUGIN1008` | too late or too early for this |
| `LAHG_PLUGIN1009` | a hook failed or returned something unusable |

## Testing

```dart
import 'package:lahg_server/lahg_server.dart';
import 'package:lahg_session/lahg_session.dart';
import 'package:lahg_testing/lahg_testing.dart';
import 'package:test/test.dart';

void main() {
  test('starts, stops, starts again, and twice at once', () async {
    await checkPluginLifecycle(SessionPlugin.new);
  });

  test('refuses a setting that makes no sense', () {
    expect(
      () => PluginRegistry()
          .register(SessionPlugin(), config: {'idleMinutes': -1}),
      throwsA(isPluginException(PluginException.configuration)),
    );
  });
}
```

`serveFiles({...}, plugins: ...)` serves pages with plugins for one test.

## Publishing

A plugin is an ordinary Dart package.

- Begin the `id` with a name of yours: `acme.greeting`. `lahg.` is for this repository.
- Depend on `lahg_core` for settings and lifecycle, and on `lahg_compiler` or
  `lahg_server` only if you extend them.
- `requires: {'lahg.session': '0.1.0'}` accepts later versions with the same major
  number, before 1.0.0 the same minor number.
- `PluginInfo.apiVersion` is the plugin contract it was written for, now 1. A framework
  with another one refuses the plugin instead of failing somewhere later.
- Components in `lib/` can be imported as `package:<name>/<file>.lah`.
- Say in the README which settings, environment variables, routes and headers it adds.
