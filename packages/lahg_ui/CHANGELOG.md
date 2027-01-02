# Changelog

## 2.5.0

- No changes since 2.4.0.

## 2.4.0

- No changes since 2.3.0.

## 2.3.0

- Editors show what a component is for when the mouse is over it: `Textarea` has a comment, too.

## 2.2.0

- **Components say by their own name what is missing.** `FormField`, `Combobox`, `DropdownField`,
  `AlertDialog`, `ConfirmDialog` and `ConfirmButton` left that to a component inside of them, so
  the message named `Field` or `Button`.
- **`lahg analyze` and the editor warn** (LAHG2006) when a component goes without something it needs.
  That includes props it can be shown without, but then does nothing: `onConfirm` and `onCancel` of
  `ConfirmDialog`, `onConfirm` and a text of `ConfirmButton`, `onClose` of `AlertDialog`, `onChange`
  of `Combobox` and `SortableList`, `onSelect` of `Tabs`, `page` of `Pagination`. What could be
  rendered before still can.
- `expected` in `utilities/check.lah`, for such props.

## 2.1.0

- `Counter`, `Countdown`, `Carousel`, `Parallax` and `Reveal`.

## 2.0.1

- No changes since 2.0.0.

## 2.0.0

- No changes since 1.9.0.

## 1.9.0

- No changes since 1.8.0.

## 1.8.0

- New composite `confirm-button`: a button that asks before it does something. It keeps
  track of its dialog itself, also in the row of a list.

## 1.7.0

- No changes since 1.6.0.

## 1.6.0

- New composites: `menu`, `tooltip`, `toast`, `tabs`, `combobox` and `sortable-list`. They
  work with mouse and keyboard, and keep no state of their own.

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

- `CodeBlock`: source code with a title and a button that copies it.
- New token `--lahg-font-mono`.

## 1.0.2

- `ConfirmDialog` no longer calls `onCancel` once more when it is confirmed, opened again
  and cancelled in quick succession. The correction is in `lahg_render`.

## 1.0.1

- No changes since 1.0.0.

## 1.0.0

- No changes since 0.9.0. The interfaces are stable from here on.

## 0.9.0

- No changes. All packages have the same version from now on.

## 0.1.0

First version.

- Primitives: `Badge`, `Button`, `Card`, `Checkbox`, `Dialog`, `Input`, `Label`,
  `Radio`, `Select`, `Spinner`, `Textarea`.
- Composites: `AlertDialog`, `ConfirmDialog`, `DropdownField`, `FormField`,
  `LoginForm`, `Pagination`, `PasswordField`, `SearchField`.
- Design tokens with a light and a dark scheme.
