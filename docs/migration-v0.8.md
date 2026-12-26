# From v0.7 to v0.8

Nothing has to be installed: applications that do not use the new packages keep working,
except for these.

**Validation errors.** A `Validator` now throws a `ValidationException`, with `errors` by
field, instead of an `ApiException`. Clients see no difference: the server still answers
`422`, and `context.validBody()` still throws an `ApiException`. Change code that calls
`parse()` itself and catches:

```diff
-} on ApiException catch (error) {
+} on ValidationException catch (error) {
```

**`Field.boolean()`** also accepts `true` and `false` themselves where it reads texts
(`fromText: true`).

**`children`** is `undefined` when a component is used without any; before it was an
object that rendered nothing. `{children}` works as before, and `children ? … : …` works
now.

**Spaces in texts over several lines.** `<b>a</b> and` followed by a line break used to
lose the space after `</b>`. Pages may show spaces that were missing.

**`value` of `<select>` and `<textarea>`** now takes effect in the HTML the server sends.
It used to be an attribute browsers ignore.

**Warnings.** The compiler reports handlers that do something the browser cannot run,
such as a loop or a condition around a setter. They did nothing before. The warning is
logged when the page is rendered; `lahg analyze` and `lahg build` do not see it.

**The syntax tree** has a new expression, `ComputedPropertyExpression`. A `switch` over
all expressions has to handle it. Subclasses of `AstRewriter` keep working.

What you can replace, if you want to:

| Before | Now |
|---|---|
| `lahg.useSessions(...)`, `SessionManager` middleware | `SessionPlugin` |
| own `/login` and `/logout` routes, checks in pages | `AuthPlugin` |
| opening and migrating a database in `provide` | `DatabasePlugin` |
| `useState` for each field of a form | `lahg_forms` |

The old ways stay. Do not use both for one thing: two session managers would overwrite
each other's cookie.
