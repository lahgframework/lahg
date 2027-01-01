# lahg_ui

Components for LAHG pages. Primitives are thin layers over native elements; composites
are made of primitives. There is no CSS framework, and everything is LAH and CSS.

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
| `confirm-button` | Button, ConfirmDialog | `title`, `details`, `onConfirm`, `confirmLabel`, `cancelLabel`, `destructive`; the others go to the button |
| `confirm-dialog` | Dialog, Card, Button | `open`, `title`, `onConfirm`, `onCancel`, `confirmLabel`, `cancelLabel`, `destructive`, `busy` |
| `alert-dialog` | Dialog, Card, Button | `open`, `title`, `onClose`, `closeLabel` |
| `pagination` | Button | `page`, `pages`, `href` or `onPage`, `label`, `previousLabel`, `nextLabel`, `pageLabel` |
| `code-block` | Button | the code goes inside; `title`, `language`, `copy`, `copyLabel`, `copiedLabel`, `failedLabel` |
| `combobox` | Label, Input | `label`, `name`, `hint`, `error`, `options`, `value`, `onChange`, `onSelect` |
| `menu` | Button | `label`, `items`: `{id, label, disabled, href}`, `onSelect`, `side`; what is inside is shown on the button |
| `tooltip` | | `id`, `text`, `side` |
| `toast` | Button | `message`, `onClose`, `duration`, `tone`, `closeLabel` |
| `tabs` | Button | `label`, `tabs`: `{id, label, content}`, `selected`, `onSelect` |
| `sortable-list` | Button | `label`, `items`: `{id, label}`, `onChange`, `name`, `upLabel`, `downLabel` |
| `carousel` | Button | `label`, `slides`: `{id, label, content}`, `interval`, `previousLabel`, `nextLabel`, `pauseLabel`, `playLabel` |
| `counter` | | `value`, `decimals`, `separator`, `point`, `prefix`, `suffix`, `duration` |
| `countdown` | | `seconds`, `onEnd`, `label`, `days`, `hours`, `minutes`, `secondsLabel` |
| `parallax` | | `speed` |
| `reveal` | | `from`: `below`, `above`, `left`, `right`, `near`, `nowhere` |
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

```jsx
import Button from 'package:lahg_ui/primitives/button.lah';
import Menu from 'package:lahg_ui/composites/menu.lah';
import SortableList from 'package:lahg_ui/composites/sortable-list.lah';
import Toast from 'package:lahg_ui/composites/toast.lah';
import Tooltip from 'package:lahg_ui/composites/tooltip.lah';

function Plan(props, cycle) {
  const steps = cycle.state([{ id: 1, label: 'Write' }, { id: 2, label: 'Test' }]);
  const note = cycle.state(null);
  return (
    <main>
      <h1>Plan</h1>
      <Menu label="Share" onSelect={(id) => note.value = 'Shared by ' + id}
        items={[{ id: 'mail', label: 'By mail' }, { id: 'link', label: 'As a link' }]} />
      <Tooltip id="undo-tip" text="Puts the steps back in order">
        <Button aria-describedby="undo-tip" onClick={() => steps.value = [{ id: 1, label: 'Write' }, { id: 2, label: 'Test' }]}>Undo</Button>
      </Tooltip>
      <SortableList label="Steps" items={steps.value} onChange={(next) => steps.value = next} />
      <Toast message={note.value} onClose={() => note.value = null} />
    </main>
  );
}
export default Plan;
```

- `Menu` opens below its button; the arrow keys, Home and End go through it, Escape
  closes it. `side` is one of [these](../../docs/language.md#elements-keys-and-the-window).
  It is a `<div>`, which HTML does not allow in a `<p>`.
- `Toast` calls `onClose` after `duration` milliseconds, 5000 unless given; with 0 it stays.
- `Tabs` have all contents on the page and show one. The arrow keys change it.
- `Combobox` proposes the options that have what is typed, but takes any text. `onChange`
  is told the text, `onSelect` the `value` of a chosen option.
- `SortableList` can be dragged, and has buttons for the keyboard. With a `name`, a form
  sends the ids in their order.

```jsx
import Carousel from 'package:lahg_ui/composites/carousel.lah';
import Countdown from 'package:lahg_ui/composites/countdown.lah';
import Counter from 'package:lahg_ui/composites/counter.lah';
import Parallax from 'package:lahg_ui/composites/parallax.lah';
import Reveal from 'package:lahg_ui/composites/reveal.lah';

function Landing({ customers, offerEndsIn, quotes }) {
  return (
    <main>
      <Parallax speed={0.2} aria-hidden="true"><img src="/sky.svg" alt="" /></Parallax>
      <h1><Counter value={customers} suffix="+" /> customers</h1>
      <Reveal from="left"><p>The offer ends soon.</p></Reveal>
      <Countdown seconds={offerEndsIn} />
      <Carousel label="What they say" interval={6000}
        slides={quotes.map((quote) => ({ id: quote.id, label: quote.name, content: <p>{quote.text}</p> }))} />
    </main>
  );
}
export default Landing;
```

- `Counter` counts up once, when it comes into view. The page has the whole number before.
- `Countdown` is told by the server how many seconds are left, since clocks of visitors may be
  wrong. A new number begins anew.
- `Carousel` changes by itself only with an `interval`, not while the mouse or the focus is on
  it, and then has a button to stop it. All slides are on the page, and the tallest gives the
  height.
- `Parallax` moves what is inside slower than the page, or faster with a `speed` below 0.
- `Reveal` is CSS alone. A browser that does not know `animation-timeline` shows what is inside
  at once. An element around it with `overflow: hidden` counts as what is scrolled: write
  `overflow: clip` there.
- None of them moves for visitors who prefer less motion, except the `Countdown`.

They keep no state: what changes comes from the page, as `open` and `shown` do, so the page
can also change it. The exceptions are `LoginForm`, which remembers whether the password is
shown, `ConfirmButton`, which knows whether it is asking, and those that move.

```jsx
<ConfirmButton title="Remove this task?" details={task.title} confirmLabel="Remove" destructive={true}
  onConfirm={() => remove.run({ id: task.id })}>Remove</ConfirmButton>
```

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
  they are rendered, with a message that says which. `lahg analyze` and the editor warn of most
  of it before, as LAHG2006.
- Hints and errors are tied to their field with `aria-describedby`, and invalid fields
  marked with `aria-invalid`.
- Dialogs are native `<dialog>` elements opened as modal: the page behind cannot be
  reached, Escape closes them, and the focus returns to where it was. In a
  `ConfirmDialog` it starts on the button that does nothing.
- The colors of both schemes reach a contrast of 4.5 for text and 3 for borders and the
  focus ring. A test checks that; it cannot check colors of yours.
- A `Menu` and the options of a `Combobox` give the focus back when they close, also with
  Escape. What a `Tooltip` is about has to refer to it with `aria-describedby`.
- Animations slow down or stop for people who ask for less motion.

## Limits

- Dialogs, `Combobox`, `Menu`, `SortableList`, `Tabs`, `Toast` and `Tooltip` need the script
  of the page. Without it a menu can be opened, but its entries do nothing unless they have
  `href`, a combobox is a text field, and tabs show the selected one.
- So does the button of a `CodeBlock`, which is not there without. Browsers copy on
  `https:` and `localhost` only; elsewhere the button selects the code and says so.
- `Carousel`, `Counter`, `Countdown` and `Parallax` show their first slide, the number, the
  time and their content without the script, and stay that way.
- Props that decide which elements there are have to stay the same: `href`, `hint`,
  `level`, `title`, `options`, `multiline`, and whether there is an `onToggle`. The
  others may come from state, `variant` and `className` included.
- `Pagination` with `onPage` shows "Page 2 / 9", not a list of numbers.
