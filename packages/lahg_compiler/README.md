# lahg_compiler

Assembles complete HTML documents from **`.lah` page modules** — the single
file format for lahg pages, with the exact syntax of JSX.

A `.lah` file contains no HTML skeleton. Its default export is the page:

```lahg
function Login() {
  return <main><h1>Masuk</h1></main>;
}

export default Login;
```

`PageCompiler` turns that into a full document:

1. evaluates the module through `LahgRuntime` (the `lahg_render` engine),
2. hoists `<title>`, `<meta>` and `<link>` elements into `<head>`,
3. injects collected CSS (`import './styles.css'` and `` css`...` ``) as `<style>`,
4. wraps everything in a generated skeleton.

```dart
import 'package:lahg_compiler/lahg_compiler.dart';
import 'package:lahg_render/lahg_render.dart';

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

## Guarantees

- **No syntax translation.** `.lah` and `.jsx` are parsed by the same engine;
  only page assembly happens here.
- **Composable.** The skeleton is added only when the file is the page entry.
  Imported by another module, the same file renders as a bare component.
- **Errors stay precise.** `ParseException`/`LexerException` keep their
  line/column in the `.lah` file; missing default export raises
  `LahgException`.

## Title fallback

If the component renders no `<title>`, the file name becomes the title:
`login.lah` → `Login`, `halaman/index.lah` → `Halaman`.

## Tests

```bash
dart analyze .
dart run test/test.dart   # golden document, hoisting, composability, errors
```
