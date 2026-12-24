# Changelog

## Unreleased

- **Package imports** — a `.lah` file that ships inside a package is
  importable by name: `import Badge from 'package:lahg_ui/badge.lah';`.
  Resolution reads the app's `.dart_tool/package_config.json` (`pub get`) and
  maps the name to the package's `packageUri` (usually `lib/`), so installing
  a package is the only wiring needed.
- **Specifier guardrails** — the grammar is explicit and decided in one
  place (`LahgRuntime._resolveSpecifier`): only `package:` means a package,
  everything else stays a relative path exactly as before; the normalised
  result must remain inside the package's `lib/`, and a missing config, an
  unlisted package, a malformed specifier or an escaping path each raise
  their own `LahgException` (never a silent fallback).
- The package config is cached and re-read when its mtime changes, and a
  missing config is not remembered, so `pub get` needs no restart. Stylesheets
  imported from a package are keyed `package:<name>/...` in the CSS registry
  instead of by an absolute server path.
- `PackageConfig` (`src/packages/package_config.dart`) is part of the public
  API; engine tests gained a `Package imports` section (130 checks total).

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
