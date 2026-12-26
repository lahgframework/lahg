# lahg_validation

Checks and converts input nobody vouched for: JSON bodies, forms, query strings,
configuration. Pure Dart, usable on its own; `lahg_server` and `lahg_forms` build
on it.

```dart
import 'package:lahg_validation/lahg_validation.dart';

final signUp = Field.object({
  'email': Field.email(),
  'password': Field.string(min: 8),
  'again': Field.string(),
}).refine('again', (v) => v['again'] == v['password'] ? null : 'does not match');

final result = signUp.validate(input);
if (result.isValid) {
  save(result.value);        // Map<String, Object?>, checked and converted
} else {
  print(result.errors);      // {'email': 'must be an email address'}
}
```

`parse` returns the value or throws a `ValidationException` with the same
`errors`. Neither ever contains the rejected values.

## Fields

| | Accepts | Options |
|---|---|---|
| `Field.string` | text | `min`, `max`, `pattern`, `oneOf`, `trim` |
| `Field.integer`, `number` | numbers | `min`, `max` |
| `Field.boolean` | `true`, `false` | |
| `Field.email` | an address, trimmed | `max` |
| `Field.date` | `2026-01-31`, a day that exists | `min`, `max` |
| `Field.list(item)` | lists | `max` |
| `Field.object({...})` | exactly these fields | |
| `Field.record(value)` | free keys | `max` |
| `Field.anyOf([...])` | the first that fits | |
| `Field.nothing()` | no input | |

Every field is required. `optional()` turns a missing one into `null`,
`withDefault(x)` into `x`; `map(convert)` makes something else of a valid value.
Fields an object does not know are errors, so a client cannot slip in
`isAdmin: true`; `Field.object({...}, ignoreUnknown: true)` drops them instead.

`fromText: true` accepts what forms and query strings can express: `'3'` for an
integer, `'on'` for a boolean.

Problems are named by path: `address.city`, `lines[2].count`. At most
`Validation.maxErrors` are collected.

## Rules of your own

```dart
final slug = Field.string(max: 40)
    .rule((text) => text.startsWith('-') ? 'must not start with "-"' : null)
    .ruleAsync((text) async => await posts.exists(text) ? 'is taken' : null);

await slug.validateAsync(input);
```

A rule returns what is wrong, or `null`, and only sees values that are valid so
far. Asynchronous rules run after everything else was found valid, so a hopeless
form costs no query. `validate` and `parse` throw a `StateError` when there are
asynchronous rules, rather than skip them. An exception inside a rule is a
failure, not invalid input, and is passed on.

`withMessage('...')` replaces every message of a field.

## Schemas

`Field.object` returns an `ObjectValidator`:

```dart
final profile = signUp.pick({'email'}).extend({'name': Field.string(max: 80)});
final change = profile.partial(); // every field may be missing
```

`refine(field, rule)` adds a rule about several fields and names the one that
gets the blame. `extend` keeps those rules; `pick`, `omit` and `partial` drop
them, because their fields may be gone.

## In a server

`lahg_server` exports this package. Request bodies, queries and the input of
server functions take a `Validator`, wait for asynchronous rules, and answer `422`
with the errors by field. See its README.

## In a page

`constraints` holds the HTML attributes that say the same (`required`,
`maxlength`, `min`, `type`, …), as far as they mean exactly the same. They help
people; the check that counts is the one on the server.

Run `dart run example/sign_up.dart`.
