# lahg_language_server

Editor support for `.lah` files: a language server, and the analysis behind it
as a library.

It has no parser of its own. Everything is derived from the lexer, parser and
import resolver of `lahg_compiler`, so an editor agrees with what the server
runs.

## The server

`lahg language-server` (from [lahg_cli](../lahg_cli)) speaks the
[Language Server Protocol](https://microsoft.github.io/language-server-protocol/)
over standard input and output:

| Feature | |
|---|---|
| Diagnostics | syntax errors, imports that are not found, names nobody declared, unused imports, an element or component without something it needs, server functions and pages that are misspelled |
| Completion | names in scope, hooks, built-ins; tags with [what they need](#completion); attributes, and what they may be; the tag to close; members after a dot |
| Hover | what a component, function, prop or member is: [its comment, and what it takes](#explanations) |
| Go to definition | of names, components, imports, server functions and pages, in other files too |
| Document symbols | what a module declares |
| Formatting | whole documents |

Not there: rename, find references, formatting of a selection, and checks of types. A misspelled
attribute, prop or method is reported when it is almost another one; the rest of what is found is
[listed here](../../docs/language.md#mistakes-that-run).

Documents are analyzed as they are in the editor, saved or not. Syntax errors
hide the other problems of a file. Of these there is one for each function or constant, as long as the
code is indented.

### Completion

- **A tag comes with what it needs.** `img` writes `<img src="" alt="" />`, and `Menu` of `lahg_ui`
  `<Menu label="" items={} />`. Tab goes from one to the next, if the editor has snippets. Only the
  name is written when the tag is there already.
- **A component that is not imported** is proposed too, and picking it adds the import: components of
  the application, and of the packages in `dependencies` of `pubspec.yaml`. An import of the same
  module is extended. Left out are pages (`views/`, unless the name begins with `_`), components
  that import the file themselves, and modules with `@internal` in a comment.
- **Imports:** files, also in `package:`, and the names in `import { … } from './parts.lah'`.
- **What is missing comes first** among the attributes, marked as required. What the tag has is not
  proposed again.
- **Values** in quotes: those of HTML (`type="email"`), the ones a component allows
  (`variant="outline"`), ids of the file for `htmlFor` and the like, and classes for `className`.
  These are of the stylesheets that the module imports, itself or through others; when there are
  none, of all stylesheets of the application. `style={{ }}` has the properties of CSS.
- **Members** of `cycle.state`, `cycle.query`, `cycle.action` and `cycle.element`, of events, and of
  texts, numbers, lists and objects that are written in the file. What comes from the server is not
  known: after `tasks.data.` there is nothing.

A component says what it needs with the functions of `package:lahg_ui/utilities/check.lah`, or
others of the same names, before anything else in its body:

```jsx
import { oneOf, required } from 'package:lahg_ui/utilities/check.lah';

function Price({ amount, currency = 'IDR' }) {
  required('Price', 'amount', amount !== null);
  oneOf('Price', 'currency', currency, ['IDR', 'USD']);
  return <b>{currency} {amount}</b>;
}
export default Price;
```

`required` also throws when the component is rendered; `expected` is the same for the editor only, for
a prop that the component can be shown without. `'name or id'` is for two props of which one is
enough, and `named` for a component that needs a text or an `aria-label`. What is asked for inside of an `if` is not counted, and neither is a prop
only because it has no default.

### Server functions and pages

The server reads the Dart code of the application to know its names. It does not run it.

- `cycle.query('|')`, `cycle.action`, `reload` and `rpc` propose the server functions, with what each
  takes, and `service('tasks').` its methods. Hovering over a name shows the comment above its
  registration, and "go to definition" opens the Dart file there.
- `cycle.navigator.to('|')`, `open`, `href` and `action` propose the pages in `views/`, and the
  addresses of `app.get`, `app.post`, `app.group` and the like. A link gets no address with an `:id`
  in it, since nothing would fill that in.
- **LAHG2007** warns of a function, and **LAHG2008** of an address, that there is not, when there is one
  of almost the same name: `did you mean "tasks.list"?`. If nothing is similar, nothing is said: it
  may come from a package.

What is worked out while the server runs is not known. Where the code has a name such as
`'$group.list'`, no function is called wrong, and after `app.group('/api', routes)` no address below
`/api`. Dart files count as they are saved, and are read again when a `.lah` file changes.

### Explanations

Hovering over a name explains it, and so do suggestions. What there is to say comes from the code:

- **A component or a function:** its parameters, and the comment right above it, in Markdown. A
  component also says what it needs and what a prop may be.
- **A prop:** what it is without a value, whether it is needed, what it may be, and the sentences of
  the component's comment that name it in backticks.
- **Members** of `cycle`, state, queries, actions, elements and events, and what needs no import, such
  as `useState`. Attributes are explained where LAH differs from plain HTML: `key`, `ref`,
  `onEnterView`.

```jsx
// The price of something. With `old`, that one is crossed out next to it.
function Price({ amount, old, currency = 'IDR' }) {
```

An empty line between the comment and the function separates them.

## The library

```dart
import 'package:lahg_language_server/analysis.dart';

final project = LahgProject(Directory('my_app'));
for (final diagnostic in project.check('my_app/views/index.lah', page: true)) {
  print(diagnostic);
}
final tidy = formatSource(source);
```

`formatSource` changes white space only: it verifies that the result has the same
tokens and otherwise returns the source as it was.
