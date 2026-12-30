# lahg_compiler

The **lahg compiler** — translates modules written in LAH (Logic-Augmented
Hypertext), the language of `.lah` files, into the target a browser renders:
an HTML document + collected CSS + serialised island state + the declarative
`data-lahg-*` instructions that [`lahg_render`](../lahg_render) executes in
the browser.

| Stage | Where | What happens |
| --- | --- | --- |
| Front-end | `src/jsx/{lexer,parser,ast}` | `.lah` / `.jsx` → AST — one shared grammar |
| Middle-end | `src/jsx/interpreter.dart` (`LahgRuntime`, `Evaluator`) | evaluate the module: scope, hooks, islands, context |
| Codegen | the same emitter | HTML (escaped) + `data-lahg-*` + collected CSS + island state |
| Assembly | `src/page.dart` (`PageCompiler`) | hoist `<title>/<meta>/<link>`, inject `<style>`, wrap the skeleton |

## Pages

A `.lah` file contains no HTML skeleton. Its default export is the page:

```lahg
function Login() {
  return <main><h1>Masuk</h1></main>;
}

export default Login;
```

`PageCompiler` turns that into a full document:

1. evaluates the module through `LahgRuntime` (this package's engine),
2. hoists `<title>`, `<meta>` and `<link>` elements into `<head>`,
3. injects collected CSS (`import './styles.css'` and `` css`...` ``) as `<style>`,
4. wraps everything in a generated skeleton.

```dart
import 'package:lahg_compiler/lahg_compiler.dart';

final runtime = LahgRuntime(root: Directory('app'));
final compiler = PageCompiler(runtime: runtime, lang: 'id');

final html = compiler.render(File('app/login.lah'));
```

In practice you don't call this directly — [`lahg_server`](../lahg_server)
wires it into routing (`lahg.compiler`, or `lahg.render('login.lah')`).

## Structured and async rendering

```dart
// Structured result: document, its own CSS, warnings, island states.
final result = compiler.renderResult(File('app/login.lah'));
result.html; result.css; result.warnings; result.state;

// Futures resolved at every render boundary (async data, async globals):
final html  = await compiler.renderAsync(File('app/login.lah'));
final done  = await compiler.renderResultAsync(File('app/login.lah'));

// Warnings (non-analyzable island handlers, ...) reach your logger:
final compiler = PageCompiler(
  runtime: runtime,
  onWarning: (warning) => stderr.writeln(warning),
);
```

`render` / `renderResult` share the runtime's server-wide CSS registry;
the `*Result` variants start a fresh registry per page and replay only the
modules that page pulled in, with class names content-hashed so identical
rules collapse into one class.

## The compiler facade

`LahgCompiler` is the one entry point that turns source into a complete
result — HTML, collected CSS, hydration metadata and structured
diagnostics in a single call, never an exception:

```dart
import 'package:lahg_compiler/lahg_compiler.dart';

final compiler = LahgCompiler();

final fragment = compiler.compile('<p className={css`color: red`}>hi</p>');
final document = compiler.compileDocument(source, filename: 'index.lah');
final page = compiler.compilePage(File('app/index.lah'));

fragment.html;        // bare markup
document.html;        // complete <!DOCTYPE html> document
document.css;         // collected stylesheet body
document.hydration;   // versioned HydrationPayload (null when empty/off)
document.diagnostics; // structured Diagnostic list (code, line, column, span)
document.success;     // errors.isEmpty
```

`CompilerOptions` configures a compile: `lang`, `filename`, `title`,
`meta`, `link`, `runtimeScriptUrl`, `emitHydration`, `warningsAsErrors`.
Options passed to a call **replace** the compiler's own (no field-wise
merge), so every call is reproducible on its own. Diagnostics carry stable
codes — including `LAHG1016` for a duplicate `export default`/named
export — and parser nodes carry `SourceSpan`s for precise positions.

## Hydration payload (schema v1)

The islands of a page carry their state and bindings in `data-lahg-*` attributes, and the
browser needs nothing else. `RenderResult.hydration` describes the same for tools and tests:

```json
{
  "version": 1,
  "islands": [
    {
      "id": "island-1",
      "component": "app/index.lah#1",
      "state": {"count": 0},
      "events": {"click": ["count"]},
      "updates": {"count": "count + 1"}
    }
  ]
}
```

- `version` — consumers must reject unknown versions.
- `islands` — creation order, deterministic for a given render.
- `component` — root-relative instance key (`module.lah#n`); never an
  absolute server path, so output is portable across machines.
- `state` — JSON-safe initial state. A value JSON cannot represent
  degrades to a string and raises the `LAHG2002` warning
  (`warningsAsErrors: true` turns it into a build failure).
- `events` / `updates` / `rpcs` — declarative bindings merged from every
  element of the island in render order (first expression wins per state
  key). No code is ever serialized; the runtime evaluates the expression
  sources itself, and explicit `data-lahg-*` attributes stay in the DOM.
- `queries` — pending service queries, resolved by the browser runtime
  through `ServiceStub`.

`HydrationPayload.embeddableJson()` escapes `<`, U+2028 and U+2029, so it can stand in a
`<script>` element. A page that is sent in parts ends with
`<script type="application/json" id="__lahg_hydration__">` when an island in it uses something
of the one around it that was not known before.

## Engine: HTML + JSX + CSS

HTML is the *skeleton* of the page; JSX files are *components* that fill it:

```html
<!-- index.html -->
<!DOCTYPE html>
<html>
<body>
  <div module="app.jsx"></div>
</body>
</html>
```

```dart
import 'package:lahg_compiler/lahg_compiler.dart';

final runtime = LahgRuntime(root: 'app');

runtime.renderJsx('<h1 className="title">Halo World</h1>'); // snippet → HTML
runtime.renderModule('app.jsx');                            // module → HTML
runtime.css.render();                                       // collected CSS
```

| Layer | Role |
| --- | --- |
| `index.html` | Document skeleton; any element with `module="*.jsx"` is filled with that module's rendered output. |
| `*.jsx` / `*.lah` | Components: `function`, `return`, JSX, `import`/`export default`. |
| CSS | `import './styles.css'`, inline `style={{...}}` objects, `className`, CSS-in-JS `` css`...` `` templates. |

### JSX features

- Host elements (`<div>`, `<span>`), fragments (`<>...</>`) and components
  (capitalized names, resolved from the module scope or imports).
- Attributes: `className` → `class`, `htmlFor` → `for`, hyphenated names
  (`data-id`, `aria-label`), boolean attributes, `style={{...}}` objects.
  `on*` handlers and `key`/`ref` are dropped (server-side only).
- Children: text (escaped), expression containers `{...}`, `{cond && <x/>}`,
  ternaries, `{items.map((item, i) => <li>{item}</li>)}`.
- Components receive `props` plus `props.children`; destructuring works:
  `function Card({ title, children })`. `children` is `undefined` when nothing stands
  between the tags.
- `value` works on `<select>` and `<textarea>` like on `<input>`: the option that has it
  is selected, the text is the content.
- Statements: `import`, `export default`, `function`, `const`/`let`/`var`,
  `return`, `if`/`else`, `throw`, expression statements, blocks, `for`,
  `for...of`/`for...in`, `while`, `do...while`, `break`/`continue`,
  `try`/`catch`/`finally`.
- What is missing and what differs from JavaScript is in
  [the language](../../docs/language.md).
- Expressions: literals, template literals with `${}`, objects with spreads
  and shorthand, arrays, arrow functions, calls, member access (with
  optional chaining `a?.b`, `a?.()`, `a?.[k]`), binary/logical/unary
  operators, ternaries, assignment (`=`, `+=`, ..., `??=`, `&&=`, `||=`),
  update (`++`, `--`), rest/spread (`...args`, `{...rest}`), destructuring
  declarations (`const [a, b = 1] = xs`, `const { x, y: z } = obj`), computed
  keys (`{...values, [name]: value}`).
  String/array helpers (`map`, `filter`, `join`, `split`, `toUpperCase`,
  ...) are available.
- `await`/`async` are not part of the language: pass Futures through the
  async APIs instead.

### CSS

```jsx
import './styles.css';              // verbatim file, injected into <head>

<h1 className="title">Hi</h1>       // className → class attribute
<p style={{ fontSize: 12 }}>Hi</p>  // inline object → style="font-size: 12px;"
<p className={css`color: red;`}>Hi</p> // CSS-in-JS → .lahg<hash> {color: red;}
```

`` css`...` `` returns a generated class name and registers the rule; full
rule sets (content containing `{`) are registered as global CSS. Class names
are a content hash of the declarations, so the same declarations always map
to the same class — in any render, in any registry.

### State, context and islands

```jsx
const Theme = createContext('terang');   // context + <Theme.Provider value=...>

function Counter() {
  const [count, setCount] = useState(0); // state cell, paired by destructuring
  return <button onClick={() => setCount(count + 1)}>{count}</button>;
}
```

- Hooks: `useState`, `useReducer`, `useMemo`, `useCallback`, `useRef`, `useEffect`,
  `useId`, `useContext`, and functions of your own that call them. They only resolve during a render (calling them outside a
  component raises a clear error).
- A component that calls `useState`, declares `cycle.state(...)` or runs
  `cycle.query(...)` becomes an **island**: its root element
  gets `data-lahg-island` + `data-lahg-state` (the serialised state), and
  codegen derives what the browser runtime needs — `data-lahg-on`
  (event → state keys), `data-lahg-update` (state key → expression),
  `data-lahg-rpc` (`rpc()` calls; an event handler written
  `service('todos').toggle({...})` compiles to the same
  `{"action": "todos.toggle", "args": {...}}` payload),
  `data-lahg-query` (render-time service queries, see below) — plus
  automatic `data-lahg-bind`, `-value`, `-class` and `-attrs` bindings for
  state-driven attributes. Manual `data-lahg-*` attributes always win.
- Handlers change state, call the server and open pages, directly or through functions.
  Functional updates and reducers become expressions as well. One that does several of
  these, or some under a condition, becomes a list of steps in `data-lahg-run`. What the
  browser cannot run, such as a loop, is reported as a warning, and the handler left out.
- Constants, `useMemo`, contexts and what hooks of your own return are followed back to
  the state they are made of.
- Conditions (`&&`, `||`, `??`, `? :`) and `list.map((item, i) => …)` become blocks the
  browser runtime can switch, in any combination: markup between comments, with
  `<template>`s for what is not shown and for new rows. The same goes for what stands in
  `<>…</>`. What cannot follow the state, such as `list.reduce(…)`, is rendered
  once and reported as a warning; see
  [the language](../../docs/language.md#in-the-browser).
- State stays alive in props: a component without state may use it in text,
  attributes, conditions, lists and handlers, also through `{...rest}` and through
  further components. An `if` or early `return` that depends on state is decided once,
  when rendering, and reported. The same goes for a component with state of its own: it follows
  [its props](../../docs/language.md#components-with-state-of-their-own), and may call what it is given.
- Assignments to state (`count += 1`) are written back to the state cell,
  so the markup, `RenderResult.state` and the derived bindings agree.
- Effects queued with `useEffect` run after the markup is complete, on the server only.
  One that changes the state whenever something else does is reported.
- `LahgRuntime.tryPage(path)` finds what would be reported without the data of a page.

### The `cycle` API

A component may take `cycle` as its second parameter — the order-independent
twin of the hooks, with async queries and services built in:

```jsx
function TodoList(props, cycle) {
  const filter = cycle.state('semua');                 // .value / .set(v) / .update(fn)
  const todos = cycle.query('todos.list', { page: 1 }); // busy / success / error

  // One element, with the conditions inside: they change when the answer arrives.
  return (
    <section>
      {todos.isBusy ? <p>Memuat…</p>
        : todos.isError ? <p>Gagal: {todos.error.message}</p>
        : <ul>{todos.data.items.map((t) => <li key={t.id}>{t.title}</li>)}</ul>}
    </section>
  );
}
```

- `cycle.state(initial, {share, keep})` → `{value, set(v), update(fn), key}`. Components that
  give the same name as `share` have the
  [state together](../../docs/language.md#shared-state), and `keep: true` has it on the
  other pages, too. It may be
  called inside conditionals — unlike `useState`, which needs a fixed call
  order. What it holds is its `value`: `{title}` in place of `{title.value}`
  is reported. It may be passed on whole: `<Field state={title} />`.
- `cycle.query('todos.list', input)` → `{status, data, error, isIdle, isBusy,
  isSuccess, isError}`: what a server function answers, asked by the browser; see
  [queries](../../docs/language.md#queries). It is asked again when state in the input
  changes. `cycle.query(fn, deps)` takes a
  function instead. A synchronous result renders immediately; a
  `Future` renders as `busy` and is resolved by the browser runtime.
- `cycle.action(name, {data, reset, reload, open, expect})` → `{status, data, error, isIdle, isBusy,
  isSuccess, isError, of(key), run(input)}`: a call of a server function that
  an event handler starts with `run`. It is idle in the markup; see
  [actions](../../docs/language.md#actions).
- `cycle.service(name)` is the server-side stub for a Dart
  `lahg.service(name)` registry method; call it as `stub.call('method',
  {args})`. Inside `cycle.query` the render
  records the call as **`data-lahg-query`** on the island root; the browser
  runtime issues it through its `ServiceStub` and writes the answer into the
  state key the component reads (renaming that cell rewrites the key, so the
  binding never goes stale).
- `cycle.element()`, `cycle.on(event, handler, {key, inside, outside, when})`,
  `cycle.after(ms, handler, {when})`, `cycle.every(ms, handler, {when})` and
  `cycle.window` are for the page in the browser; see
  [elements, keys and the window](../../docs/language.md#elements-keys-and-the-window).
  What there is stands in [`lahg_dom`](../lahg_dom/README.md). They become
  `data-lahg-ref`, `-listen`, `-timers`, `-window` and steps in `data-lahg-run`.
- `cycle.effect(fn, deps)`, `cycle.cleanup(fn)`, `cycle.memo(fn, deps)`,
  `cycle.ref(initial)` and `cycle.id()` round out the API.

### Async rendering

Futures are awaited at render boundaries — globals, props, component return
values and expression containers. There is no `await` keyword in JSX.

```dart
await runtime.renderModuleAsync('app.jsx', globals: {'user': fetchUser()});
await runtime.renderJsxAsync('<p>{loadName()}</p>', globals: {...});
```

The synchronous APIs reject a `Future` with a message pointing here.

### Streaming

A `Future` in the props holds back the whole page. Wrapped in `Deferred` it is
only awaited where the page shows it:

```dart
final result = await compiler.renderStreamed(
  File('app/post.lah'),
  props: {'post': post, 'comments': Deferred(loadComments())},
  write: (html, {required last}) async => response.write(html),
);
if (result != null) response.write(result.html); // nothing had to be awaited
```

```jsx
<Await value={comments} error={<p>Comments are not available.</p>}>
  {(list) => <ul>{list.map((c) => <li>{c.text}</li>)}</ul>}
</Await>
```

Pieces come in the order of the page; there is no reordering by scripts. `error`
is shown when the Future fails; without it the render fails. A `<title>` or
`<meta>` inside of `<Await>` comes too late for the `<head>` and is reported,
styles found late are added at the end. `renderAsync` waits for everything and
gives the same document in one piece.

### API

```dart
// Module renderer (root = directory holding the JSX/CSS files):
final runtime = LahgRuntime(root: 'app', cacheModules: true);
runtime.renderJsx('<b>hi</b>');     // a raw JSX snippet
runtime.renderModule('app.jsx');    // one module file -> HTML
runtime.css.render();               // collected CSS body

// Document rendering (skeleton + module placeholders + CSS injection):
final document = HtmlDocument(htmlSource);
final html = document.render(
  renderModule: (path) => runtime.renderModule(path),
  css: () => runtime.css.render(),
);

// Errors: LahgException (runtime), ParseException (JSX syntax),
// LexerException (JSX tokenization)

// Package resolution (the `package:` specifier, see "Packages"):
PackageConfig.find(Directory('app'));   // .dart_tool/package_config.json, or null
runtime.packageConfig;                  // the same, cached and re-read on change

// Version traceability:
lahgCompilerVersion;   // '1.8.0'
```

## Optimization

After parsing, each module is simplified once (`src/optimizer/`):

| Pass | What it does |
| --- | --- |
| `constant_folding` | works out expressions of literals and of constants that are never reassigned, with the operators the interpreter uses |
| `dead_code` | drops branches that are never taken and statements after `return`; keeps declarations and anything with an effect |
| `static_markup` | prints elements without expressions, handlers or components to HTML once |

The document is the same with and without; `test/optimizer_test.dart` compares
both. `LahgRuntime(optimize: false)` or `LAHG_COMPILER_OPTIMIZE=false` turns it
off, for example to look into a suspected difference.

`shakeModules()` works on a whole application and gives back sources without the
modules and declarations nothing uses. It keeps whatever it cannot decide:
modules with effects, and names that appear elsewhere. `lahg build` uses it.

**Incremental compilation.** `LahgRuntime` keeps parsed and evaluated modules.
When a file changes, it and its importers are compiled again, nothing else.
`cacheModules: false` turns this off, `watchFiles: false` skips looking for
changes.

## Packages

A `.lah` file that ships inside a package is imported by name, exactly like
a Dart `package:` URI. Resolution reads the app's
`.dart_tool/package_config.json` — the file `pub get` writes — so installing
a package is all the wiring there is:

```lahg
import Badge from 'package:lahg_ui/primitives/badge.lah';
import 'package:lahg_ui/styles/tokens.css';
```

| Specifier | Resolves against |
| --- | --- |
| `package:<name>/<path>` | `<package root>/<packageUri>/<path>` (usually `<package>/lib/<path>`); the package must be listed in the config |
| anything else | the importing file's directory — the behaviour the framework has always had |

The grammar is a contract, tested in `test/engine.dart`:

- **Nothing is guessed.** A bare specifier (`lahg_ui/primitives/badge.lah`) stays a
  relative path exactly as before; only the explicit `package:` scheme means
  a package.
- **`lib/` is the boundary.** The normalised result must stay inside the
  package's `packageUri`, so `package:x/../../other` can never reach a
  sibling directory of the package.
- **Relative imports inside a package keep working** — they resolve against
  the package's own file, not against the app, so a package is portable.
- **Failures are explicit.** A missing config, an unlisted package, a
  malformed specifier and an escaping path each raise their own
  `LahgException`; there is no silent downgrade to relative-only imports.
- **No restart for a new config.** The file is re-read when its mtime
  changes, and a *missing* config is never remembered — `pub get` after the
  server started is picked up by the next request.
- **Package files are modules, not assets.** `lahg_server` still resolves
  assets under the app root only — and treats `.dart_tool` as a private
  path — so a package's sources and the config itself are never served
  over HTTP.
- A stylesheet imported from a package keeps a portable registry key
  (`/* package:lahg_ui/styles/tokens.css */`) instead of an absolute server path.

## Plugins

`LahgCompiler(plugins:)` and the server run `CompilerPlugin`s:
they change the text or the syntax tree of modules, report problems, and change
stylesheets and finished pages. `BuildPlugin`s take part in `lahg build`. See the
[guide](../../docs/plugins.md) and
[example/compiler_plugin.dart](example/compiler_plugin.dart).

## Guarantees

- **One grammar, one pipeline.** `.lah` and `.jsx` are parsed by the same
  front-end; the browser half (`lahg_render`) executes exactly the subset
  this package's codegen emits — that contract is source-tested on both
  sides.
- **Composable.** The skeleton is added only when the file is the page
  entry. Imported by another module, the same file renders as a bare
  component.
- **Errors stay precise.** `ParseException`/`LexerException` keep their
  line/column in the `.lah` file; missing default export raises
  `LahgException`.

## Title fallback

If the component renders no `<title>`, the file name becomes the title:
`login.lah` → `Login`, `halaman/index.lah` → `Halaman`.

## Tests

```bash
dart analyze .
dart run test/test.dart          # PageCompiler: golden document, hoisting, composability, errors
dart run test/engine.dart        # engine: JSX, CSS, hooks/islands & cycle queries, async,
                                 # package imports (happy/negative/edge/regression), regressions
dart run test/compiler_test.dart # facade: diagnostics, error codes, result fields
dart run test/features_test.dart # options, source spans, duplicate exports, hydration, assembly
dart run test/optimizer_test.dart # optimizer passes, tree shaking, incremental compilation
dart run test/assets_test.dart   # CSS minifier, addresses in CSS and HTML
dart run test/streaming_test.dart # Deferred, <Await>, renderStreamed
dart run test/props_test.dart    # state behind props, handlers, children, field values
dart run test/hooks_test.dart    # state behind constants, reducers, contexts and hooks
dart run test/plugins_test.dart  # compiler plugins
dart run test/security_test.dart # hostile data, broken and endless source
dart run test/e2e_test.dart      # end-to-end: Greeting/App -> document, CSS, payload, determinism
```

Routing, HTTP and end-to-end document tests live in
[`lahg_server`](../lahg_server); the browser runtime lives in
[`lahg_render`](../lahg_render).
