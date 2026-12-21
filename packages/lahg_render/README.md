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
  `return`, `if`/`else`, `throw`, expression statements.
- Expressions: literals, template literals with `${}`, objects with spreads,
  arrays, arrow functions, calls, member access, binary/logical/unary
  operators, ternaries. String/array helpers (`map`, `filter`, `join`,
  `split`, `toUpperCase`, ...) are available.

## CSS

```jsx
import './styles.css';              // verbatim file, injected into <head>

<h1 className="title">Hi</h1>       // className → class attribute
<p style={{ fontSize: 12 }}>Hi</p>  // inline object → style="font-size: 12px;"
<p className={css`color: red;`}>Hi</p> // CSS-in-JS → .lahg1 {color: red;}
```

`` css`...` `` returns a generated class name and registers the rule; full
rule sets (content containing `{`) are registered as global CSS.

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
```

## Tests

```bash
dart analyze .
dart run test/test.dart   # happy path, negative, edge case, regression
```

Routing, HTTP and end-to-end document tests live in
[`lahg_server`](../lahg_server).
