# Troubleshooting

Problems of the command itself, such as a port in use or `lahg` not being found, are in
the [README of lahg_cli](../packages/lahg_cli/README.md#troubleshooting). Begin with
`lahg doctor` and `lahg analyze`.

## Pages

**Something does not change when it should.** Open the page and look for a warning in the
terminal of `lahg dev` or the server's log: `… does not follow the state in the browser`. The usual reason is `reduce` or a function of your own around state;
[the language](language.md#in-the-browser) shows what to write instead. Also check that it
is state at all: a `let` in a component is evaluated once, on the server.

**A button does nothing.** A [handler](language.md#handlers) with a loop, `try` or a value that
only the server can work out is reported and left out. If there is no warning, open the console of the browser: the
runtime reports what it could not evaluate.

**An element does nothing when a handler asks it to.** `cycle.element()` has to be the `ref` of
an element that is on the page at that moment. The console of the browser says when it is
not. The focus only goes to what can have it: give a `<div>` a `tabindex="-1"`.

**Nothing can be dropped somewhere.** The browser refuses it unless the place has
`onDragOver={(e) => e.preventDefault()}`.

**Nothing on the page is interactive.** `/_lahg/runtime.js` has to load. When you start the
server yourself, without the `lahg` command, it needs `clientRuntime:`. A
Content-Security-Policy has to allow `script-src 'self'`; `hydrationSafeCsp` does.

**`cannot call "map" of null`.** The page got no such prop. `data:` of `LahgServer` returns
the props; `(items ?? []).map(…)` allows for a missing one.

**`unexpected …`, `"switch" is not supported`.** `.lah` is not all of JavaScript;
[this is missing](language.md#what-there-is-not).

**A component shows nothing, or a button does nothing.** Run `lahg analyze`: it knows
[mistakes that run](language.md#mistakes-that-run), such as a missing `return`.

**Styles of one page show on another.** Stylesheets and `` css`…` `` with selectors apply to
every page that the running server collected them for. Begin selectors with a class of the
component.

**An old stylesheet or script stays.** Use `lahg.asset('/style.css')` in Dart code, and
let `lahg build` write the addresses in pages: they change with the content. A proxy that
caches against `Cache-Control` has to be told not to.

## Sessions and forms

**Nobody stays signed in on `http://localhost` in Safari.** The session cookie is `Secure`.
Chrome and Firefox make an exception for `localhost`, Safari does not. Set
`SESSION_SECURE=false` for development, or use another browser there.

**Nobody stays signed in on a server.** The address has to be `https://`. If it is, check
that sessions are in a database: in memory they end with every restart, and are unknown to
a second process.

**`403` for a form.** It needs the token: `<input type="hidden" name="_csrf"
value={csrfToken} />`. Requests of the runtime carry it by themselves. Behind a proxy the
`Host` header has to arrive unchanged. Other programs send the header `X-Lahg-CSRF`, or
use paths listed in `csrfExempt` with a check of their own.

## Server

**`413 payload_too_large`.** Raise `maxBodyBytes`, for the server or for one route; a proxy
has a limit of its own.

**`400 incomplete_body` in the log.** A client went away while it was sending. Nothing is
wrong with the server.

**`503` under load.** More than `LAHG_MAX_REQUESTS` at the same time, or the database is
busy (`database_error`). SQLite takes one writer at a time.

**The server does not start: a configuration error.** The message names the setting and
where it came from. In production `SESSION_SECURE=false` and a wildcard among trusted
origins are refused.

**Errors only say `Internal Server Error`.** That is what visitors should see. The log has
the details with the `X-Request-Id` of the answer.

## Building

**`lahg build` fails with warnings.** `strict` is on, in `pubspec.yaml` or as `--strict`.

**A page works under `lahg dev` but not after `lahg build`.** Name in Dart code, as a whole,
every page you open by name: `render('mail/${kind}.lah')` keeps all modules, `render(name)`
with a name from elsewhere may refer to one that was left out. `treeShaking: false` tells
whether that is it.

**The program does not start on the server.** It runs on the system it was built on. Build
on Linux for Linux, for the same processor.

## Reporting a problem

Open an issue with the smallest page that shows it, the output of `lahg doctor`, the
version (`lahg --version`) and the browser. Report a vulnerability privately, not in a
public issue.
