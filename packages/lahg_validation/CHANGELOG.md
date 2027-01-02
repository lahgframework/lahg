# Changelog

## 2.5.0

- No changes since 2.4.0.

## 2.4.0

- No changes since 2.3.0.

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

- No changes since 1.7.0.

## 1.7.0

- No changes since 1.6.0.

## 1.6.0

- No changes since 1.5.1.

## 1.5.1

- No changes since 1.5.0.

## 1.5.0

- No changes since 1.4.0.

## 1.4.0

- No changes since 1.3.0.

## 1.3.0

- No changes since 1.2.0.

## 1.2.0

- No changes since 1.1.0.

## 1.1.0

- No changes since 1.0.2.

## 1.0.2

- No changes since 1.0.1.

## 1.0.1

- No changes since 1.0.0.

## 1.0.0

- No changes since 0.9.0. The interfaces are stable from here on.

## 0.9.0

- No changes. All packages have the same version from now on.

## 0.1.0

First version. `Field`, `Validator` and `Validation` come from
`lahg_server`, which now exports this package.

- `validate()` returns a `ValidationResult` instead of throwing.
- Rules of your own: `rule`, and `ruleAsync` for those that have to wait.
- Schemas: `extend`, `pick`, `omit`, `partial`, `refine`.
- `Field.email`, `date`, `record`, `anyOf`; `withMessage`.
- `constraints`: what a browser can check by itself.
- **Breaking** for code that calls `parse` itself: invalid input throws a
  `ValidationException`, no longer an `ApiException`. Requests are answered as
  before, and `onError` handlers still get the `ApiException`.
