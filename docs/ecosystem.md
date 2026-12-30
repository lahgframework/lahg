# Packages and plugins

What comes with LAHG besides the framework itself, and how to begin with it.

- [Getting started](#getting-started)
- [Official packages](#official-packages)
- [Plugins](plugins.md): using, writing, testing and publishing them
- [Components](components.md): using `lahg_ui`, composing, styling, accessibility
- [Services](services.md): repository, service and server functions, other Dart packages
- [Testing](testing.md)
- [Migrating from v1.x](migration-v2.0.md), [from v0.9](migration-v1.0.md), [from v0.8](migration-v0.9.md), [from v0.7](migration-v0.8.md)
- [API reference](api.md)
- [Architecture](architecture.md)

## Getting started

An application takes the packages it uses and no others. They are not on pub.dev; name
their folder, or the git repository, like `lahg create` does for `lahg_server`:

```yaml
# pubspec.yaml
dependencies:
  lahg_server:
    git: {url: https://github.com/lahgframework/lahg.git, path: packages/lahg_server}
  lahg_ui:
    git: {url: https://github.com/lahgframework/lahg.git, path: packages/lahg_ui}
```

Then import what they contain. In a page:

```jsx
import Button from 'package:lahg_ui/primitives/button.lah';

function Home() {
  return <main><h1>Hello</h1><Button href="/start">Start</Button></main>;
}
export default Home;
```

In Dart, some packages bring a plugin. Plugins are registered in one place:

```dart
import 'dart:io';

import 'package:lahg_auth/lahg_auth.dart';
import 'package:lahg_db/lahg_db.dart';
import 'package:lahg_server/lahg_server.dart';
import 'package:lahg_session/lahg_session.dart';

PluginRegistry createPlugins() => PluginRegistry(environment: Platform.environment)
  ..register(
    DatabasePlugin(migrations: (dialect) => [
      Migration.run('0001_users', AuthSchema.create),
      DatabaseSessionStore.migration('0002_sessions'),
    ]),
  )
  ..register(
    SessionPlugin(store: (app) => DatabaseSessionStore(app.read<Database>())),
  )
  ..register(
    AuthPlugin(providers: (app) => [PasswordProvider(app.read<AuthService>())]),
    config: {'protect': ['/account']},
  );

LahgServer createApp() => LahgServer(
  root: '.',
  views: 'views',
  plugins: createPlugins(),
  routes: (app) => app.provide<AuthService>(
    (app) => AuthService(
      app.read<Database>(),
      secret: Platform.environment['APP_SECRET']!,
    ),
  ),
);
```

With `DATABASE_URL=sqlite:app.db` this application has accounts, sessions and a guarded
page. [examples/library_app](../examples/library_app) is a complete one with every package.

## Official packages

| Package | What for | Plugin | Example |
|---|---|---|---|
| [lahg_ui](../packages/lahg_ui) | components | | [gallery](../packages/lahg_ui/example/gallery.dart) |
| [lahg_forms](../packages/lahg_forms) | state, errors and sending of forms | | [sign_up](../packages/lahg_forms/example/sign_up.dart) |
| [lahg_validation](../packages/lahg_validation) | checking input | | [sign_up](../packages/lahg_validation/example/sign_up.dart) |
| [lahg_db](../packages/lahg_db) | a database: connecting, migrating, health | `lahg.db` | [notes](../packages/lahg_db/example/notes.dart) |
| [lahg_session](../packages/lahg_session) | sessions of browsers | `lahg.session` | [visits](../packages/lahg_session/example/visits.dart) |
| [lahg_auth](../packages/lahg_auth) | signing in and out, guarding pages | `lahg.auth` | [accounts](../packages/lahg_auth/example/accounts.dart) |
| [lahg_cache](../packages/lahg_cache) | remembering what is expensive | | [reports](../packages/lahg_cache/example/reports.dart) |
| [lahg_testing](../packages/lahg_testing) | tests of all of this | | |

Run an example from the folder of its package: `dart pub get`, then
`dart run example/<name>.dart`. Each README has the settings and errors.

What each of them leaves to others:

- `lahg_auth` finds out who somebody is; `lahg_session` remembers it. Neither has
  cryptography of its own: passwords are hashed by `AuthService` in `lahg_server`.
- `lahg_db` sets up what `lahg_database` contains. There is no ORM.
- `lahg_forms` uses the same `Field` rules as server functions, and `useState` for its
  state. It does not need `lahg_ui`, nor the other way round.
- `lahg_cache` is not used by any other package.
