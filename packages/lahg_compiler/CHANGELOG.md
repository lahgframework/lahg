# Changelog

## 0.2.0

- **Structured rendering** — `PageCompiler.renderResult` returns a
  `RenderResult` (document, CSS, warnings, island metadata) instead of a
  bare HTML string.
- **Async rendering** — `renderAsync` and `renderResultAsync` await
  `PageDataProvider`-style data and resolve Futures at the render boundary;
  warnings surface through the new `onWarning` callback.
- Depends on `lahg_render ^0.2.0` (RenderContext, islands, structured
  results, content-hash CSS classes).
