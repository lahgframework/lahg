# Changelog

## 0.2.0

Stateful UI release — a fresh `RenderContext` per render, islands, async
rendering and structured results.

- **RenderContext per render** — every render gets its own context carrying
  globals, the CSS registry, warnings and the island stack; no state leaks
  between renders.
- **Per-render globals** — globals live on the render context and are
  resolved after the scope chain misses, so component bodies see them
  without mutating the cached module.
- **CSS isolation** — each `*Result` render replays the module's CSS plan
  into a fresh registry; class names are content hashes (`lahg…` via FNV-1a
  base-36) instead of counters, so identical rules share one class.
- **Context API** — `createContext` / `useContext` for dependency-free
  prop drilling replacement.
- **SSR-safe hooks** — `useState`, `useEffect`, `useMemo` and friends are
  resolved during evaluation and work identically on server renders.
- **Async rendering** — `renderModuleAsync`, `renderJsxAsync` and
  `renderAsync` resolve Futures at render boundaries; the sync renderer
  throws a clear `LahgException` when an async value reaches it. `await` /
  `async` in source produce friendly `ParseException`s (no `await` keyword
  in JSX — Futures resolve at the boundary).
- **Structured results** — `RenderResult` carries the document, extracted
  CSS, warnings and island metadata instead of a bare string.
- **Islands** — components using `useState` open an island: state is
  serialised into `data-lahg-state`, handlers are derived into declarative
  `data-lahg-on` / `data-lahg-update` bindings, and every host element
  carries `data-lahg-bind` / `-value` / `-class` / `-attrs`. Non-analyzable
  handlers report a render warning instead of silently degrading.
- **Language extensions** — null-aware call `?.(` and index `?.[`,
  dot-tolerant JSX names.
- `lahgRenderVersion` constant for version traceability.
