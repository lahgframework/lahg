# Changelog

## 0.4.0

- **Engine merged in** — the full rendering engine from the old
  `lahg_render` package (`src/jsx`, `src/css`, `src/html`, `src/render`,
  `LahgRuntime`, `HtmlDocument`, `CssRegistry`, `RenderResult`) now lives
  here, so one package translates `.lah`/`.jsx` source all the way to the
  browser target: JSX front-end → interpreter/codegen → `PageCompiler`
  document assembly. The browser half moved out to the new `lahg_render`.
- `PageCompiler` (`src/page.dart`) is part of this package's public API;
  `lahg_server` re-exports this library as its server-side surface.
- **Version traceability** — `lahgCompilerVersion` ('0.4.0') replaces the
  old `lahgRenderVersion`.
- No dependencies; engine tests ship as `test/engine.dart` (97 checks)
  alongside `test/test.dart` (42 checks).

## 0.2.0

- **Structured rendering** — `PageCompiler.renderResult` returns a
  `RenderResult` (document, CSS, warnings, island metadata) instead of a
  bare HTML string.
- **Async rendering** — `renderAsync` and `renderResultAsync` await
  `PageDataProvider`-style data and resolve Futures at the render boundary;
  warnings surface through the new `onWarning` callback.
- Depends on `lahg_render ^0.2.0` (RenderContext, islands, structured
  results, content-hash CSS classes).
