# lahg_render

Rendering engine for **HTML + JSX + CSS** in pure Dart (no browser, no
JavaScript runtime).

HTML is the *skeleton* of the page. JSX files are *components* that fill the
skeleton with rendered markup.

```html
<!-- index.html -->
<!DOCTYPE html>
<html>
<body>
  <div module="app.jsx"></div>
</body>
</html>
```

```jsx
// app.jsx
import './styles.css';

function App() {
  return <h1 className="title">Halo World</h1>;
}

export default App;
```

```dart
import 'package:lahg_render/lahg_render.dart';

final runtime = LahgRuntime(root: 'app');

// Raw JSX snippet -> HTML string
runtime.renderJsx('<h1 className="title">Halo World</h1>');

// A module file -> its rendered output
runtime.renderModule('app.jsx');

// CSS collected from imports and CSS-in-JS templates
runtime.css.render();
```

This package only renders. For a ready-to-use HTTP server with automatic
routing (every `*.html` under the root becomes a route, static assets,
`404.html`), see [`lahg_server`](../lahg_server).

## Concepts

| Layer | Role |
| --- | --- |
| `index.html` | The document skeleton. Any element with `module="*.jsx"` is filled with that module's rendered output. |
| `*.jsx` | Components: `function`, `return`, JSX, `import`/`export default`. |
| CSS | `import './styles.css'`, inline `style={{...}}` objects, `className`, and CSS-in-JS `` css`...` `` templates. |

## JSX features

- Host elements (`<div>`, `<span>`), fragments (`<>...</>`) and components
  (capitalized names, resolved from the module scope or imports).
- Attributes: `className` → `class`, `htmlFor` → `for`, hyphenated names
  (`data-id`, `aria-label`), boolean attributes, `style={{...}}` objects.
  `on*` handlers and `key`/`ref` are dropped (server-side only).
- Children: text (escaped), expression containers `{...}`, `{cond && <x/>}`,
  ternaries, `{items.map((item, i) => <li>{item}</li>)}`.
- Components receive `props` plus `props.children`; destructuring works:
  `function Card({ title, children })`.
- Statements: `import`, `export default`, `function`, `const`/`let`/`var`,
  `return`, `if`/`else`, `throw`, expression statements, blocks, `for`,
  `for...of`/`for...in`, `while`, `do...while`, `break`/`continue`,
  `try`/`catch`/`finally`.
- Expressions: literals, template literals with `${}`, objects with spreads
  and shorthand, arrays, arrow functions, calls, member access (with
  optional chaining `a?.b`, `a?.()`, `a?.[k]`), binary/logical/unary
  operators, ternaries, assignment (`=`, `+=`, ..., `??=`, `&&=`, `||=`),
  update (`++`, `--`), rest/spread (`...args`, `{...rest}`), destructuring
  declarations (`const [a, b = 1] = xs`, `const { x, y: z } = obj`).
  String/array helpers (`map`, `filter`, `join`, `split`, `toUpperCase`,
  ...) are available.
- `await`/`async` are not part of the language: pass Futures through the
  async APIs (below) instead.

## CSS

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

## State, context and islands

```jsx
const Theme = createContext('terang');   // context + <Theme.Provider value=...>

function Counter() {
  const [count, setCount] = useState(0); // state cell, paired by destructuring
  return <button onClick={() => setCount(count + 1)}>{count}</button>;
}
```

- Hooks: `useState`, `useRef`, `useEffect`, `useMemo`, `useId`,
  `useContext`. They only resolve during a render (calling them outside a
  component raises a clear error).
- A component that calls `useState` becomes an **island**: its root element
  gets `data-lahg-island` + `data-lahg-state` (the serialised state), and
  the render derives what the browser runtime needs:
  `data-lahg-on` (event → state keys) and `data-lahg-update`
  (state key → expression) from `onClick={() => setCount(count + 1)}`,
  plus automatic `data-lahg-bind`, `data-lahg-value`, `data-lahg-class`
  and `data-lahg-attrs` bindings for state-driven attributes.
  Manual `data-lahg-*` attributes always win; handlers that cannot be
  derived are reported as warnings instead of breaking the render.
- Assignments to state (`count += 1`) are written back to the state cell,
  so the markup, `RenderResult.state` and the derived bindings agree.
- Effects queued with `useEffect` run after the markup is complete.

## Async rendering

Futures are awaited at render boundaries — globals, props, component return
values and expression containers. There is no `await` keyword in JSX.

```dart
await runtime.renderModuleAsync('app.jsx', globals: {'user': fetchUser()});
await runtime.renderJsxAsync('<p>{loadName()}</p>', globals: {...});
```

The synchronous APIs reject a `Future` with a message pointing here.

## Structured results

```dart
final result = runtime.renderModuleResult('app.jsx');   // or ...ResultAsync
result.html;      // rendered markup
result.css;       // CSS collected by *this* render only (isolated registry)
result.state;     // island id -> state map, for hydration
result.warnings;  // e.g. event handlers the browser runtime cannot evaluate
result.styleTag(); // '<style>...</style>' ready for <head>
```

`renderModule`/`renderJsx` keep the legacy shared registry; the `*Result`
APIs start from an empty one and replay only the modules' own CSS plan.

## API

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

// Version traceability (matches the X-Lahg-Version header lahg_server sends):
lahgRenderVersion;   // '0.2.0'
```

## Tests

```bash
dart analyze .
dart run test/test.dart   # happy path, negative, edge case, regression
```

Routing, HTTP and end-to-end document tests live in
[`lahg_server`](../lahg_server).
