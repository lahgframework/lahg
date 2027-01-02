# Changelog

## Unreleased

- **`export { a, b as c } from './b.lah'`** exports names of another module. `default` stands for its
  default export, and after `as` for the one of this module; `import { default as Card }` works, too.
  `ImportStatement.isExport` tells such a statement from an import.
- `PageCompiler.styles` decides which elements bring the collected CSS. `styleElement` is the default.

## 2.4.0

- **`view` of `cycle.query` and `cycle.action`** shows one thing for each status:
  `tasks.view({ idle, busy, error: (problem) => …, success: (list) => … })`. A query is `idle` in the
  page that is sent and `busy` once the browser has asked; without a case for `idle` it is `busy` from
  the start. `status`, `isIdle` and `isBusy` are as before.
- `LahgErrorCodes.incompleteView`, LAHG2013.
- `Parser.findErrors` finds a syntax error in every declaration of a module, and not only the first.
- **More of the syntax of JavaScript:** `export default function App() {}`, `export { a, b as c }`, the
  operator `**`, `sort` and `flat` on lists, and `Math.abs`, `ceil`, `floor`, `max`, `min` and `round`. All
  of it follows the state in the browser too. `sort` makes a new list, like `reverse`, and puts
  numbers in order by their value.
- Pages with islands render faster: one with fifty islands takes about 20 % less time. What is sent
  is the same.
- Spreads in the arguments of a method, `Math.max(...prices.value)`, follow the state.
- `Parser.exportedLocals`.
- Markup that is looked up by state, `{{ busy: <A />, success: <B /> }[tasks.status]}`, is reported as
  LAHG2001: the browser never changed it, and nobody said so.
- A handler or a value that calls a method there is not, such as `setItems(items.toSorted())`, is
  reported as LAHG2001 and left out of the page. It used to be sent, and failed in the browser.
- `LahgRuntime.tryPage` reports calls of methods that `cycle`, texts, lists and numbers do not have.
- `LahgErrorCodes.constantAssigned`, LAHG2009, `duplicateName`, LAHG2010, `missingComma`, LAHG2011, and
  `unusedResult`, LAHG2012. `Parser.missingCommas` and `VariableDeclaration.isConstant`.

## 2.3.0

- `LahgErrorCodes.unknownFunction`, LAHG2007, and `LahgErrorCodes.unknownPage`, LAHG2008.

## 2.2.0

- `LahgErrorCodes.missingAttribute`, LAHG2006.

## 2.1.0

- `onEnterView` and `onLeaveView` on elements. `cycle.on` refuses them, since they are about one
  element.
- A style with another one spread into it, `style={{ ...look, left: x.value }}`, follows the state.
  In other places, an object with a spread that cannot follow it is reported.
- `LahgErrorCodes.unknownAttribute`, LAHG2005.

## 2.0.1

- A page with state of its own works in a layout that has state and returns `<html>`. It did not
  come to life in the browser.

## 2.0.0

- **Breaking:** modules are `.lah` files. Loading another file, or importing one, fails with
  "is no .lah file"; `.jsx` was deprecated since 1.6.0.
- **Breaking:** `HtmlDocument`, deprecated in 1.9.0, and `rewriteHtmlAssets` are gone. A `.lah`
  page may return `<html>`.
- **Breaking:** `Scope.given`, which was deprecated, is gone.

## 1.9.0

- A page has the state of its islands once, in their attributes. It used to be repeated in a
  `<script>` element at the end, which is only there now when a page that is sent in parts
  needs it.
- A page may return `<html>`: its attributes, those of `<body>` and the content of `<head>`
  become those of the document. Before, `<html>` ended up inside of `<body>`, and the language
  of a page was always `en`.
- Deprecated: `HtmlDocument`. It will be removed in 2.0.0.

## 1.8.0

- A component with state of its own follows the props it is given, and the functions it is
  given change the state around it. So a row of a list can have state. Before, it showed
  what the props were when the page was rendered, which was reported.
- State whose first value comes from a prop starts with that of its own row or opening, and
  not with that of the first one.
- `<Await>` in a component with state no longer reports that its value does not follow the
  state, which it has nothing to do with.
- What a component with state returns at once because of a prop that follows state is
  reported, like everywhere else.
- `cycle.window.confirm(text)` in a handler asks the visitor, and the handler goes on with the
  answer.
- `filter`, `find`, `findIndex`, `some`, `every` and `map` with a function follow the state,
  and work in handlers: `items.filter((item) => !item.done).map(…)`. Before, the browser could
  not evaluate them, which was reported. `find` and `findIndex` are new.
- `cycle.action(name, { expect: { tasks: (list, input) => … } })` shows the result before the
  server has answered.
- `a?.b().c()` is `null` when `a` is, and no error.

## 1.7.0

- Pages with many components that have state are rendered about 15 % faster: what a handler
  does is worked out once per render instead of twice.

## 1.6.0

- Handlers may have `if`, an early `return`, constants and variables, change the same state
  several times, and change state next to a call of the server or before opening a page.
  All of this was reported and did nothing before. Handlers that worked are written into
  the page as they were.
- What a handler gives a function of the page is read before that function changes state:
  `commit(title.value)` got the emptied title when `commit` emptied it first.
- `cycle.element()` stands for an element that handlers focus, scroll, show, place or
  measure. `cycle.on` hears events of the whole page, keys included, `cycle.after` and
  `cycle.every` do something in time, and `cycle.window` is followed like state.
- Every event of the browser can be handled, not only those that a page listens to anyway.
  Names that there are not are reported. `e.preventDefault()` and the values of an event,
  such as `e.key`, work in every handler.
- `InstanceFrame.navigates` is gone (advanced API); `needsBrowser` also tells of elements
  and the window.
- New code `LAHG2004` (code that is neither LAH nor Dart). `.jsx` files and HTML skeletons
  are deprecated and end with 2.0.

## 1.5.1

- No changes since 1.5.0.

## 1.5.0

- `cycle.state(false, { share: 'panel' })`: components that use the same name have the state
  together. A first value that differs from that of another component, and a name that is
  probably misspelled, are reported.
- `cycle.state('', { share: 'draft', keep: true })` keeps shared state for the other pages of
  the site and for a reload, as long as the tab is open.
- `cycle.query('tasks.find', { text: text.value })` follows the state in its input: the
  browser asks again when that changes. It was asked once, with a warning. An input the
  browser cannot evaluate is still reported.
- `cycle.state()` refuses options it does not have, with the error LAHG1018. They did
  nothing before.

## 1.4.0

- `cycle.navigator` opens other pages of the site from an event handler:
  `to('/tasks/:id', { id })`, `replace(…)` and `back()`. `setQuery({ filter: 'done' })`
  changes the address after the `?`. A component needs no state for it.
- `cycle.action('tasks.add', { open: '/tasks/:id' })` opens a page after a success, with
  `:id` from the answer.
- `LahgRuntime.checkAddress` lets a server report addresses where nothing answers.
- An event handler that runs an action or calls `rpc()` and also writes `count.value = 1` or
  `count.value++` is reported, since only the call happens; so is one with an `if` around
  such a change. Only `count.set(1)` was. `lahg analyze --strict` can find more than before.

## 1.3.0

- The browser console no longer says `LAHG3003 … has no root in the document` about a
  component with state inside a conditional or a list.
- `cycle.state()` works in the browser with texts, lists and objects. Only numbers and
  booleans did; a field emptied itself while somebody typed. `count.value = 2` in a handler
  changes the state as well.
- New warning for `{title}` where `{title.value}` was meant, with `title` from
  `cycle.state()`.
- `cycle.action('tasks.add')` calls a server function from an event handler with
  `add.run({ title })` and has the states idle, busy, success and error. `of(task.id)` gives
  each row of a list its own, and `{ data: setTasks }` puts the answer into other state.
- After a success of an action, `{ reload: ['tasks.list'] }` asks the queries of the page
  with that name again, and `{ reset: ['title'] }` sets state to its first value.
- `cycle.query('tasks.list', { page: 1 })` asks a server function by its name. The form
  with a function stays.
- **Changed:** the `error` of a query is `{code, message, status, fields}`, like that of an
  action, and no longer a text. `{tasks.error}` shows the message; code that treats it as a
  text, such as `tasks.error.includes(…)`, needs `tasks.error.message`.
- `cycle.query()` in a component that returns `<>…</>` is answered. It stayed busy.
- What `cycle.state()`, `cycle.query()` and `cycle.action()` return can be taken apart:
  `const { isBusy, error } = cycle.query(…)`.
- New warning for `{tasks}` where a part such as `{tasks.data}` was meant, with `tasks` from
  `cycle.query()` or `cycle.action()`.
- `LahgRuntime.tryPage` returns the error `LAHG1018` for what `cycle` does not take: an
  option that does not exist, a `reset` that names no state, `run()` outside of an event
  handler. It throws a `CycleUseException`, which is a `LahgException`.
- `LahgRuntime.checkServerFunction` lets a server report the names of server functions that
  it does not have.

## 1.2.0

- No changes since 1.1.0.

## 1.1.0

- No changes since 1.0.2.

## 1.0.2

- No changes since 1.0.1.

## 1.0.1

**Fixed: what follows the state in the browser**

- Constants made of state, `useMemo`, `useReducer`, contexts, and hooks of your own that
  return an object, a list or a function. They showed what the server had rendered, or did
  nothing, and nothing said so.
- `setCount((count) => count + 1)`, `count.update(…)` of `cycle.state`, `setCount()`, and
  setting the state back to a constant object.
- `isBusy`, `isError`, `isSuccess` and `isIdle` of `cycle.query` once the answer is there.
- Two pieces of state with one name, as when a hook is used twice, and rows inside rows
  that call their items the same: one took the value of the other.

**New warnings,** for what does nothing in the browser and was not reported:

- `useEffect` and `cycle.effect` that change the state,
- an early `return`, or `a ? <B /> : <C />` as the result of a component, that depends on it,
- a variable that is assigned to,
- setters, or a second call, next to `rpc()` in one handler: only the first call happens,
- the same relative change twice in one handler.

**Added:** `LahgRuntime.tryPage`, which finds these without the data of the page, and
`textOf`. `Scope.given` is not used any more and will be removed in 1.1.

## 1.0.0

- No changes since 0.9.0. The interfaces are stable from here on.

## 0.9.0

**Security**

- `{...values}` leaves out names that are scripts (`onclick`) or no attribute names. Such a
  name could end the tag and start a script.
- A value in `` css`…` `` or a stylesheet can no longer end the `<style>` element.
- A `javascript:` address that comes from a value is made harmless.
- Endless recursion, a list index out of all proportion and other faults of a page are
  errors with a position. Some ended the request, or the process, before.

**Fixed: what follows the state in the browser**

- Lists and conditions directly inside a condition, `||` and `??` around markup, and
  `children` in a condition.
- Rows that are no single element: a condition, `<>…</>`, a text, another list.
- Callbacks of `map` written with `{ return … }` or with a pattern, `({ id }) => …`.
- Conditions and lists whose content calls a method of a value that is not there yet.
- What is inside of `<>…</>`, and `style={{…}}`.
- Handlers with `?.`.
- What still cannot follow is reported as a warning.

**Fixed: the language**

- `({ a, b }) => …` as an arrow function.
- Operators, methods, conversions and attributes are those of JavaScript, and the same in
  server and browser. Entities, escapes in texts, nested templates and `for…of` over a text
  with emoji are read correctly.
- Texts between tags may contain any character. `me@example.com` and `#1` were errors.
- `(255).toString(16)` is `ff`; the base was ignored.
- Parsing no longer takes quadratic time for long texts.
- Diagnostics have the right code and position.

**Added:** `Lexer.unescape`, `substitutionEnd`, `numberOf` and `seekToken`; the parameter
`spread` of `Evaluator.collectProps`.

## 0.8.0

### Milestone v0.8.0 — Ecosystem & Plugins

- `CompilerPlugin` with `transformSource`, `transformModule`, `check`,
  `transformStylesheet` and `transformDocument`; `BuildPlugin` for `lahg build`.
  `LahgCompiler` takes a `PluginRegistry`, `LahgRuntime` a `PluginPipeline`.
- State passed as props stays alive in components without state: in text, attributes,
  class names, conditions, lists and handlers, through any number of components.
- Rows of a list that never changes can have handlers.
- Computed keys in objects. **Breaking** for exhaustive switches over `Expression`:
  there is a `ComputedPropertyExpression`.
- `children` is `undefined` when a component has none, and one that comes with
  `{...rest}` is kept. It used to be an object that rendered nothing.
- Handlers that do something the browser cannot evaluate are always reported. Some did
  nothing without a word.
- Fixed: `value` of `<select>` and `<textarea>` had no effect in the HTML.
- Fixed: text over several lines lost the space next to a tag on its first or last line.

### Milestone v0.7.0 — Production optimization

- Modules are simplified once after parsing: constant expressions, branches
  that are never taken, and markup that never changes. The output is the same;
  `LahgRuntime(optimize: false)`, or `LAHG_COMPILER_OPTIMIZE=false`, turns it
  off.
- An edited file invalidates itself and the modules that import it, not
  everything. `LahgRuntime(watchFiles: false)` never looks for changes.
- `Deferred` and `<Await>`: a page can be sent before all of its data is there;
  `PageCompiler.renderStreamed()`.
- `shakeModules()` removes modules and declarations nothing uses.
- `minifyCss()`, `rewriteCssUrls()`, `rewriteHtmlAssets()`, `AssetManifest`.
- `Await` is now the name of a built-in component. A component of that name in
  your own module takes precedence.

### Milestone v0.6.0 — CLI & Developer Experience

- Errors name their module: `LexerException`, `ParseException` and
  `LahgException` have a `file`, `LahgException` a `span` too. `sourceSpanOf()`
  and `diagnosticOf()` turn any of them into a position or a `Diagnostic`.
- Errors inside `${…}` of a template literal are reported where they are, and
  unterminated strings and templates where they begin.
- `Lexer`, `Token` and `TokenType` are public; `Parser` takes `collectSpans` and
  `file`, and the AST has the positions of names.
- `LahgRuntime.resolveSpecifier()`: the file an import refers to.
- New codes `LAHG1017` (native error) and `LAHG2003` (unused import).

### Before

- `rpc(name, args, {data, error, busy})`: the last argument names the state
  setters that receive the outcome; the same for `service(name).method(...)`.
- Handlers in a `.map()` row may read the row's item and index.
- **`ModuleMetadata`** — routes a module declares (`export const route`,
  `export const routes`), read from the AST without evaluating it; `Parser`
  exposes `exportedNames`.
- `%` keeps the sign of its left side and `/` by zero follows JavaScript
  (`-1 / 0` is `-Infinity`, `0 / 0` is `NaN`).

### v0.2.0 — Compiler & Server-Side Rendering

- **`CompilerOptions`** — per-call compile configuration: `lang`,
  `filename`, `title`, `meta`, `link`, `runtimeScriptUrl`,
  `emitHydration`, `warningsAsErrors`, with `validate()`/`copyWith()`.
  Options passed to a call replace the compiler's own (no field-wise
  merge).
- **`CompilationResult` grows** — `css` (collected stylesheet body),
  `hydration` (versioned `HydrationPayload`), `filename` and the
  `hydrationOrEmpty` convenience getter, alongside `html`,
  `diagnostics`, `success`, `errors`, `warnings`.
- **Source spans (Phase 3)** — every statement, expression and JSX node
  carries an optional `SourceSpan` (`src/shared/source_location.dart`)
  populated by the parser, so diagnostics can point at exact source
  ranges. Spans inside template-literal interpolations are `null` (the
  nested parser's offsets are substring-relative).
- **Duplicate-export detection (Phase 5)** — the parser rejects a second
  `export default` or a repeated named export (`LAHG1016`,
  `LahgErrorCodes.duplicateExport`); the interpreter enforces the same
  rule as a defense for modules built without the parser.
- **Hydration payload, schema v1 (Phase 10)** — `HydrationSerializer`
  builds a versioned, JSON-only payload (`HydrationPayload`,
  `HydrationIsland`) from a finished render: island id, root-relative
  component key, JSON-safe state, and the declarative `events`/`updates`/
  `rpcs` bindings merged from every element of the island (first
  expression wins per state key). `embeddableJson()` escapes `<`,
  U+2028 and U+2029 so the payload can never break out of its
  `<script type="application/json">`. `RenderResult` carries it as
  `hydration`/`hydrationOrEmpty`.
- **Page assembly injection (Phase 11)** — `PageCompiler` embeds the
  hydration `<script>` and, when `runtimeScriptUrl` is set, the
  `<script defer src>` before `</body>`; `LahgCompiler.compileDocument`
  and `compilePage` assemble complete documents from source strings or
  files (`renderSource`, `loadModuleSource`, `renderModuleSourceResult`).
- **Portable output** — island component keys are root-relative
  (`app/index.lah#1`), never absolute server paths, so documents are
  byte-identical across machines.
- **New suites** — `test/features_test.dart` (133 checks) and
  `test/e2e_test.dart` (50 checks, the Greeting/App end-to-end:
  content, props, CSS, document structure, payload, diagnostics,
  determinism), both wired into CI.

### Earlier

- **`LahgCompiler` facade** — a clean entry point for compiling `.lah` /
  `.jsx` source into HTML: `LahgCompiler().compile(source)` returns a
  `CompilationResult` with `html`, `diagnostics` and `success`. Wraps
  `LahgRuntime` and converts exceptions into structured diagnostics.
- **Structured diagnostics** — `Diagnostic` carries `code`, `message`,
  `severity`, `line`, `column`, `file`, `expected` and `received`.
  `LahgErrorCodes` defines stable error codes (`LAHG1001`–`LAHG1015`,
  `LAHG2001`). `toString()` produces a formatted report.
- **`CompilationResult`** — `html`, `diagnostics`, `success`, plus
  `errors` and `warnings` convenience getters.
- Engine tests: 150 checks. Compiler facade tests: 59 checks (`test/compiler_test.dart`).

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
