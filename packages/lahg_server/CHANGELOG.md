# Changelog

## 0.2.0

- **Async page data** — `PageDataProvider` returns `FutureOr<Map<String,
  Object?>>`; the sync `renderPage` throws a `LahgException` pointing at
  `renderPageAsync` when the provider returns a Future.
- **Async serving** — `serve` renders pages and the 404 document through
  `renderPageAsync`; `Lahg` implements both `RouteHost` and the new
  `AsyncRouteHost`, and `PageRoute.handle` prefers the async path.
- **Version traceability** — every response carries an `X-Lahg-Version`
  header (from `lahgServerVersion`), matching `lahgRenderVersion` in the
  rendered document.
- Depends on `lahg_render ^0.2.0` and `lahg_compiler ^0.2.0`; compiler
  warnings are reported on stderr via `onWarning`.
