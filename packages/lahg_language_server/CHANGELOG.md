# Changelog

## Unreleased

- `export { a } from './b.lah'` is understood: names that the other module does not export are
  reported, and its names and files are completed.
- A component that a module only passes on is completed with its props.

## 2.4.0

- **Syntax errors of a whole file**, one for each function or constant that has any, and not only the
  first. In the library: `SourceModule.errors`.
- **The cases of `view` are checked:** LAHG2013 warns of a case that is no status, and when there is none
  for `error`. In the library: `ModuleNames.statuses`, `unknownCases` and `withoutError`.
- **The new syntax is known:** completion and hover for `Math`, `sort` and `flat`; names in
  `export { … }` lead to what they name, are proposed for import, and are reported when there is no
  such name (LAHG1015).
- **Mistakes that run are reported**, as warnings:
  - undefined names in event handlers and effects too, and names that are used before they are
    declared, or assigned to without being declared (LAHG1009);
  - methods that there are not, such as `items.toSorted()` or `name.value.toUpprCase()`, and what `Math`
    does not have (LAHG1010);
  - attributes and props that are almost others, such as `<a hreff="/">` (LAHG2005);
  - a `const` that is assigned to again (LAHG2009), a name that is declared twice (LAHG2010), a
    missing comma (LAHG2011), and what is made and not used: markup without a `return`, and the new
    list of `items.sort();` (LAHG2012).
- In the library: `ModuleNames.early`, `assignedConstants`, `duplicates`, `unusedMarkup`,
  `unusedLists`, `unknownMethods` and `unknownMath`, `SourceModule.missingCommas`, `exports` and
  `exportedNames`, `Declaration.value`, `isConstant` and `end`.

## 2.3.0

- **Hover**, and explanations in completion: the comment above a component or function, its parameters,
  what it needs and what its props may be; members of `cycle` and of what it makes; hooks. In the
  library: `explanationAt`, `Explanation` and `Suggestion.explanation`.
- **Server functions and pages are known**, from the Dart code of the application and its `views/`:
  completion, hover and "go to definition" in `cycle.query`, `cycle.action`, `reload`, `rpc`,
  `service`, `cycle.navigator`, `href` and `action`.
- LAHG2007 and LAHG2008 warn of a server function and of an address that there is not, when one of
  almost the same name exists.

## 2.2.0

- LAHG2006 warns of an element or a component that goes without something it needs: an `<img>`
  without `src` or `alt`, or a prop that the component asks for with `required`, `expected` or `named` of
  `package:lahg_ui/utilities/check.lah`. `{...rest}` may have it, so nothing is said then.
- **Completion writes a tag with what it needs**, `<img src="" alt="" />`, with places to fill in
  for editors that have snippets: `Suggestion.snippet`.
- **Completion imports components**: those of the application and of the packages it depends on are
  proposed without an import, which is added (`Suggestion.import`). `@internal` in a comment of a
  module keeps its components out.
- Completion of `package:` paths, and of the names in `import { … } from '…'`.
- Required attributes that are missing come first (`Suggestion.isFirst`), and those the tag has are
  not proposed again. `rest` of `{...rest}` is no longer proposed as a prop.
- Completion of what an attribute may be, of classes and ids, of the properties in `style={{ }}`,
  and of the tag to close. `SuggestionKind.value` is new.
- Completion of members: of state, queries, actions, events, and values written in the file.
- Inside of quotes, comments and the text between tags, names of the code are not proposed any more.
- `LahgProject.filesIn` and `LahgProject.packages`, `ModuleNames.elements`.

## 2.1.0

- `defaultValue` and `defaultChecked` are reported as a warning, LAHG2005: no browser knows them,
  and `value` and `checked` do what they are meant for. `defaultValue` is not proposed any more.
- Proposes `onEnterView` and `onLeaveView`.

## 2.0.1

- No changes since 2.0.0.

## 2.0.0

- **Breaking:** `.jsx` files, `.html` pages, the import of one, and scripts of the application
  are errors (LAHG2004). They were warnings. A script of another site still is one.
- A script whose address begins with that of another site is taken for one of that site, as in
  ``src={`https://maps.example/js?key=${key}`}``.

## 1.9.0

- The warnings of `.jsx` and `.html` files name `lahg migrate`.
- `onclick="…"` and `href="javascript:…"` are reported as LAHG2004, as `<script>` is.
- `ownScripts` finds the scripts of an application in a module.

## 1.8.0

- Completion of `cycle.window.confirm`.

## 1.7.0

- No changes since 1.6.0.

## 1.6.0

- LAHG2004 warns of code that is neither LAH nor Dart: `<script>` in a component, `.jsx`
  files, and `.html` pages and skeletons. `foreignFile` does so for a path.
- Completion of what `cycle.window` and an element from `cycle.element()` have, and of more
  events.
- A file changed twice at the same moment is tried again.

## 1.5.1

- No changes since 1.5.0.

## 1.5.0

- LAHG1018 for options that `cycle.state()` does not have, and LAHG2001 for shared state
  with different first values or a name that is probably misspelled.

## 1.4.0

- Completion after `cycle.` and `cycle.navigator.`.
- LAHG1018 for what `cycle.navigator` does not take.

## 1.3.0

- New error LAHG1018 for what `cycle` does not take, such as an option that does not exist.

## 1.2.0

- No changes since 1.1.0.

## 1.1.0

- No changes since 1.0.2.

## 1.0.2

- No changes since 1.0.1.

## 1.0.1

- Warnings (LAHG2001) for what does nothing in the browser, while writing it.
  `LahgProject.check` may also return problems of modules that the checked one uses.

## 1.0.0

- No changes since 0.9.0. The interfaces are stable from here on.

## 0.9.0

- No changes. All packages have the same version from now on.

## 0.8.0

- Knows computed keys (`{[name]: value}`).
- It does not run plugins: syntax that a plugin adds is reported as an error.

## 0.7.0

- Knows the built-in component `Await`.

## 0.6.0

First version: diagnostics, completion, go to definition, document symbols and
formatting for `.lah` files, as a library and as a language server.
