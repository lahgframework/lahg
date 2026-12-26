# lahg_session

Browser sessions as a plugin. The sessions are those of
[`lahg_server`](../lahg_server); this package sets them up from checked settings
and adds typed values. It knows nothing about passwords; for signing in see
[`lahg_auth`](../lahg_auth).

```dart
import 'package:lahg_session/lahg_session.dart';

plugins.register(
  SessionPlugin(store: (app) => DatabaseSessionStore(app.read<Database>())),
  config: {'idleMinutes': 60},
);
```

Every request then has a `context.session`:

| | |
|---|---|
| `session['cart']`, `set('cart', value)` | read, change (`null` removes) |
| `signIn(principal)`, `signOut()` | see `lahg_auth` |
| `rotate()` | a new identifier, before something sensitive |
| `csrfToken` | for plain forms; pages get it as the prop `csrfToken` |

A visitor gets a session, and a cookie, with the first change. Await changes before
answering.

## Typed values

```dart
const cart = SessionKey<List<Object?>>('cart');
const notice = SessionKey<String>('notice');

await context.session.write(cart, ['apple']);
context.session.read(cart);            // ['apple']; null if it is something else
await context.session.take(notice);    // reads and removes: for one page only
```

Values are JSON; other types need `encode` and `decode`.

## Settings (`lahg.session`)

| Setting | Environment | Default |
|---|---|---|
| `lifetimeHours` | `SESSION_LIFETIME_HOURS` | 168 (a week) |
| `idleMinutes` | `SESSION_IDLE_MINUTES` | 1440 (a day) |
| `secure` | `SESSION_SECURE` | `true` |
| `sameSite` | | `lax`, or `strict`, `none` |
| `cookieName` | | `__Host-lahg`; `lahg_session` when not secure |
| `trustedOrigins` | | `[]`: origins that may send forms here |
| `csrfExempt` | | `[]`: paths without session and CSRF check, `/hooks/*` |

The server does not start with settings that would not be safe: `secure: false` in
production, or a wildcard among the origins.

## Security

- The cookie holds a random identifier and nothing else. It is `HttpOnly`, `Secure`
  and `SameSite=Lax` unless changed. Stores see only its SHA-256.
- Signing in and out replaces the identifier.
- Everything but `GET`, `HEAD` and `OPTIONS` needs to come from this site, and within
  a session to carry its CSRF token. LAHG pages send it by themselves.

## Stores

| | |
|---|---|
| none given | in memory: for development. Production logs a warning |
| `DatabaseSessionStore(database)` | table from `DatabaseSessionStore.migration(id)` |
| your own | implement `SessionStore`; `update` must be atomic |

`context.read<Sessions>().endAllOf(userId)` signs somebody out everywhere.
`loadPrincipal` looks the user up on every request, so changed roles apply at once.

The plugin's middleware runs before the application's own, `cors()` included. Use
either the plugin or `lahg.useSessions`, not both.
