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
| Diagnostics | syntax errors, imports that are not found, names nobody declared, unused imports |
| Completion | names in scope, hooks, built-ins, components |
| Go to definition | of names, components and imports, in other files too |
| Document symbols | what a module declares |
| Formatting | whole documents |

Not there: hover, rename, find references, formatting of a selection, checks of
types or props.

Documents are analyzed as they are in the editor, saved or not. A syntax error
hides other problems of the same file, since the parser stops at the first one.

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
