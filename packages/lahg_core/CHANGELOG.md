# Changelog

## 2.5.0

- No changes since 2.4.0.

## 2.4.0

- "Did you mean" also finds a name with two letters swapped, `titel` for `title`.
- In `language.dart`: the operator `**`, the methods `sort` and `flat` of lists, `sortList`,
  `mathFunctions` and `mathFunction`.

## 2.3.0

- No changes since 2.2.0.

## 2.2.0

- No changes since 2.1.0.

## 2.1.0

- No changes since 2.0.1.

## 2.0.1

- No changes since 2.0.0.

## 2.0.0

- No changes since 1.9.0.

## 1.9.0

- No changes since 1.8.0.

## 1.8.0

- `listMethods` and `callListMethod` in `language.dart`: `map`, `filter`, `find`, `findIndex`,
  `some` and `every`, the same on the server and in the browser.

## 1.7.0

- `encodePart` and `decodePart` in `language.dart`, for parts of addresses. In the browser
  they use what that has.

## 1.6.0

- Lists have `toSpliced(start, count, ...items)`, a copy with items taken out and put in.

## 1.5.1

- No changes since 1.5.0.

## 1.5.0

- `closestName`, the one of several names that somebody probably meant.

## 1.4.0

- `fillAddress`, `addressParameters` and `isRootedAddress` in `language.dart`, for addresses
  such as `/tasks/:id`.

## 1.3.0

- A failed call, `{code, message, status, fields}`, reads as its message when it is shown
  as text.

## 1.2.0

- No changes since 1.1.0.

## 1.1.0

- No changes since 1.0.2.

## 1.0.2

- No changes since 1.0.1.

## 1.0.1

- No changes since 1.0.0.

## 1.0.0

- The version of the framework is 1.0.0; the interfaces are stable from here on. See
  `docs/api.md`.

## 0.9.0

- `package:lahg_core/language.dart`: operators, methods, attributes and styles of `.lah`
  expressions, shared by the compiler and the browser runtime. It is for these two.

## 0.1.0

First version: `FrameworkException`, `ApplicationLifecycle`, `ComponentLifecycle`,
`FrameworkConfiguration`, `ServerOnly`, and `LahgPlugin` with `PluginRegistry`.
