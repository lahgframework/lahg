# lahg_server

Renders lahg pages and serves them over HTTP with **three-layer routing** —
built on top of [`lahg_compiler`](../lahg_compiler) (the engine + `.lah`
page assembler) and [`lahg_render`](../lahg_render) (the browser runtime).

Routing is resolved in this order:

1. **code-first** — routes you register in Dart (`..get`, `..post`,
   `..redirect`, `..group`) — highest precedence,
2. **declared in the page file** — `export const route = '/x';` inside a
   `.lah` file, so the URL never depends on where the file lives,
3. **file-based fallback** — every remaining `*.lah` / `*.html` page under
   `views/` becomes a route named after its path. No manual registration
   needed for ordinary pages.

```dart
import 'package:lahg_server/lahg_server.dart';

Future<void> main() async {
  await LahgServer(
    root: 'app',
    port: 1234,
    views: 'views', // pages live in app/views/
    routes: (lahg) {
      // Code-first: wins over declared and file-based routes.
      lahg.get('/tentang', file: 'views/tentang.lah');
      lahg.post('/masuk', handler: (request, params) => JsonResult('ok'));
      lahg.redirect('/beranda', to: '/');
      lahg.group('/admin', (a) => a.get('/dashboard', file: 'views/admin/home.lah'));
    },
  ).start();
}
```

Page files resolve to URLs like this:

```dart
//   app/views/login.lah        -> /login      (JSX page module, no HTML needed)
//   app/views/index.html       -> /
//   app/views/about.html       -> /about
//   app/views/blog/index.html  -> /blog
//   app/views/_draft.lah       -> never a route (`_` segments are private)
```

Static assets (`*.css`, images, fonts, ...) under `root` are served too —
except private paths (segments starting with `_`, directories named `data`,
where databases and app-internal files live) — and a `404.html` (rendered
through its JSX modules) is used for not-found responses.

This library re-exports `lahg_compiler` **and** the route model, so one
import gives you the whole server-side API: `Lahg`, `LahgServer`,
`RouteTable`, `Route`, `JsonResult`, `PageCompiler`, `LahgRuntime`,
`HtmlDocument`, `CssRegistry`, ...

## The `.lah` file format

A `.lah` file is a plain JSX module — **identical syntax to `.jsx`** — that
also acts as the page entry point. It contains no HTML skeleton:

```lahg
const styles = {
  page: { minHeight: '100vh', display: 'flex', alignItems: 'center' },
};

function Login() {
  return (
    <main style={styles.page}>
      <title>Login — Lahg</title>
      <h1 style={styles.title}>Masuk</h1>
    </main>
  );
}

export default Login;
```

`GET /login` renders it into a complete document: generated
`<!DOCTYPE html>` / `<html>` / `<head>` / `<body>`, the component's
`<title>`, `<meta>` and `<link>` elements hoisted into `<head>`, and collected
CSS injected as `<style>`. A page that returns `<html>` itself decides on its
attributes, those of `<body>` and the content of `<head>`; see
[the document](../../docs/language.md#the-document).

Because a `.lah` file is just a module, it stays **composable** — the same
file imported elsewhere is a plain component with no skeleton:

```lahg
import Login from './login.lah';

function Checkout() {
  return (
    <div>
      <h1>Checkout</h1>
      <Login />
    </div>
  );
}

export default Checkout;
```

Rules:

- With `views: 'views'`, only that folder becomes routes — the rest of the
  tree (`components/`, `partials/`, ...) is free to be organized by meaning.
- Any path segment starting with `_` is **private** and never becomes a route.
- When `x.html` and `x.lah` exist for the same route, **`.lah` wins**.
- Source files (`.html`, `.lah`, `.jsx`) are **never** served as raw assets.
- `package:<name>/x.lah` imports resolve through the app's
  `.dart_tool/package_config.json` (the file `pub get` writes), so `.lah`
  files shipped in a package are importable by name — every other specifier
  stays a relative path (see
  [lahg_compiler](../lahg_compiler#packages)).
- `.html` skeletons with `module="*.jsx"` keep working exactly as before.

## Routing (OOP, code-first)

Routes are objects (`RouteTable` of `Route`s), so they read like the app's
URL map:

```dart
final lahg = Lahg(root: 'app', views: 'views');

lahg.get('/tentang', file: 'views/tentang.lah');   // page route
lahg.get('/cari', handler: (request, params) =>    // hand-written GET
    TextResult('hasil'));
lahg.post('/masuk', handler: masuk);               // form action / API
lahg.redirect('/post/:slug', to: '/tulisan/:slug'); // 302, :param reuse
lahg.group('/admin', (a) {                         // shared prefix
  a.get('/dashboard', file: 'views/admin/home.lah');
});
```

Pattern segments: static (`/tentang`), `:param` (`/tulisan/:slug`) and
`*rest` (`/unduh/*sisa`). For a method it answers, a higher layer always wins:
code-first over declared over file-based, however specific the lower one is.
Within a layer the most specific pattern wins (static > `:param` > `*rest`).
Paths are matched after percent-decoding, so an encoded `/` still separates
segments.

`params` (dynamic segments) and `query` (the query string) are passed to the
page as props:

```lahg
function Post({ params, query }) {
  return <article><h1>{params.slug}</h1></article>;
}
export default Post;
export const route = '/tulisan/:slug';   // URL no longer depends on the path
```

`export const routes = [{route: '/a'}, {route: '/b', file: 'views/x.lah'}];`
declares several patterns from one file. Declared routes are re-scanned
automatically whenever a page file changes (mtime). Declarations are read from
the module's syntax tree and must be exported string literals.

| Request | Answer |
| --- | --- |
| `HEAD` | the headers of `GET`, `Content-Length` included, no body |
| `OPTIONS` | `204` with `Allow`, unless `lahg.options(...)` handles it |
| path exists, method does not | `405` with `Allow` |
| method unknown to HTTP and to every route | `501` |
| nothing at this path | `404`, whatever the method |

Registration methods: `get`, `post`, `put`, `patch`, `delete`, `options`,
`any`, `redirect`, `group` and `route(pattern, methods: {...})`.

Groups nest: `admin.group('/api', ...)` registers `/admin/api/x` — the
outer prefix is never dropped.

### Conflicts

Overriding a lower layer is a feature; two routes of the **same** layer that
answer the same requests are a mistake. These throw a `LahgException` naming
both sides — at registration for code-first routes, at `start()` for declared
ones (and on the next request after an edit):

- the same pattern and method twice (`GET /x` plus `POST /x` is fine),
- patterns differing only in parameter names (`/users/:id`, `/users/:name`),
- patterns that cannot work (`/a//b`, `/*rest/x`, `/:id/:id`, `/a?b`).

`about.lah` next to `about/index.lah` is printed as a warning at `start()`
(`lahg.pageConflicts`), naming the file that is served.

### Redirects

`lahg.redirect` and `RedirectResult` only accept addresses on the same site.
`//evil.example`, `/\evil.example`, `javascript:` and full URLs are refused —
at registration, or with `400 unsafe_redirect` when a handler returns one — so
`RedirectResult(request.query['next'] ?? '/')` is safe. For a fixed address
elsewhere pass `allowExternal: true`; check a stored "return to" value with
`isLocalRedirect(value)`.

### Results

`HtmlResult`, `TextResult`, `JsonResult`, `BytesResult`, `EmptyResult` (204),
`StreamResult` and `RedirectResult`. All but the redirect take `headers:`, and
all but the stream send an exact `Content-Length`; a stream is chunked unless
`contentLength:` is given. A handler that writes to `request.response` itself
returns `null`.

### Forms, JSON and method override

`HttpRequest` is a single-use stream, so the request helpers buffer its body
once and hand the same text to every later call:

```dart
final fields = await request.form();   // urlencoded → Map<String, String>
final body   = await request.json();   // JSON → value, null when empty
final raw    = await request.text();   // raw text
```

`request.bytes()` is the same for binary data, and `request.body()` picks the
decoder from `Content-Type` (JSON, urlencoded, `text/*`, octet-stream; `null`
for an empty body, `415` for anything else).

Failures are typed, not silent: `413 payload_too_large` past the limit,
`400 invalid_json` / `invalid_form` on a malformed body, `415
unsupported_media_type` when `form()` is pointed at JSON. The limit is 1 MiB;
change it with `LahgServer(maxBodyBytes: ...)`, per call with `maxBytes:`, or
for one route with a middleware setting `request.maxBodyBytes`.

Uploads too large to buffer are read with `request.readStream(maxBytes: ...)`.
It takes the body over: the buffered helpers throw afterwards. Multipart
bodies are not parsed.

HTML forms can only send `GET` and `POST`, so a no-JavaScript delete posts
`_method=delete`. Enable `methodOverride: true` and routing matches it as
`DELETE`, while `request.method` still reports what arrived:

```dart
LahgServer(root: 'app', methodOverride: true, routes: (lahg) {
  lahg.post('/todos/:id', handler: hapus, methods: const {'POST', 'DELETE'});
});

// inside hapus():
if (request.effectiveMethod == 'DELETE') deleteTodo(id);
```

Two more request properties: `request.effectiveMethod` (the method routing
honoured, override included) and `request.isRuntimeRequest` (true when the
lahg client runtime sent it, via the `X-Lahg` header).

## Middleware

`use()` wraps every request — before routing when it calls `next`, instead
of routing when it does not:

```dart
lahg.use(logRequests());                       // METHOD path status Nms
lahg.use(cors(origins: ['https://app.example']));

lahg.use((request, next) async {
  if (request.headers.value('x-api-key') != secret) {
    request.response.statusCode = 401;
    request.response.write('unauthorized');
    return;                                    // never calls next
  }
  await next();
});
```

Attach it to one route or to a group as well:

```dart
lahg.get('/laporan', handler: laporan, middleware: [adminOnly]);
lahg.group('/api', (api) {
  api.use(apiKey);                             // same as middleware: [apiKey]
  api.get('/users', handler: users, metadata: {'role': 'admin'});
});
```

Order is global, group (outer to inner), route, then the handler; it unwinds
in reverse. Calling `next()` twice throws a `StateError`. **Group middleware
covers the routes registered in the group, not the URL prefix**: a page file at
`views/admin/x.lah` is only covered by `lahg.use`.

### Request context

`request.context` is one object per request, shared by everything that handles
it: `params`, `query`, `path`, `method`, `route` (with its `metadata`), `user`,
the body helpers, a `state` map for your own values, and
`send(result)` to answer from a middleware:

```dart
lahg.use((request, next) async {
  if (request.context.query['key'] != secret) {
    return request.context.send(const JsonResult({'ok': false}, status: 403));
  }
  request.context.state['startedAt'] = DateTime.now();
  await next();
});
```

### Errors

An exception thrown anywhere — middleware or handler — that no middleware
catches is offered to `lahg.onError((request, error, stackTrace) => result)`
handlers, then mapped: `ApiException` to its status with a JSON envelope,
`NotFoundException` to `404.html`/`404.lah`, anything else to
`500.html`/`500.lah` or plain text. An error page that fails itself is replaced
by plain text. A failure after part of a chunked body was sent drops the
connection, so it never looks like a complete answer.

### CORS and security headers

`cors()` allows any origin, which suits public data only. For cookies or
`Authorization` name the origins: `cors(origins: [...], credentials: true)`
(together with `'*'` it throws). `exposedHeaders:` lists what scripts may read.

`securityHeaders(...)` replaces the default headers globally, per group or per
route. No Content-Security-Policy is sent by default, because a wrong one
breaks pages; `hydrationSafeCsp` is one lahg pages work under. It allows inline
*styles* (collected CSS and `style={...}` need them) but no inline scripts.

## Data: database → pages

`.lah` pages are JSX and cannot import Dart, so server-side state reaches
them through the **data provider** — a callback whose return value is merged
into the page's props:

```dart
LahgServer(
  root: 'app',
  views: 'views',
  data: (page, params, query) => {'todos': allTodos()},   // from lahg_database
  routes: (lahg) {
    lahg.post('/tambah', handler: (request, params) async {
      final fields = await request.form();       // buffered once, shared
      final judul = (fields['judul'] ?? '').trim();
      if (judul.isNotEmpty) addTodo(judul);
      return RedirectResult('/', status: HttpStatus.seeOther);  // PRG
    });
  },
).start();
```

```jsx
// views/index.lah — `todos` arrives as a prop
function Index({ todos }) {
  const aktif = todos.filter((item) => !item.selesai).length;
  return <main>...</main>;
}
```

Rules:

* `params` and `query` are **reserved** — they always win, a provider can
  never shadow request data.
* The provider runs on every `.lah` page render; `.html` skeletons are
  unaffected.
* Mutations use **Post/Redirect/Get** (`303` back to a GET page) so a refresh
  never repeats the submit.
* The provider returns `FutureOr<Map<String, Object?>>`: a plain map works
  everywhere, and an `async` callback (e.g. `await database.select(...)`) is
  awaited by `serve` and `Lahg.renderPageAsync`. The synchronous
  `Lahg.renderPage` refuses a Future with a `LahgException` pointing at
  `renderPageAsync` — never a hang and never a map of Futures.

### Streaming

The browser can show a page before all of its data is there. Wrap what may come
later in `Deferred`:

```dart
data: (page, params, query) async => {
  'post': await posts.find(params['slug']!),            // needed at once
  'comments': Deferred(comments.of(params['slug']!)),   // may follow
},
```

```jsx
<Await value={comments} error={<p>Comments are not available.</p>}>
  {(list) => <ul>{list.map((c) => <li>{c.text}</li>)}</ul>}
</Await>
```

Everything above `<Await>` is sent when the data takes a moment, the rest after
it, in the order of the page. A page whose data is ready at once is sent whole.

- Status and headers are fixed once the first part is out. Whatever may answer
  `404` or redirect has to be awaited before.
- When the data fails, `error` is shown. Without `error` the connection is cut,
  so the browser does not take a part for the whole page.
- Islands become interactive when the page is complete.
- A streamed page has no `ETag`.

## Client runtime: no-reload interactions

Pages can swap fragments instead of reloading — driven by
[`lahg_render`](../lahg_render), a runtime **written in Dart** and compiled to
JS by the Dart SDK (no hand-written JavaScript anywhere in the framework).

Enable it by pointing the server at the compiled artifact:

```dart
await LahgServer(
  root: 'app',
  port: 1234,
  views: 'views',
  clientRuntime: 'packages/lahg_render/build/lahg.js',
).start();
```

Build (or refresh) the artifact with `dart run build.dart` in
`packages/lahg_render`; `ClientRuntime.ensureBuilt()` at startup recompiles it
automatically whenever a source file is newer than the artifact.

What happens then:

* `GET /_lahg/runtime.js` serves the artifact (a 404 naming the build
  command if it is missing),
* every rendered document containing a `data-lahg-` marker receives
  `<script defer src="/_lahg/runtime.js"></script>` in `<head>` — pages
  **without** markers stay completely script-free,
* without the option (or without JavaScript) everything degrades to plain
  Post/Redirect/Get: same markup, same handlers, full navigation.

### Attributes

| Attribute | Meaning |
| --- | --- |
| `data-lahg-get="url"` | GET `url` and swap the response in |
| `data-lahg-post="url"` | POST (form body is serialized as urlencoded) |
| `data-lahg-put="url"` / `data-lahg-patch="url"` / `data-lahg-delete="url"` | other methods, same machinery |
| `data-lahg-target="#sel"` | element receiving the swap (default: the element itself) |
| `data-lahg-swap="outerHTML"` | `outerHTML` (default), `innerHTML` or `beforeend` |
| `data-lahg-on="click"` | trigger event (default: `click` for links/buttons, `submit` for forms) |
| `data-lahg-confirm="Yakin?"` | `window.confirm` before sending |
| `data-lahg-loading="cls"` | class added to the target while in flight |

Rules of the pipeline:

* the final document of a `303` redirect is parsed and **only the target node
  is replaced** — server routing and rendering stay untouched,
* requests carry an `X-Lahg: 1` header so handlers can tell them apart,
* swaps run one at a time (a serial queue), so two clicks can never interleave,
* a form keeps working without JavaScript: it posts normally and the server
  answers with a full-page redirect.

```jsx
<form
  action="/todos/1"
  method="post"
  data-lahg-delete="/todos/1"
  data-lahg-target="#konten"
  data-lahg-confirm="Hapus tugas ini?"
>
  <input type="hidden" name="_method" value="delete" />
  <button type="submit">Hapus</button>
</form>
```

With JavaScript this sends `DELETE /todos/1` and swaps `#konten`; without it
the same form posts `_method=delete` and follows the redirect — one handler,
both modes.

## Server functions

A server function is code in Dart that the browser calls by name. It states who
may call it and what it accepts, and answers any JSON value:

```dart
lahg.serverFunction(
  'notes.add',
  access: Access.authenticated,             // required, so nothing is public by oversight
  input: Field.object({'title': Field.string(min: 1, max: 80, trim: true)}),
  handler: (context, input) async {
    final note = await context.read<Notes>().add(
      context.principal!.id,                // never from the input
      input['title']! as String,
    );
    return note.toJson();
  },
);
```

```jsx
<form onSubmit={() => rpc('notes.add', {title: title}, {data: setNote, error: setProblem, busy: setSaving})}>
```

The last argument names state setters: `data` receives the answer, `error` the
failure (`{code, message, status, fields}`) or `null`, `busy` is true while the
call runs. Without `data`, an answer that is an object is merged into the
island's state, like an `rpc()` answer. `service('notes').add(args, {...})` is
the same call.

A call passes the name (`404 unknown_action`), `access` (`401`, `403`), `input`
(`422`) and only then the handler. The page contains the name and nothing else;
only registered names can be called.

| | Answer |
| --- | --- |
| success | `{"success": true, "data": ...}` |
| failure | `{"success": false, "error": {"code", "message", "details"}}` |

`lahg.rpc()` and `lahg.service()` below keep their `{"state": ...}` answer.
They check neither access nor input: prefer server functions for new code.

## REST APIs

`lahg.api(prefix, build)` is a route group whose failures are always JSON, unknown
paths below the prefix included:

```dart
lahg.api('/api', middleware: [authorize(Access.authenticated)], (api) {
  api.get('/notes/:id', handler: (request, _) async {
    final context = request.context;
    final id = context.validParams(Field.object({'id': Field.integer()}))['id']! as int;
    final note = await context.read<Notes>().find(id);
    context.ensure(note != null && note.owner == context.principal!.id, hide: true);
    return JsonResult(note!.toJson());
  });
});
```

## Validation

`Field.string`, `integer`, `object` and others build validators, see
[lahg_validation](../lahg_validation/README.md), which this package exports.
`context.validBody` (JSON or form), `validQuery` and `validParams` apply them and
throw an `ApiException`; so does the input of a server function. Rules may be
asynchronous in bodies and in server functions. A `ValidationException` of your own
`parse()` is answered the same way:

```json
{"error": {"code": "validation_error", "message": "Some values are not valid",
           "details": {"fields": {"title": "is required", "tags[1]": "must be text"}}}}
```

## Sessions, authentication and authorization

```dart
lahg.useSessions(SessionManager(
  store: DatabaseSessionStore(db),          // schema: DatabaseSessionStore.migration(id)
  loadPrincipal: auth.principalById,        // optional: role changes apply at once
));

final user = await auth.login(email, password, address: ip);  // 401, 429
await context.session.signIn(await auth.principalOf(user));   // new session id
await context.session.signOut();
await context.session.set('theme', 'dark');                   // context.session['theme']
```

- `context.principal` is the caller, `null` when anonymous. Only the server sets
  it: from the session, or with `authenticate([...])` from an API key or, with
  `auth.authenticator`, a bearer token.
- `Access.public`, `.authenticated`, `.role(r)`, `.anyRole({...})` and
  `.where(test)` are the rules; `authorize(access)` applies one to a route or
  group. Every rule but `public` denies anonymous callers.
- `context.ensure(allowed, hide: true)` checks one loaded resource and answers
  `404`, so other users' records are not even confirmed to exist.
- The cookie holds a random identifier only: `__Host-lahg`, `HttpOnly`, `Secure`,
  `SameSite=Lax`. The store keeps its SHA-256, so a leaked table contains no
  usable session. Signing in or out changes the identifier.
- An interactive page for a signed-in user has `<meta name="lahg-user">`, a tag made of the
  id's hash. The browser deletes [kept state](../../docs/language.md#state-that-is-kept) when
  the next page has another one or none. So a page from a shared cache counts as one for
  nobody.
- Sessions end after 7 days, or 24 hours without a request (`lifetime`,
  `idleTimeout`).
- `MemorySessionStore` is for development: it is lost on restart and not shared
  between processes.

### CSRF

`useSessions` also protects every request other than `GET`, `HEAD` and `OPTIONS`:
it must come from this site and, once there is a session, carry the session's
token. The client runtime sends it by itself. A plain form includes it:

```jsx
<input type="hidden" name="_csrf" value={csrfToken} />
```

Other clients send the header `X-Lahg-CSRF`; multipart forms must use it too,
since their body is not parsed. `CsrfProtection(trustedOrigins: [...], exempt:
['/hooks/*'])` adjusts it. The session is not loaded on exempt paths.

## Services and lifecycle

```dart
lahg
  ..provide<Database>(
    (_) => PostgresDatabase.open(PostgresConfig.fromEnv()),
    dispose: (db) => db.close(),
  )
  ..provide<Notes>((app) => Notes(app.read<Database>()));
```

`start()` creates services in this order before it accepts connections, and
`stop()` disposes them in reverse after the last request. If one fails, the ones
before it are disposed and the server does not come up. Handlers use
`context.read<Notes>()`; `context.onDone(...)` cleans up after one request.

`LahgContext.current` is the context of the running request for code that is not
handed one, such as the page data provider.

Wrap secrets in `ServerOnly<T>`: it prints as `[server-only]` and fails to
encode as JSON, so it cannot slip into page props or an answer.

## Plugins

```dart
LahgServer(root: 'app', plugins: createPlugins());   // a PluginRegistry
```

A `ServerPlugin` adds middleware, routes, services and hooks around requests. See the
[guide](../../docs/plugins.md), [example/server_plugin.dart](example/server_plugin.dart),
and [lahg_db](../lahg_db), [lahg_session](../lahg_session), [lahg_auth](../lahg_auth),
which set up what this package contains.

## Production

All of it is on by default, except what the table says. Settings are fields of
`ServerConfig`; `lahg start` also reads them from the environment, durations in
seconds.

| `ServerConfig` | Environment | Default | |
|---|---|---|---|
| `compression` | `LAHG_COMPRESSION` | on | gzip for text of 1 KB and more |
| `etags` | `LAHG_ETAG` | on | `ETag` and `304` for complete answers |
| `logFormat` | `LAHG_LOG_FORMAT` | `text` | `json`: one object per line and request |
| `logLevel` | `LAHG_LOG_LEVEL` | `info` | `debug`, `info`, `warning`, `error`, `off` |
| `healthChecks` | `LAHG_HEALTH_CHECKS` | off | `/health/live`, `/health/ready` |
| `maxConcurrentRequests` | `LAHG_MAX_REQUESTS` | 10000 | more get `503` at once; `0`: no limit |
| `bodyTimeout` | `LAHG_BODY_TIMEOUT` | 30 s | longest pause while a body arrives |
| `responseTimeout` | `LAHG_RESPONSE_TIMEOUT` | none | longest time for one answer |
| `idleTimeout` | `LAHG_IDLE_TIMEOUT` | 2 min | how long an unused connection stays open |
| `shutdownTimeout` | `LAHG_SHUTDOWN_TIMEOUT` | 10 s | how long `stop()` waits for open requests |
| `drainDelay` | `LAHG_DRAIN_DELAY` | none | how long `stop()` accepts requests while already "not ready" |

**Compression.** Results (`HtmlResult`, `JsonResult`, …), pages, RPC answers and
static files are compressed; what a handler writes to `request.response` itself
is not. Compressed pages that contain a secret and text of an attacker could
give the secret away by their size (BREACH); that is why CSRF tokens differ in
every answer. Do not put other secrets into pages.

**Caching.** Static files with the address from `lahg.asset('/style.css')`, which
is what built pages contain, may be kept for a year. Other static files are asked
for again each time. Pages have no `Cache-Control` of their own; give them one
where it fits:

```dart
lahg.get('/news', file: 'views/news.lah', middleware: [
  cache(const CachePolicy.public(maxAge: Duration(minutes: 5))),
]);
```

`CachePolicy.private`, `.revalidate` and `.noStore` are the others. A public
policy becomes `private, no-cache` when the answer has to do with a session, a
user, an `Authorization` header or a new cookie, so shared caches never keep
it. Data that is personal for another reason needs `CachePolicy.private`.

**Health checks.** `/health/live` answers `200` as long as the process does,
`/health/ready` only while every check passes and the server is not stopping:

```dart
LahgServer(root: 'app', health: HealthChecks(checks: {
  'database': (app) async {
    await app.read<Database>().query('SELECT 1');
    return true;
  },
}));
```

The answer says `ok` or `unavailable` and nothing else; the log names the check.

**Logging.** With `json` each request is one line with time, level, request id,
method, path, status and duration. Query strings, headers and bodies are not
logged. `lahg.log.add(LogLevel.warning, '…')` writes to the same log.

## Error answers

Clients of RPC and `lahg.api` routes, and any other request with `Accept:
application/json`, get this envelope:

| Error | Status and code |
| --- | --- |
| `ApiException` | its own |
| invalid input | `422 validation_error` |
| anonymous / not allowed | `401 authentication_required` / `403 permission_denied` |
| unique or foreign key violation | `409 conflict` |
| database unreachable, slow or busy | `503 database_error` |
| any other database error | `500 database_error` |
| anything else | `500 internal_error` |

Messages never contain SQL, stack traces or connection details; those go to
stderr with the request's `X-Request-Id`. `exposeErrors: true` adds them to the
answer as `debug`, for development only.

## Limits

- A client that disconnects is not noticed. `context.isCancelled` only reports
  a server shutdown whose grace period is over.
- `rateLimit()` and the login limit count per process, by network address.
  Behind a proxy pass `rateLimit(key: ...)`.

## RPC: islands call into Dart

A handler that needs the server — a database, a rule the browser must not
decide — cannot be a pure `data-lahg-update` expression. Declare the call
with `rpc()` in JSX and register the action in Dart:

```jsx
<button onClick={() => rpc('todos.toggle', {id: todo.id})}>Toggle</button>
```

```dart
lahg.rpc('todos.toggle', (call) async {
  toggleTodo(int.parse(call.args['id'] as String));
  return {'todos': allTodos()};   // full island state → rebind
});
```

The handler returns the island's **full new state**: the runtime assigns it
over the live state and re-binds every binding, so the server stays the
source of truth — no drift, no partial patches. The args expression is
evaluated in the browser *at event time* against the island's state, so
`todo.id` reads the current value, not one frozen at render time.

Two transport doors, one registry:

| Door | Body | Reached through |
| --- | --- | --- |
| `POST /_lahg/rpc/<name>` | `{"args": {...}}` | mounted automatically by `lahg.rpc()` — a wrong method answers `405 Allow`, middleware sees it |
| `POST /_lahg/rpc` | `{"name": ..., "args": {...}}` | one URL for every action, checked in `serve` before routing |

Both answer `{"state": {...}}`; failures reuse the `ApiException` envelope —
`404 unknown_action`, `400 invalid_args`, or whatever the handler throws.

Rules:

* an `rpc()` event wins over a local update in the same handler: one event,
  one mechanism, the server decides the result. The compiler warns about the setters
  next to it, which do nothing; `{data: setNote, busy: setBusy}` is the way;
* the round trip rides the runtime's serial queue, so it can never interleave
  with a hypermedia swap;
* on failure the runtime logs, marks the element with `lahg-error` and leaves
  the state untouched;
* names are URL-safe (`letters, digits, . _ -`) and unique — a duplicate or
  an invalid name throws a `LahgException` at registration, like a duplicate
  route.

## API

```dart
// One-liner server with automatic routing:
await LahgServer(root: 'app', port: 1234, views: 'views').start();

// Or wire it yourself:
final lahg = Lahg(root: 'app', views: 'views');
server.listen(lahg.serve);             // routes -> pages -> assets -> 404

// Manual rendering (mostly for tests / custom servers):
final html = lahg.render();             // app/views/index.html
lahg.render('login.lah');               // any page under root
lahg.compiler.render(File('x.lah'));    // .lah -> full document, directly
await lahg.renderPageAsync('index.lah', params, query);  // async data provider
lahg.renderPage('index.lah', params, query);             // sync provider only
await lahg.respond(request);            // text/html response (500 on errors)

// Routing:
lahg.routes;                            // RouteTable (code-first + declared)
lahg.get('/x', file: 'views/x.lah');    // + post/put/delete/any/redirect/group
lahg.post('/tambah', handler: (request, params) async {
  final fields = await request.form();  // buffered once, shared with json()/text()
  ...
  return RedirectResult('/', status: HttpStatus.seeOther); // PRG
});
lahg.declaredRoutes;                    // export const route, rescanned by mtime
lahg.pages;                             // ['/', '/about', '/login']
lahg.invalidate();                      // drop the file scan (see below)
lahg.resolvePage('/login');             // -> <root>/views/login.lah, then .html
lahg.resolveAsset('/styles.css');       // -> <root>/styles.css, null for pages/source

// RPC (island -> Dart -> full state back, see the RPC section above):
lahg.rpc('todos.toggle', (call) async { // mounts POST /_lahg/rpc/todos.toggle
  ...
  return {'todos': allTodos()};         // island state -> {"state": {...}}
});
lahg.rpcRegistry;                       // registered names + handlers

// Middleware (wraps every request, registration order):
lahg.use((request, next) async { ... }); // skip next() to answer directly
logRequests(log: print);                 // 'GET /x 200 3ms'
cors(origins: ['https://app.example']);  // preflight answered without routing

// Request helpers (body buffered once and shared):
await request.text();                    // raw text (413 past maxBytes)
await request.form();                    // urlencoded map (415 on a JSON body)
await request.json();                    // decoded value (400 invalid_json)
request.effectiveMethod;                 // method override applied, if any
request.isRuntimeRequest;                // X-Lahg header from the runtime

// Typed errors (mapped to a status instead of a blanket 500):
throw ApiException(status: 409, code: 'conflict', message: '...');  // + JSON envelope
throw NotFoundException('gone');         // -> the app's 404.html

// Data (Dart state -> page props, see the next section):
LahgServer(root: 'app', data: (page, params, query) => {'todos': allTodos()});

// Client runtime (no-reload swaps, see "Client runtime" above):
LahgServer(root: 'app', clientRuntime: 'packages/lahg_render/build/lahg.js');
clientRuntimeUrl;                       // '/_lahg/runtime.js'
clientRuntimeMarker;                    // 'data-lahg-'
clientRuntimeTag;                       // the injected <script defer> tag
lahgServerVersion;                      // '1.8.0' — sent as X-Lahg-Version

// Server lifecycle:
final server = LahgServer(root: 'app', port: 1234, log: true);
await server.start();                   // -> HttpServer (also server.server)
server.isRunning;                       // true until stop()
await server.stop();                    // waits for active requests, 10 s at most
await server.stop(timeout: Duration(seconds: 30)); // or force: true
LahgServer(root: 'app', shutdownTimeout: ..., onStop: () => database.close());

// Low-level (from lahg_compiler):
lahg.runtime.renderModule('app.jsx');   // just the JSX output
lahg.runtime.renderJsx('<b>hi</b>');    // a raw JSX snippet
lahg.css.render();                      // collected CSS body
lahgCompilerVersion;                    // '1.8.0' — framework version
contentHash(declarations);              // the CSS class hash helper

// Structured results (document + CSS + warnings + island metadata):
final result = lahg.compiler.renderResult('index.lah');       // sync
final done = await lahg.compiler.renderResultAsync('index.lah'); // async
result.html; result.css; result.warnings; result.state;   // island states
```

## Routing rules

| URL | Resolved by |
| --- | --- |
| any registered pattern | code-first routes (`lahg.get`, `group`, ...) |
| `export const route = '/x'` | declared route in the page file |
| `/` | `views/index.lah`, fallback `views/index.html` |
| `/about` | `views/about.lah`, `about.html`, `about/index.lah`, `about/index.html` |
| `/about.html` | `about.html` (direct file) |
| `/blog/` | `views/blog/index.lah`, fallback `blog/index.html` |
| `/_draft` | never — `_` segments are private (404) |
| `/data/todos.db`, `/data/x` | never — `data/` directories are private, for pages too (404) |
| `/styles.css` | static asset: `public/styles.css` with `publicDir: 'public'`, else a known web asset type under root |
| anything else | rendered `404.html` (or plain `Not Found`) |

Paths are percent-decoded and normalized so `../` can never escape `root`,
and render failures answer `500`. `404.*` and `500.*` are excluded from public
routes — they are only used for error responses.

## Hardening

- **Set `publicDir`** — with `LahgServer(publicDir: 'public')` only files in
  that directory can be downloaded. Without it, assets are looked up under the
  whole root, limited to known web types (css, js, images, fonts, media, json,
  txt, ...): keep secrets out of `.json` and `.txt` files there.
- **Links are resolved first** — a symbolic link that leads outside the
  directory, or to a private or source file, answers `404`.
- **Assets are revalidated** — `ETag`, `Last-Modified` and
  `Cache-Control: no-cache`, so a changed file is never stale. `lahg build` gives
  them addresses that can be [cached for good](#production); for file names you
  hash yourself set `assetCacheControl: 'public, max-age=31536000, immutable'`.
- **Dotfiles and aliased names never resolve** — `/.env`, `/.git/config`,
  `/Data/x.db`, `/page.lah.` and `/page.lah::$DATA` all answer `404`.
- **RPC requires `Content-Type: application/json`** — anything else answers
  `415`, which keeps other sites from calling actions with a user's cookies.
  `useSessions` adds [CSRF protection](#csrf) for every other route.
- **Auth** — `lahg.use(requireAuth(auth, public: ['/login', '/assets/*']))`
  protects everything except those paths, the auth service's own `login` and
  `register`, and the client runtime. Logins are limited per email and client
  address (`maxLoginAttempts`, `loginWindow`); the count lives in memory, per
  process, and behind a proxy every client shares the proxy's address.
- **Source files are never served raw** — `.html`, `.lah` and `.jsx` resolve as
  pages (rendered) or not at all; `GET /app.jsx` answers `404`.
- **Private paths are never served** — any segment starting with `_` and any
  directory named `data` are invisible to `GET`, even though they live under
  `root`. That is where databases and other app-internal files belong
  (`examples/todo_app/data/todos.db`), so they stay downloadable-by-nobody without
  special configuration:
- **Security headers on every response**: `X-Content-Type-Options: nosniff`,
  `X-Frame-Options: SAMEORIGIN`, `Referrer-Policy: strict-origin-when-cross-origin`,
  and `X-Lahg-Version` (the `lahgServerVersion` constant) so a deployed page
  can be traced back to the framework version that rendered it.
- **Errors stay server-side by default**: `exposeErrors: false` (the default)
  returns `Internal Server Error` while the detail goes to stderr. Pass
  `exposeErrors: true` while developing:

  ```dart
  await LahgServer(root: 'app', port: 1234, exposeErrors: true).start();
  ```

- **Any render failure answers 500** (parse errors included) instead of
  dropping the connection.
- **mtime-based cache invalidation**: editing a `.lah`/`.jsx`/`.css` file is
  picked up by the next request — the module, its importers and its
  stylesheets are re-evaluated automatically. No restart needed.
- **CSS registry is server-wide**: rules from `css` tags and file imports
  land in every page's `<style>`. Define component CSS as a **style object**
  per component (`style={styles.card}`), and when you do use a `css` tag, keep
  its selectors scoped to the component's classes (e.g. `body:has(.page)`)
  — a global selector like `html, body` will bleed into other pages.

## Examples

[server_functions.dart](example/server_functions.dart) (called from a page),
[rest_api.dart](example/rest_api.dart), [auth.dart](example/auth.dart) and
[server_plugin.dart](example/server_plugin.dart) are complete programs.
[examples/fullstack_app](../../examples/fullstack_app) puts everything together,
[examples/library_app](../../examples/library_app) does with plugins and the official packages.

## Tests

```bash
dart analyze .
dart run test/test.dart        # document rendering, routing, server errors
dart test test/fullstack_test.dart test/session_test.dart test/example_test.dart
dart test test/delivery_test.dart test/build_assets_test.dart # compression, caching, streaming, limits, logs
dart run test/integration.dart # boots examples/todo_app/main.dart over HTTP
```
