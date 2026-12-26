# lahg_auth

Signing in and out of a LAHG application. Password hashing, accounts and access
rules are part of [`lahg_server`](../lahg_server); this package adds providers, a
guard for pages, and a plugin with the routes a login form needs. It stores nothing:
sessions come from [`lahg_session`](../lahg_session).

```dart
import 'package:lahg_auth/lahg_auth.dart';

plugins
  ..register(SessionPlugin(store: ...))
  ..register(
    AuthPlugin(providers: (app) => [PasswordProvider(app.read<AuthService>())]),
    config: {'protect': ['/account', '/account/*']},
  );
```

The page with the form is yours. It posts to `/login`:

```jsx
function Login({ query, csrfToken }) {
  return (
    <form method="post" action="/login">
      {query.problem && <p role="alert">That did not work.</p>}
      <input type="hidden" name="_csrf" value={csrfToken} />
      <input type="hidden" name="next" value={query.next} />
      <label htmlFor="email">Email</label>
      <input id="email" name="email" type="email" autocomplete="username" />
      <label htmlFor="password">Password</label>
      <input id="password" name="password" type="password" autocomplete="current-password" />
      <button>Sign in</button>
    </form>
  );
}
```

`LoginForm` from `lahg_ui` is such a form. A plain form keeps the password out of the
page's state.

## Who is signed in

`context.principal`, or `null`. What they may do is an `Access` rule:
`Access.authenticated`, `Access.role('admin')`, `Access.where(...)`, given to server
functions as `access:` and to routes with `authorize(...)`.

`requireSignIn()` is middleware for pages: visitors without a session go to the login
page and come back afterwards; everything that is not a page load gets `401`. Guarding
a page does not guard its data, so server functions need their `access` as well.

## Settings (`lahg.auth`)

| Setting | Default | |
|---|---|---|
| `loginPage` | `/login` | your page |
| `home` | `/` | after signing in or out |
| `loginPath`, `logoutPath` | `/login`, `/logout` | take `POST` |
| `protect` | `[]` | paths for signed-in visitors |

`protect` compares the address of the page that would be shown, whatever spelling the
request used. `/account/*` does not include `/account`.

A form that fails goes back to `loginPage` with `?problem=`:
`invalid_credentials`, `validation_error`, `too_many_attempts`, `unknown_provider`,
`busy`. A JSON body gets `{"id": ...}` or an error as JSON.

## Providers

`PasswordProvider(authService)` checks email and password. `CheckedBy` wraps a
function; anything bigger implements `AuthProvider`:

```dart
CheckedBy(
  'code',
  credentials: Field.object({'phone': Field.string(), 'code': Field.string()}),
  account: 'phone',
  verify: (context, input) => codes.redeem(input['phone'], input['code']),
)
```

`verify` returns a `Principal`, or `null` for wrong credentials. Do not reveal whether
the account exists, neither by an error nor by answering faster. A form chooses among
several providers with a field `provider`.

There is no provider for OAuth or OpenID Connect.

## Security

- After 10 attempts in 15 minutes for one account from one address, further ones get
  `too_many_attempts`. Counts are per process. Behind a proxy all visitors share an
  address.
- `next` is followed only within this site.
- Requests from other sites cannot sign anybody in or out.
- Signing in changes the session's identifier.

## Without the plugin

```dart
final auth = Auth([PasswordProvider(service)]);
await auth.login(context, {'email': email, 'password': password});
await auth.logout(context);
```

`dart run example/accounts.dart` is an application with accounts.
