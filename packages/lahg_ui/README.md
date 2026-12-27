# lahg_ui

Components for LAHG pages. Primitives are thin layers over native elements; composites
are made of primitives. There is no CSS framework and no JavaScript of its own.

```yaml
dependencies:
  lahg_ui:
    path: ../packages/lahg_ui
```

```jsx
import Button from 'package:lahg_ui/primitives/button.lah';
import ConfirmDialog from 'package:lahg_ui/composites/confirm-dialog.lah';

function Drafts() {
  const [drafts, setDrafts] = useState(3);
  const [asking, setAsking] = useState(false);
  return (
    <main>
      <p>{drafts} drafts</p>
      <Button variant="destructive" disabled={drafts === 0} onClick={() => setAsking(true)}>
        Delete a draft
      </Button>
      <ConfirmDialog open={asking} title="Delete the draft?" confirmLabel="Delete" destructive={true}
        onConfirm={() => { setDrafts(drafts - 1); setAsking(false); }}
        onCancel={() => setAsking(false)}>
        It cannot be brought back.
      </ConfirmDialog>
    </main>
  );
}
export default Drafts;
```

A page gets the styles of the components it uses, each once. All of them are on one
page in `example/`: `dart run example/gallery.dart`.

## Primitives

`package:lahg_ui/primitives/<name>.lah`. Whatever is not listed goes to the native
element: attributes, `aria-*`, `data-*`, handlers. `className` adds to the classes.

| | Props of its own |
|---|---|
| `button` | `variant`: `primary`, `secondary`, `outline`, `ghost`, `destructive`; `size`: `small`, `medium`, `large`; `busy`; `href` makes it a link |
| `input`, `textarea` | `error` marks it as invalid |
| `select` | `options`: texts or `{value, label, disabled}`; `error` |
| `checkbox`, `radio` | what is inside is the label; `error` |
| `label` | `htmlFor`, `required` shows a star |
| `card` | `title`, `titleId`, `level` of the heading (2–4), `footer` |
| `badge` | `tone`: `neutral`, `success`, `warning`, `danger`, `info` |
| `spinner` | `label`; an empty one hides it from screen readers |
| `dialog` | `open`, `onClose`; needs `aria-label` or `aria-labelledby` |

A `Button` is `type="button"` unless you say `type="submit"`.

## Composites

`package:lahg_ui/composites/<name>.lah`

| | Made of | Props of its own |
|---|---|---|
| `form-field` | Label, Input or Textarea | `label`, `name`, `hint`, `error`, `multiline` |
| `dropdown-field` | Label, Select | `label`, `name`, `hint`, `error`, `options` |
| `password-field` | Label, Input, Button | the same, `shown`, `onToggle`, `showText`, `showLabel` |
| `search-field` | Input, Button | `label`, `buttonLabel`, `action`, `onSearch`, `busy` |
| `confirm-dialog` | Dialog, Card, Button | `open`, `title`, `onConfirm`, `onCancel`, `confirmLabel`, `cancelLabel`, `destructive`, `busy` |
| `alert-dialog` | Dialog, Card, Button | `open`, `title`, `onClose`, `closeLabel` |
| `pagination` | Button | `page`, `pages`, `href` or `onPage`, `label`, `previousLabel`, `nextLabel`, `pageLabel` |
| `code-block` | Button | the code goes inside; `title`, `language`, `copy`, `copyLabel`, `copiedLabel`, `failedLabel` |
| `login-form` | FormField, PasswordField, Button | `action`, `csrfToken`, `next`, `problem`, `email`, labels |

Other props of the fields go to the native field. Its `id` is the `name` unless given.
`search-field`, `pagination` with `href` and `login-form` work without a script.

```jsx
<CodeBlock title="hello.dart" language="dart">{"void main() {\n  print('Hello');\n}"}</CodeBlock>
```

`CodeBlock` shows its `title`, or else the `language`, and a button that copies the code;
`copy={false}` leaves it out. It does not color anything. The `<code>` has the class
`language-…`, which highlighters look for, and code colored on the server goes inside:
`<span dangerouslySetInnerHTML={{ __html: html }} />`.

They keep no state: what changes comes from the page, as `open` and `shown` do. The one
exception is `LoginForm`, which remembers whether the password is shown. LAHG keeps the
state of nested components apart, so a component with state of its own could not call
the setters of the page around it.

With `lahg_forms`, fields go into `Control`:

```jsx
<Control as={FormField} label="Email" name="email" form={form} setForm={setForm} />
<Control as={Checkbox} name="terms" type="checkbox" form={form} setForm={setForm}>I agree</Control>
```

A `Checkbox` is marked as invalid, but does not show the text of the error.

## Look

Everything is decided by custom properties, listed in
[tokens.css](lib/styles/tokens.css). Yours win wherever they stand:

```css
:root {
  --lahg-color-primary: #7a1fa2;
  --lahg-color-primary-hover: #5c1780;
  --lahg-radius: 0;
}
```

Dark colors apply when the system asks for them. `<html data-theme="light">` prevents
that; there is no switch that forces dark on a light system. A color you set applies to
both schemes, so set those for dark in a `@media (prefers-color-scheme: dark)` of your
own. The background of the page is yours: `background: var(--lahg-color-background)`.

Selectors are single classes, so a `className` of yours declared later wins.

## Accessibility

- Buttons without a name, fields without a label and dialogs without a title fail when
  they are rendered, with a message that says which.
- Hints and errors are tied to their field with `aria-describedby`, and invalid fields
  marked with `aria-invalid`.
- Dialogs are native `<dialog>` elements opened as modal: the page behind cannot be
  reached, Escape closes them, and the focus returns to where it was. In a
  `ConfirmDialog` it starts on the button that does nothing.
- The colors of both schemes reach a contrast of 4.5 for text and 3 for borders and the
  focus ring. A test checks that; it cannot check colors of yours.
- Animations slow down for people who ask for less motion.

## Limits

- Dialogs need JavaScript.
- So does the button of a `CodeBlock`, which is not there without. Browsers copy on
  `https:` and `localhost` only; elsewhere the button selects the code and says so.
- Props that decide which elements there are have to stay the same: `href`, `hint`,
  `level`, `title`, `options`, `multiline`, and whether there is an `onToggle`. The
  others may come from state, `variant` and `className` included.
- `Pagination` with `onPage` shows "Page 2 / 9", not a list of numbers.
