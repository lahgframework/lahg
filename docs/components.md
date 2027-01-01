# Components

How to use `lahg_ui`, and how to write components that others can use. The props of each
component are in the [README of lahg_ui](../packages/lahg_ui/README.md).

- [Primitives and composites](#primitives-and-composites)
- [Composing](#composing)
- [Writing a reusable component](#writing-a-reusable-component)
- [State](#state)
- [A page that talks to the server](#a-page-that-talks-to-the-server)
- [Styling and theming](#styling-and-theming)
- [Accessibility](#accessibility)

## Primitives and composites

A **primitive** is one native element with a look: `Button`, `Input`, `Card`. It passes
on whatever it does not know, so everything HTML can do still works.

A **composite** is made of primitives and solves a task: `SearchField` is an `Input` and
a `Button` in a form, `ConfirmDialog` a `Dialog` with a `Card` and two `Button`s. It has
no markup or styles for things a primitive exists for. Change the look of `Button`, and
every composite follows.

If something can be said with the attributes of one element, it is a primitive.
Otherwise build a composite, and reach for a new primitive only when none fits.

## Composing

```jsx
import Badge from 'package:lahg_ui/primitives/badge.lah';
import Button from 'package:lahg_ui/primitives/button.lah';
import Card from 'package:lahg_ui/primitives/card.lah';

function OrderCard({ order }) {
  return (
    <Card title={'Order ' + order.number}
      footer={<Button href={'/orders/' + order.number}>Details</Button>}>
      <p>{order.items} items <Badge tone="success">paid</Badge></p>
    </Card>
  );
}

function Orders({ orders }) {
  return <main><h1>Orders</h1>{orders.map((order) => <OrderCard order={order} />)}</main>;
}
export default Orders;
```

`children` is what stands between the tags, and `undefined` when nothing does. Any prop
can hold JSX, like `footer` above, handlers included.

## Writing a reusable component

```jsx
import Button from 'package:lahg_ui/primitives/button.lah';

function CopyLink({ href, className, ...rest }) {
  return (
    <p className={'copy-link' + (className ? ' ' + className : '')}>
      <a href={href}>{href}</a>
      <Button {...rest} variant="outline" size="small" data-lahg-copy="a" data-lahg-copied="Copied">Copy</Button>
      <span role="status"></span>
    </p>
  );
}

function Page() {
  return <main><CopyLink href="/a" /></main>;
}
export default Page;
```

`data-lahg-copy` copies the text of the nearest `a`; the
[README of lahg_render](../packages/lahg_render/README.md#copying-text) has the details.
For source code there is `CodeBlock`.

- Take out the props you use, pass on the rest, and add to `className` instead of
  replacing it. What comes after `{...rest}` cannot be overridden, what comes before can.
- Defaults belong into the parameters: `{ size = 'medium' }`.
- Throw for what cannot work: `throw 'CopyLink: href is missing'`. The error names the
  place where the component was used.
- For what is often needed, `package:lahg_ui/utilities/check.lah` has functions:
  `required('CopyLink', 'href', href)` and `oneOf('Badge', 'tone', tone, ['info', 'danger'])`. The
  editor reads them too. It writes `<CopyLink href={} />` when you pick the component, offers the
  values, and `lahg analyze` warns of a `<CopyLink />` without `href`, as LAHG2006. `expected` is like
  `required`, but the component is shown all the same. Write them
  [at the beginning of the component](../packages/lahg_language_server/README.md#completion).
- Say in a comment right above the function what it is for, with the names of props in backticks. The
  editor shows that in suggestions and when the mouse is over the name.
- Conditions on props that may be state belong into the JSX (`{busy && …}`,
  `x ? a : b`). An `if` with an early `return` is decided once, on the server.
- `aria-*` attributes want the texts `'true'` and `'false'`.
- Share it as `lib/<name>.lah` of a Dart package. The editor proposes it in every application that
  depends on the package, and writes the import. A comment with `@internal` in the file keeps it out
  of there.

## State

Let the page have the state, and pass it on:

```jsx
import AlertDialog from 'package:lahg_ui/composites/alert-dialog.lah';
import Button from 'package:lahg_ui/primitives/button.lah';

function Page(props, cycle) {
  const open = cycle.state(false);
  return (
    <main>
      <Button onClick={() => open.value = true}>About</Button>
      <AlertDialog open={open.value} title="About" onClose={() => open.value = false}>
        Version 1
      </AlertDialog>
    </main>
  );
}
export default Page;
```

Values that come from state stay alive through any number of components, also when they go
through expressions, class names or `{...rest}`. A component may have
[state of its own](language.md#components-with-state-of-their-own) in addition. Components
that are not inside of each other can [share](language.md#shared-state) state.

[Handlers](language.md#handlers) change state, run an [action](language.md#actions), open a
page or [work with an element](language.md#elements-keys-and-the-window), also under
conditions. Loops cannot run in the browser, which the compiler reports as
well.

Logic that several components share goes into a function whose name begins with `use`:

```jsx
export function useCounter(first) {
  const [count, setCount] = useState(first);
  return { count, isMany: count > 9, add: () => setCount(count + 1) };
}
```

Such a function is not given `cycle`, so it uses `useState`, which does the same with two
names. Each use has state of its own. What the function returns follows the state like what
is written in the component itself; [language.md](language.md#in-the-browser) has the rules.

## A page that talks to the server

A form and a list that know nothing of each other. `cycle.query` loads the list,
`cycle.action` calls the server, and `reload` asks the list again after a success. The states
idle, busy, success and error come with them. The [functions behind it](services.md) are Dart.

`components/add_task.lah`:

```jsx
import Button from 'package:lahg_ui/primitives/button.lah';
import FormField from 'package:lahg_ui/composites/form-field.lah';

function AddTask(props, cycle) {
  const title = cycle.state('');
  const add = cycle.action('tasks.add', { reset: ['title'], reload: ['tasks.list'] });
  return (
    <form onSubmit={() => add.run({ title: title.value })}>
      <FormField label="New task" name="title" value={title.value}
        error={add.error ? add.error.fields.title || add.error.message : null}
        onInput={(e) => title.value = e.target.value} />
      <Button type="submit" busy={add.isBusy}>Add</Button>
    </form>
  );
}

export default AddTask;
```

`error.fields` has a message for each field the server refused. `busy` disables the button
and shows that something is going on.

`components/task_list.lah`:

```jsx
import Badge from 'package:lahg_ui/primitives/badge.lah';
import Button from 'package:lahg_ui/primitives/button.lah';
import Card from 'package:lahg_ui/primitives/card.lah';
import ConfirmButton from 'package:lahg_ui/composites/confirm-button.lah';
import Spinner from 'package:lahg_ui/primitives/spinner.lah';

function TaskList(props, cycle) {
  const tasks = cycle.query('tasks.list');
  const finish = cycle.action('tasks.finish', { reload: ['tasks.list'] });
  const remove = cycle.action('tasks.remove', { reload: ['tasks.list'] });
  return (
    <Card title="Tasks">
      {tasks.isBusy && <Spinner label="Loading" />}
      {tasks.isError && <p role="alert">{tasks.error.message}</p>}
      <ul>
        {tasks.data?.map((task) => (
          <li key={task.id}>
            {task.title}{' '}
            {task.done
              ? <Badge tone="success">done</Badge>
              : <Button size="small" busy={finish.of(task.id).isBusy}
                  onClick={() => finish.of(task.id).run({ id: task.id })}>Finish</Button>}
            <ConfirmButton size="small" variant="ghost" busy={remove.of(task.id).isBusy}
              title="Remove this task?" details={task.title} confirmLabel="Remove" destructive={true}
              onConfirm={() => remove.of(task.id).run({ id: task.id })}>Remove</ConfirmButton>
          </li>
        ))}
      </ul>
    </Card>
  );
}

export default TaskList;
```

`finish.of(task.id)` gives each row a state of its own, so only the button that was clicked is
busy. A `ConfirmButton` opens its dialog and closes it again by itself. For a dialog that stays
open until the server has answered, take a `ConfirmDialog` and keep its `open` in the state:
`reset: ['removing']` of the action closes it, and only after a success.

`views/home.lah`:

```jsx
import AddTask from '../components/add_task.lah';
import TaskList from '../components/task_list.lah';

function Page() {
  return (
    <main>
      <title>Tasks</title>
      <h1>Tasks</h1>
      <AddTask />
      <TaskList />
    </main>
  );
}

export default Page;
```

The page itself has no state. Each component that calls a method of `cycle` or `useState` is
an island, and nothing has to be marked as one.

## Styling and theming

`lahg_ui` reads custom properties for everything: colors, sizes, spacing, radius, shadow,
fonts, focus ring. They are listed in
[tokens.css](../packages/lahg_ui/lib/styles/tokens.css). Set yours in any stylesheet:

```css
:root {
  --lahg-color-primary: #7a1fa2;
  --lahg-color-primary-hover: #5c1780;
}
```

Use the same properties in your own styles, and they follow the dark scheme, too. For
one place only, set them there: `.warning-area { --lahg-color-primary: #b3261e; }`.

A component imports its stylesheet, `import './copy-link.css'`; a page contains each one
once, in the order of the imports. Keep selectors to one class, so others can override
them.

## Accessibility

What `lahg_ui` takes care of is in its README. What is left to you:

- Say what a control does: a text, or `aria-label` for an icon.
- One `<h1>` per page, and the `level` of a `Card` that fits below it.
- Put into words what a color says.
- Give a list of several `Pagination`s or `<nav>`s different labels.

`expect(view, isAccessible)` finds missing names, broken references and controls the
keyboard cannot reach, see [Testing](testing.md). It cannot judge texts, order or
contrast.
