# The LAH language

LAH (Logic-Augmented Hypertext) is a declarative programming language that combines
application logic with hypertext markup to build interactive web interfaces.

An application is written in two languages: LAH for components and their state, Dart for
the server. Styles are CSS, in a file or as an object. HTML files, `.jsx` files and
JavaScript are [not part of it](#only-lah-and-dart).

A `.lah` file is a module that looks like JavaScript with JSX. It is evaluated
by LAHG itself, on the server, and expressions that depend on state once more in the
browser. Both use the same rules, those of JavaScript except where this page says
otherwise.

## What there is

| | |
|---|---|
| modules | `import` of `.lah` and `.css` files, by relative path or `package:name/path`; `export const a = …`, `export { a, b as c }`, `export { a } from './b.lah'`, `export default App`, `export default function App() {}` |
| declarations | `function`, `const`, `let`, `var`, arrow functions, destructuring with defaults and `...rest` (one level deep) |
| statements | `if`, `for`, `for…of`, `for…in`, `while`, `do…while`, `break`, `continue`, `return`, `throw`, `try…catch…finally` |
| expressions | literals, templates, `?:`, `&&`, `\|\|`, `??`, `?.`, spreads, computed keys, assignment, `++`, `**`, `typeof` |
| on texts | `length`, `at`, `charAt`, `charCodeAt`, `concat`, `endsWith`, `includes`, `indexOf`, `lastIndexOf`, `padEnd`, `padStart`, `repeat`, `replace`, `replaceAll`, `slice`, `split`, `startsWith`, `substring`, `toLowerCase`, `toUpperCase`, `trim`, `trimEnd`, `trimStart` |
| on lists | `length`, `at`, `concat`, `fill`, `flat`, `includes`, `indexOf`, `join`, `lastIndexOf`, `reverse`, `slice`, `sort`, `toSpliced`; with a function `every`, `filter`, `find`, `findIndex`, `forEach`, `map`, `reduce`, `some`, and `sort` too |
| on numbers | `toFixed`, `toPrecision`, `toString` |
| of `Math` | `abs`, `ceil`, `floor`, `max`, `min`, `round` |
| hooks | `useState`, `useReducer`, `useMemo`, `useCallback`, `useRef`, `useEffect`, `useId`, `createContext` with `useContext`, functions `use…` of your own, and the [`cycle`](../packages/lahg_compiler/README.md#the-cycle-api) object |

## What there is not

`async` and `await`, `class`, `new`, `switch`, regular expressions, and the global objects
of JavaScript: `JSON`, `Object`, `Date`, `console`, `window`, and the rest of `Math`. Using them is
an error; for some it says what to do instead. Prepare data in Dart, where all of this is easy, and
pass it as props.

`export * from './b.lah'` is missing too: name what is exported, as in
`export { Card, default as Table } from './b.lah'`.

## Differences from JavaScript

- `==` is `===`: `1 == '1'` is false. Lists and objects are equal when their content is.
- `undefined` is `null`.
- `sort` and `reverse` make a new list, and the old one stays as it is. A list of the state can be
  shown in order with `items.value.sort((a, b) => a.price - b.price)`.
- `sort` without a function puts numbers in order by their value, `[10, 9].sort()` is `[9, 10]`, and
  everything else as text.
- A list index that is no whole number, or far beyond the end, is an error when written.
- Props and other values from Dart that cannot be changed say so when code tries to.
- A loop ends with an error after 1,000,000 rounds, endless recursion with one too.
- A function is there from where it is declared on, like a `const`. Code that runs later, such as a
  handler or another function, may use what is declared below it.

## Mistakes that run

Some code is wrong and runs all the same, or fails only once a page is opened or a button is
clicked. `lahg analyze`, `lahg build` and the editor warn of it:

| | |
|---|---|
| LAHG1009 | a name that nobody declares, also in handlers and effects, or that is used before it is declared |
| LAHG1010 | a method that texts, lists, numbers or `cycle` do not have, such as `items.toSorted()`, and what `Math` does not have |
| LAHG2001 | markup that is looked up by state, `{{ busy: <A />, success: <B /> }[tasks.status]}`: the browser has only the one that the server chose |
| LAHG2005 | an attribute or a prop that is almost another one: `<a hreff="/">`, `<Card titel="Tea" />` |
| LAHG2009 | a `const` that is assigned to again. The value changes, unlike in JavaScript |
| LAHG2010 | a name that is declared twice in one place: the second one counts |
| LAHG2011 | a missing comma, as in `[1 2]`, which is read as two items |
| LAHG2012 | a value that is made and not used: markup without a `return` before it, and `items.sort();`, which makes a new list |
| LAHG2013 | a [`view`](#one-view-for-each-status) without a case for `error`, or with one that is no status, such as `sucess` |

With `--strict` a warning is a failure. What a value is, is not always known: nothing is said about
`table.close()`, since `table` may have such a function, and nothing about a prop of a component with
`...rest`.

## Markup

`className` is `class`, `htmlFor` is `for`. Texts and attributes are escaped.
`style={{ fontSize: 12 }}` becomes `font-size: 12px`. `true` gives an empty attribute,
`false`, `null` and `undefined` none, except for `aria-*`, `contentEditable`, `draggable`
and `spellCheck`, which get the word.

### Values you did not write

| | |
|---|---|
| `{text}`, `title={text}` | safe, whatever the text contains |
| `href={text}` | an address starting with `javascript:` is made harmless, also in `src`, `action` and the like |
| `{...values}` | names that would be scripts (`onclick`) or break the tag are left out. Others get through, `srcdoc` and `data-lahg-*` among them, so **do not spread objects a visitor sent** |
| `dangerouslySetInnerHTML={{ __html: text }}` | not escaped at all |
| `` css`color: ${text}` `` | cannot leave the stylesheet, but can restyle the page and load addresses: **no texts of visitors here**; use `style={{ color: text }}` |

The text inside of `<script>` and `<style>` is escaped as well, which browsers do not undo
there. Use files for styles. Data for search engines is written in Dart, as
`jsonEncode(data).replaceAll('<', r'\u003c')`, and shown with
`<script type="application/ld+json" dangerouslySetInnerHTML={{ __html: text }} />`.

### The document

A page needs to return only its content. `<title>`, `<meta>` and `<link>` in it go into the
`<head>`, and the document around it has `lang="en"`. A page that wants more returns `<html>`,
itself or through a component:

```jsx
function Layout({ title, children }, cycle) {
  const isDark = cycle.state(false);
  return (
    <html lang="id" data-theme={isDark.value ? 'dark' : 'light'}>
      <head>
        <title>{title}</title>
        <base href="/" />
      </head>
      <body className="app">
        <button onClick={() => isDark.value = !isDark.value}>Theme</button>
        {children}
      </body>
    </html>
  );
}

function Page() {
  return <Layout title="Beranda"><h1>Halo</h1></Layout>;
}

export default Page;
```

`<html>` has to be the outermost element. The attributes of `<html>` and `<body>` follow
state like those of other elements. `<head>` and `<body>` may be left out, and the character
set and the viewport are added when the page does not name them.

## In the browser

A component with state is an island. When state changes, the browser evaluates again what
reads it. This follows the state:

| | |
|---|---|
| texts and attributes | `{count + 1}`, `disabled={name === ''}`, `className={open ? 'on' : 'off'}`, `style={{ width: size }}` |
| conditions | `open && <p />`, `a ? <A /> : b ? <B /> : <C />`, `name \|\| <i>nobody</i>` |
| lists | `items.map((item, i) => …)`, with one element, several in `<>…</>`, a condition, a text or another list per row; `({ id, name }) => …` works too. `filter`, `find`, `findIndex`, `some`, `every` and `map` also give values: `items.filter((item) => !item.done).length` |
| components | the state may be passed on as props and `children`, through any number of components, also those with [state of their own](#components-with-state-of-their-own) |
| constants | `const total = price * count`, also through `useMemo`, a context, or a hook of your own that returns a value, a list or an object |
| `cycle.state` | `const title = cycle.state('')` holds a value of any type. It is read as `{title.value}`, and changed with `title.value = …`, `title.set(…)` or `title.update((old) => …)`. `const [title, setTitle] = useState('')` does the same with two names. Components can [share](#shared-state) it |
| `cycle.query` | `const tasks = cycle.query('tasks.list', { page: 1 })` asks a server function when the page is open, and is read as `tasks.isBusy`, `tasks.data` or `tasks.error`; see [below](#queries) |
| `cycle.action` | `const add = cycle.action('tasks.add')` calls a server function with `add.run({ title })` and is read as `add.isBusy`, `add.data` or `add.error`; see [below](#actions) |
| `cycle.navigator` | `cycle.navigator.to('/tasks')` opens another page from an event handler; see [below](#navigation) |
| `cycle.window` | `{cycle.window.width > 600 && <p />}` follows the window of the browser; see [below](#elements-keys-and-the-window) |

Give rows a `key`: a row that stays keeps its element, with focus and selection.

A list can be narrowed down before it is shown, and a handler can change it the same way:

```jsx
function Open(props, cycle) {
  const items = cycle.state([{ id: 1, name: 'Tea', done: false }]);
  const open = items.value.filter((item) => !item.done);
  const finish = (id) => {
    items.value = items.value.map((item) => item.id === id ? { ...item, done: true } : item);
  };
  return (
    <main>
      <title>Open</title>
      <h1>{open.length} open</h1>
      <ul>
        {open.map((item) => (
          <li key={item.id}>{item.name} <button type="button" onClick={() => finish(item.id)}>Finish</button></li>
        ))}
      </ul>
    </main>
  );
}

export default Open;
```

**Some things are for the server only**: `reduce`, `forEach`, functions of your own in the
markup, and rows whose callback has variables or an `if` before `return`. They are right in
the page that is sent, and do not change afterwards. The server logs a warning when it
renders such a page:

```text
{items.reduce(…)} does not follow the state in the browser, which cannot evaluate it
```

Write what the browser can evaluate into the markup, or let a [server function](../packages/lahg_server/README.md#server-functions) answer
with the finished list, or keep a second piece of state.

`lahg analyze` and `lahg build` report it with its place, as LAHG2001, and fail for it with
`--strict`. They try each page without its data, so what only shows up with data is left to
`lahg dev` and to [tests](testing.md) with `renderComponent`, which fail for it as well.

### Handlers

A handler does one thing after the other:

- it changes state: `count.value++` or `name.value = ''` for `cycle.state`,
  `setCount(count + 1)` or `setCount((count) => count + 1)` for `useState`, or an action for
  the reducer;
- it runs an [action](#actions) or calls `rpc()`, which changes the state through
  `{data: setNote, error: setError, busy: setBusy}`;
- it [opens a page](#navigation);
- it [does something with an element](#elements-keys-and-the-window), such as moving the
  focus or showing a popover.

`if`, `else`, an early `return`, `&&`, `||`, `? :`, constants, variables and functions of your
own work in it as well:

```jsx
function NewTask(props, cycle) {
  const title = cycle.state('');
  const problem = cycle.state('');
  const add = cycle.action('tasks.add');
  const submit = () => {
    const text = title.value.trim();
    if (!text) {
      problem.value = 'Write what there is to do';
      return;
    }
    problem.value = '';
    add.run({ title: text });
  };
  return (
    <form onSubmit={submit}>
      <input aria-label="Title" value={title.value} onInput={(e) => title.value = e.target.value} />
      <button type="submit">Add</button>
      <p role="alert">{problem.value}</p>
    </form>
  );
}

export default NewTask;
```

- Each step sees what those before it changed. A constant keeps the value from when it was
  declared, and a function what it was called with.
- A handler does not wait for the server: the steps after `add.run()` happen at once. What
  belongs to a success goes into the [options](#actions) of the action. Emptying a field in
  the handler loses the text when the server refuses it, `reset` does not.
- One that calls the server and then opens a page only does the call, since the page would
  be gone before the answer is there. That is reported; the option `open` is for it.
- Of the event it can read `type`, what [belongs to its kind](#events), such as `key`, and,
  of `target`, `name`, `value`, `checked`, `type`, `href` and `validationMessage`.
- Loops, `try`, functions of Dart and of JavaScript, such as `Date.now()`, and
  `{ a, ...rest }` cannot run in the browser. They are reported and the handler is left out,
  since half of it would be worse than nothing.

A reducer may have constants and `if`, but no loop.

### Components with state of their own

A component may have state and still depend on the one that uses it. It follows its props,
and what it is given to call changes the state it came from:

```jsx
function Task({ task, onRename }, cycle) {
  const isEditing = cycle.state(false);
  const title = cycle.state(task.title);
  const save = () => {
    onRename(title.value);
    isEditing.value = false;
  };
  return (
    <li>
      {isEditing.value ? (
        <form onSubmit={save}>
          <input aria-label="Title" value={title.value} onInput={(e) => title.value = e.target.value} />
          <button type="submit">Save</button>
        </form>
      ) : (
        <button type="button" onClick={() => isEditing.value = true}>{task.title}</button>
      )}
    </li>
  );
}

function Tasks(props, cycle) {
  const tasks = cycle.state([{ id: 1, title: 'Tea' }, { id: 2, title: 'Milk' }]);
  const put = (index, task) =>
    tasks.value = [...tasks.value.slice(0, index), task, ...tasks.value.slice(index + 1)];
  return (
    <ul>
      {tasks.value.map((task, index) => (
        <Task key={task.id} task={task} onRename={(title) => put(index, { ...task, title })} />
      ))}
    </ul>
  );
}

export default Tasks;
```

- It goes through any number of components, and works for actions, queries and contexts of
  the page as well as for what stands between the tags of the component.
- The first value of a state is only the first one: `title` above does not change when
  `task.title` does. Show the prop itself where it has to follow.
- A component that appears later, as another row or when a condition holds, starts with the
  props it has then. In a list, state stays with its row as long as that has the same `key`.
- The steps of a handler see at once what they changed in the state around, but an item of a
  list, such as `task`, is what it was until the handler ends.
- With `data-lahg-hydrate` on the outer component, those that depend on it wait with it.

### Shared state

State belongs to the component that declares it. With `share`, all components of the page
that use the same name have it together, wherever they are:

```jsx
function Toggle(props, cycle) {
  const open = cycle.state(false, { share: 'panel' });
  return <button type="button" onClick={() => open.value = !open.value}>{open.value ? 'Hide' : 'Show'}</button>;
}

function Panel(props, cycle) {
  const open = cycle.state(false, { share: 'panel' });
  return <section>{open.value && <p>Version 1</p>}</section>;
}

function Page() {
  return (
    <main>
      <title>Panel</title>
      <h1>Panel</h1>
      <Toggle />
      <Panel />
    </main>
  );
}

export default Page;
```

- It is for what belongs to the user interface: an open panel, a draft, what is selected.
  Components that show the same data of the server ask the same [query](#queries).
- A component inside of another one needs no `share`: it follows its
  [props](#components-with-state-of-their-own).
- Write the same first value everywhere. Where they differ, the one of the component that
  is rendered first counts, and that is reported.
- The value stays as long as the page: a component that appears later has it as it is now.
  Another page, or a reload, starts with the first value again, unless it is
  [kept](#state-that-is-kept).
- A name has letters, digits, `.`, `_` and `-`. It may be worked out, as in
  `` { share: `note-${id}` } ``, but not from state: that is reported. A name that only one place uses and that is nearly another one
  is reported, since it is probably misspelled.
- A component that shares state is brought to life as soon as the page is there, also with
  `data-lahg-hydrate`.

### State that is kept

Every page starts with the first values of its state. With `keep`, shared state is there
again on the next page that uses the name, and after a reload:

```jsx
function NewTask(props, cycle) {
  const title = cycle.state('', { share: 'new-task', keep: true });
  const add = cycle.action('tasks.add', { reset: ['title'] });
  return (
    <form onSubmit={() => add.run({ title: title.value })}>
      <input aria-label="Title" value={title.value} onInput={(e) => title.value = e.target.value} />
      <button type="submit" disabled={add.isBusy}>Add</button>
    </form>
  );
}

export default NewTask;
```

- The browser keeps one value for each name, as JSON in the `sessionStorage` of the tab. It
  is gone when the tab is closed, and other tabs do not have it.
- The last change counts, also on a page that the visitor comes back to.
- `reset` of an [action](#actions) takes out what is kept. A form that is posted without an
  action does not: its draft is there again on the next page, unless that page has the same
  as its first value. Then it is saved, and what the server says later counts.
- The server does not know the value. The page is sent with the first one, and shows the
  other as soon as the script runs.
- When the browser stores nothing, or what is stored is of another type than the first value,
  the state starts with the first value.
- What a user wrote who was [signed in](../packages/lahg_server/README.md#sessions-authentication-and-authorization) is
  deleted when the next page is for nobody or for somebody else: after signing out, and when
  the session has ended. What was written before signing in stays.
- It is deleted by the next page that has the browser runtime, or at once when a server
  function of the page signs the user out. Until then it is in the tab, so keep no
  passwords or card numbers.
- It is for drafts and steps. A filter or a page number belongs into the
  [address](#navigation), and data on the server.

### Queries

`cycle`, the second parameter of a component, asks a
[server function](../packages/lahg_server/README.md#server-functions) for data as soon as
the page is open:

```jsx
function TaskList({ page }, cycle) {
  const tasks = cycle.query('tasks.list', { page });
  return (
    <div>
      {tasks.isBusy && <p>Loading…</p>}
      {tasks.isError && <p role="alert">{tasks.error.message}</p>}
      <ul>{tasks.data?.map((task) => <li key={task.id}>{task.title}</li>)}</ul>
    </div>
  );
}

export default TaskList;
```

| | |
|---|---|
| `status` | `'busy'` in the page that is sent, then `'success'` or `'error'`; `isBusy`, `isSuccess` and `isError` ask for one of them |
| `data` | the answer, or `null` before the first one |
| `error` | `{code, message, status, fields}` after a failure, otherwise `null`; `{tasks.error}` shows the message |
| `view(cases)` | shows one thing for each status; see [below](#one-view-for-each-status) |

- The input is an object of texts, numbers, booleans, lists and objects. It is part of the
  page, so a visitor can read and change it: the server function checks it.
- State in the input is followed: when it changes, the query is asked again. While somebody
  types, it waits for a pause of a quarter of a second. Of several answers the one to the
  last input counts.
- Meanwhile, and after a failure, the page has the data from before. `isBusy` is for the
  first answer, and for the next one after a failure.
- Queries of a page with the same name and input share one request.
- An action asks a query again with [`reload`](#actions).
- When a visitor comes back to the page with the back or forward button, the queries are
  asked again. The page shows the data it had until the answer is there.

```jsx
function Search(props, cycle) {
  const text = cycle.state('');
  const found = cycle.query('tasks.find', { text: text.value });
  return (
    <section>
      <input aria-label="Search" value={text.value} onInput={(e) => text.value = e.target.value} />
      <ul>{found.data?.map((task) => <li key={task.id}>{task.title}</li>)}</ul>
    </section>
  );
}

export default Search;
```

`cycle.query(() => cycle.service('tasks').call('list', {}), [])` is the longer way to write
`cycle.query('tasks.list')`. It does not follow state.

### Actions

`cycle.action` declares a call of a server function that an event starts, and keeps track
of it:

```jsx
function Tasks({ start }, cycle) {
  const title = cycle.state('');
  const tasks = cycle.state(start);
  const add = cycle.action('tasks.add', { data: tasks, reset: ['title'] });
  const finish = cycle.action('tasks.finish', { data: tasks });
  return (
    <main>
      <title>Tasks</title>
      <h1>Tasks</h1>
      <form onSubmit={() => add.run({ title: title.value })}>
        <input aria-label="Title" value={title.value} onInput={(e) => title.value = e.target.value} />
        <button type="submit" disabled={add.isBusy}>{add.isBusy ? 'Saving…' : 'Add'}</button>
      </form>
      {add.isError && <p role="alert">{add.error.message}</p>}
      <ul>
        {tasks.value.map((task) => (
          <li key={task.id}>
            {task.title}
            <button
              type="button"
              disabled={finish.of(task.id).isBusy}
              onClick={() => finish.of(task.id).run({ id: task.id })}
            >
              Finish
            </button>
          </li>
        ))}
      </ul>
    </main>
  );
}

export default Tasks;
```

| | |
|---|---|
| `run(input)` | calls the server function; for event handlers. While the action is busy, another `run` is ignored, so a second click adds nothing twice |
| `status` | `'idle'` until the first run, then `'busy'`, then `'success'` or `'error'`; `isIdle`, `isBusy`, `isSuccess` and `isError` ask for one of them |
| `data` | the last answer, or `null`. It stays while the next run is busy and when that fails |
| `error` | `{code, message, status, fields}` after a failure, otherwise `null` |
| `of(key)` | the same for one row of a list: each key has a status, data and error of its own |
| `view(cases)` | shows one thing for each status, also `finish.of(task.id).view(…)`; see [below](#one-view-for-each-status) |

Four options say what happens after a success, in this order. After a failure none of it
does. A fifth, `expect`, shows the result [before the answer](#showing-the-result-at-once).

| | |
|---|---|
| `data: setTasks` | puts the answer into that state as well |
| `reset: ['title']` | sets the state of this component with these names to its first value: empties fields, closes a dialog. What changed while the action was busy stays as it is |
| `reload: ['tasks.list']` | asks every `cycle.query` of the page again that calls this server function, also in other components. They show the data they have until the answer is there |
| `open: '/tasks/:id'` | opens that page of the site, with `:id` taken from the answer; see [below](#navigation). The page asks its own queries, so there is nothing to reload. While it is loaded, the action cannot run again |

```jsx
function AddTask(props, cycle) {
  const title = cycle.state('');
  const add = cycle.action('tasks.add', { reset: ['title'], reload: ['tasks.list'] });
  return (
    <form onSubmit={() => add.run({ title: title.value })}>
      <input aria-label="Title" value={title.value} onInput={(e) => title.value = e.target.value} />
      <button type="submit" disabled={add.isBusy}>Add</button>
    </form>
  );
}

function TaskList(props, cycle) {
  const tasks = cycle.query('tasks.list');
  return (
    <div>
      {tasks.isBusy
        ? <p>Loading…</p>
        : <ul>{tasks.data?.map((task) => <li key={task.id}>{task.title}</li>)}</ul>}
      {tasks.isError && <p role="alert">The list is not up to date</p>}
    </div>
  );
}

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

Actions run one after the other, in the order of the clicks. Each is busy from its click
on, also while it waits for the one before.

[Components](components.md#a-page-that-talks-to-the-server) has a larger example with
`lahg_ui`, and [Services](services.md) the Dart code behind it.

#### One view for each status

`view` of a query or an action takes what to show for each status, and shows the one that
counts now:

```jsx
function TaskList(props, cycle) {
  const tasks = cycle.query('tasks.list');
  return (
    <section>
      {tasks.view({
        idle: <p>Your tasks will be here in a moment</p>,
        busy: <p>Loading…</p>,
        error: (problem) => <p role="alert">{problem.message}</p>,
        success: (list) => <ul>{list.map((task) => <li key={task.id}>{task.title}</li>)}</ul>,
      })}
    </section>
  );
}

export default TaskList;
```

| | a query | an action |
|---|---|---|
| `idle` | in the page that is sent, until the browser asks. Without this case it is `busy` from the start | until the first run |
| `busy` | until the first answer, and when it is asked again after a failure | while it runs |
| `error` | after a failure | after a failure |
| `success` | once there is an answer, also while it is asked again | after a success |

- A case is markup, a value or a function. The function of `success` gets the `data`, that of
  `error` the `error`, and that of `busy` the `data` from before, or `null`. It may declare
  constants before its `return`, and no conditions: those go into what it returns.
- A status without a case shows nothing. `lahg analyze` warns when there is none for `error`, or
  one that is no status (LAHG2013).
- Cases without markup also work in attributes:
  `className={add.view({ busy: 'grey', error: 'red', success: 'green' })}`.
- Write the cases into the call. Those of a variable are shown as the server chose them.
- It goes into an element, as above. What a component returns is decided once, on the server, so
  `return tasks.view({ … })` never changes, and is reported.
- `status`, `isIdle` and `isBusy` are what they were: a query is `busy` from the start for them.

#### Showing the result at once

When there is no doubt what the server will say, `expect` shows it from the click on, and
takes it back when the server refuses:

```jsx
function TaskList(props, cycle) {
  const tasks = cycle.query('tasks.list');
  const finish = cycle.action('tasks.finish', {
    reload: ['tasks.list'],
    expect: {
      tasks: (list, { id }) => list.map((task) => task.id === id ? { ...task, done: true } : task),
    },
  });
  return (
    <ul>
      {tasks.data?.map((task) => (
        <li key={task.id}>
          {task.title}
          {task.done
            ? <b>Done</b>
            : <button type="button" onClick={() => finish.of(task.id).run({ id: task.id })}>Finish</button>}
          {finish.of(task.id).isError && <p role="alert">{finish.of(task.id).error.message}</p>}
        </li>
      ))}
    </ul>
  );
}

export default TaskList;
```

`expect` has a function for the name of a query or a state of the component. It gets the
value there is (of a query its `data`) and the input of the `run`, and returns the value
there will be. Removing something is `(list, { id }) => list.filter((task) => task.id !== id)`.

- Of several runs on their way, only what the server refuses is taken back.
- Give the action `reload` or `data` as well: they bring what the server really has, which
  then takes the place of what was expected.
- The function runs in the browser, so it may use what
  [follows the state](#in-the-browser). When it cannot, the server logs a warning, and the
  page waits for the answer as without `expect`.
- A state that the visitor changes meanwhile keeps that change, and what was expected before
  it. A query has no such changes.
- Other components, such as a count, follow when the server has answered.
- A visitor who leaves at once may do so before the server has all calls.
- Something new has no id before the server gives it one. Give it one that no other row has,
  such as `id: 0`, and no buttons, or show that it is being added instead.

### Navigation

A link is the way to another page: it works without a script, and opens in a new tab.
`cycle.navigator` is for the moments when a handler decides:

```jsx
function Tools(props, cycle) {
  const tasks = cycle.query('tasks.list');
  return (
    <div>
      <select aria-label="Task" onChange={(e) => cycle.navigator.to('/tasks/:id', { id: e.target.value })}>
        {tasks.data?.map((task) => <option key={task.id} value={task.id}>{task.title}</option>)}
      </select>
      <button type="button" onClick={() => cycle.navigator.back()}>Back</button>
    </div>
  );
}

export default Tools;
```

| | |
|---|---|
| `to(address, values)` | opens a page of the site |
| `replace(address, values)` | the same, in the place of this page: the back button leads to the one before |
| `back()` | does what the back button does |
| `setQuery(values)` | opens this page with other values after the `?` of its address |

- The browser loads the page as it does for a link. State starts with its first value, and
  queries are asked again.
- `:id` in the address is a place for a value: a whole segment of the path, or the value of
  a query as in `'/tasks?from=:from'`. Values are texts, numbers or booleans, and are
  encoded. One that is missing or empty is an error in the console, and no page is opened.
- An address starts with `/`. One from data can lead to this site only; for others, use a
  link.
- A handler may change state before, and open a page under a condition only. When it also
  calls the server, only the call happens.
- `cycle.navigator` does not wait for actions that are still busy. To go on after one has
  succeeded, and to stay when it has failed, give the action the option
  [`open`](#actions).

`setQuery` is for what a page shows: a filter, an order, a page number. In the address it
survives a reload, works with the back button and can be sent to somebody. The page gets it
as `query`, and may pass it on to `cycle.query`, which asks the server for data:

```jsx
function Tasks({ query = {} }, cycle) {
  const filter = query.filter ?? 'all';
  const tasks = cycle.query('tasks.list', { filter });
  return (
    <main>
      <title>Tasks</title>
      <h1>Tasks</h1>
      <select
        aria-label="Show"
        value={filter}
        onChange={(e) => cycle.navigator.setQuery({ filter: e.target.value, page: null })}
      >
        <option value="all">All</option>
        <option value="done">Done</option>
      </select>
      <ul>{tasks.data?.map((task) => <li key={task.id}>{task.title}</li>)}</ul>
    </main>
  );
}

export default Tasks;
```

- Names that are not given stay as they are in the address. `null` and an empty text take
  one out, as `page` here: another filter starts at the first page.
- Anybody can write into an address, so the server function checks its input as always.
- When a visitor comes back to the page, such a field shows what the address says, and not
  what was chosen on leaving.

#### From one page to the next

Browsers can let one page fade into the next. A stylesheet that all pages have turns it on:

```css
@media (prefers-reduced-motion: no-preference) {
  @view-transition {
    navigation: auto;
  }

  .site-header {
    view-transition-name: header;
  }
}
```

- It works for links as well as for `cycle.navigator`, between pages of the same site that
  both have the rule.
- An element with a `view-transition-name` that is on both pages moves from its old place to
  the new one, or stays. A name may be on a page only once.
- A browser that does not know the rule shows the next page as always, and so does one whose
  user wants less motion.

### Elements, keys and the window

`cycle.element()` stands for an element of the page. It is given to the element as `ref`,
and handlers work with it. `cycle.on` hears an event of the whole page:

```jsx
function Search(props, cycle) {
  const field = cycle.element();
  const text = cycle.state('');
  cycle.on('keydown', (e) => {
    e.preventDefault();
    field.focus();
  }, { key: 'Mod+K' });
  const clear = () => {
    text.value = '';
    field.focus();
  };
  return (
    <search>
      <input ref={field} aria-label="Search" value={text.value} onInput={(e) => text.value = e.target.value} />
      <button type="button" onClick={clear}>Clear</button>
    </search>
  );
}

export default Search;
```

What a handler can do with an element:

| | |
|---|---|
| `focus()`, `blur()`, `select()`, `click()` | as in the browser; `select` marks the text in a field |
| `focusFirst()`, `focusLast()`, `focusNext()`, `focusPrevious()` | moves the focus among what can have it in the element, or among what a selector finds, `focusNext('[role=tab]')`. After the last comes the first |
| `scrollIntoView()`, `scrollTo({ top: 0 })`, `scrollBy({ left: 200 })` | scrolls; `smooth: true` does so visibly |
| `showPopover()`, `hidePopover()`, `togglePopover()` | for an element with `popover` |
| `placeBy(button, 'bottom-start')` | puts it next to another element and keeps it there. Sides are `top`, `right`, `bottom` and `left`, alone or with `-start` or `-end`. It takes the opposite side when only that has room |
| `submit()`, `reset()`, `play()`, `pause()` | for forms, sounds and videos |
| `find('li')` | the first element in it with that selector, for one of the above: `list.find('li').focus()` |

And what it can read: `width`, `height`, `top`, `left`, `right`, `bottom`, `scrollTop`,
`scrollLeft`, `scrollWidth`, `scrollHeight`, `value`, `checked`, `text`, `exists`,
`isFocused` and `isOpen`. These are what they are at that moment, and nothing follows them:
put what the page has to show into state, `size.value = box.width`. In markup they are an
error.

`e.target` and `e.currentTarget` have the same methods and values, so
`onFocus={(e) => e.target.select()}` needs no `cycle.element()`.

A component that hands `ref` on, `<input {...rest} />`, can be given one:
`<Input ref={field} />` works with `lahg_ui`. An element without a counterpart on the page,
since a condition took it away, is left alone, and the browser's console says so.

#### Events

Any event of the browser can be handled, as `on` and its name: `onKeyDown`,
`onPointerMove`, `onScroll`, `onPaste`, `onDrop`, `onToggle`, `onTransitionEnd`. A name that
there is not is reported.

| Events of | have |
|---|---|
| keys | `key`, `repeat`, `ctrlKey`, `shiftKey`, `altKey`, `metaKey` |
| mouse and pointer | `button`, `clientX`, `clientY`, `pointerType`, and the keys that are held |
| the wheel | `deltaX`, `deltaY` |
| pasting, dropping, typing | `data`, the text |
| popovers | `newState`, `oldState`: `'open'` or `'closed'` |

- `e.preventDefault()` keeps the browser from what it would do. It comes too late in
  `onWheel`, `onTouchStart` and `onTouchMove`, which is reported.
- An event goes to the nearest element that handles it, and not on to the ones around it.
  `onMouseEnter`, `onMouseLeave`, `onScroll`, `onToggle` and `onLoad` are only about the
  element itself.
- `onEnterView` happens when a part of the element comes into view, also when it is in view as
  soon as the page is there, and `onLeaveView` when none of it is in view any more. Use them to
  start something: `<div onEnterView={() => isSeen.value = true}>`.
- To drag something, give it `draggable="true"` and what the drop has to know,
  `data-lahg-drag={task.id}`, which is `e.data` there. The place to drop it needs
  `onDragOver={(e) => e.preventDefault()}`.

`cycle.on(event, handler, options)` hears an event wherever it happens on the page, as long
as the component is there, and those of the window: `resize`, `online`, `offline`,
`hashchange`, `pageshow`, `pagehide`, `beforeprint`, `afterprint`.

| Option | |
|---|---|
| `key` | for `keydown` and `keyup`: `'Escape'`, `'Ctrl+S'`, or a list. `Mod` is Cmd on a Mac and Ctrl elsewhere |
| `outside`, `inside` | an element or a list: only when it happens outside of all, or inside of one |
| `when` | only while this is true |

```jsx
function Filter(props, cycle) {
  const isOpen = cycle.state(false);
  const panel = cycle.element();
  const close = () => isOpen.value = false;
  cycle.on('click', close, { outside: panel, when: isOpen.value });
  cycle.on('keydown', close, { key: 'Escape', when: isOpen.value });
  return (
    <div ref={panel}>
      <button type="button" aria-expanded={isOpen.value ? 'true' : 'false'} onClick={() => isOpen.value = !isOpen.value}>Filter</button>
      {isOpen.value && <p>What to show</p>}
    </div>
  );
}

export default Filter;
```

For something that opens over the page, `popover` is less work: the browser closes it on
Escape and on a click elsewhere. `Menu`, `Tooltip` and `Combobox` in
[`lahg_ui`](../packages/lahg_ui/README.md) are made that way.

#### Time

```jsx
function Clock(props, cycle) {
  const seconds = cycle.state(0);
  const isRunning = cycle.state(false);
  const note = cycle.state('');
  cycle.every(1000, () => seconds.value++, { when: isRunning.value });
  cycle.after(3000, () => note.value = '', { when: note.value });
  const toggle = () => {
    isRunning.value = !isRunning.value;
    note.value = isRunning.value ? 'Started' : 'Stopped';
  };
  return (
    <section>
      <p>{seconds.value} s</p>
      <button type="button" onClick={toggle}>{isRunning.value ? 'Stop' : 'Start'}</button>
      <p role="status">{note.value}</p>
    </section>
  );
}

export default Clock;
```

- `cycle.after(milliseconds, handler)` does it once, after the component is on the page. With
  `when` the time begins when that becomes true, and again when it becomes another value; it
  ends when that is not true any more.
- `cycle.every(milliseconds, handler)` does it again and again, at least 10 milliseconds
  apart, while the component is there and `when` is true.
- The time may come from state. Nothing is left running when the component goes.

`cycle.on`, `cycle.after`, `cycle.every` and `cycle.element` belong in the body of the
component, before its markup. A component that uses them needs an element of its own on the
page.

#### The window

| | |
|---|---|
| `width`, `height` | the size of the window |
| `scrollX`, `scrollY` | how far the page is scrolled |
| `isOnline` | whether there is a network |
| `isVisible` | whether the page is in view, and not behind another tab |
| `prefersDark`, `prefersReducedMotion` | what the visitor set in the system |

`cycle.window` has these, and the page follows them like state. The server does not know them
and sends the page for 1280 × 800, at the top, online, in view, light, with movement; what
differs changes as soon as the script runs. So use CSS for what depends on the width alone,
and this where the content is another one.

In a handler, `cycle.window` also has `scrollTo({ top: 0, smooth: true })`, `scrollBy`,
`setTitle('3 new')`, `copy(text)` and `print()`. Browsers let a page copy on `https:` and
`localhost` only.

A handler sees the values of the moment it runs: in `cycle.on('scroll', …)`,
`cycle.window.scrollY` is where the page has been scrolled to by then.

`cycle.window.confirm(text)` asks the visitor in a dialog of the browser, and is `true` for a
yes. What comes after it waits for the answer:

```jsx
function Row({ task, onRemove }, cycle) {
  const remove = () => {
    if (!cycle.window.confirm(`Delete ${task.title}?`)) return;
    onRemove(task.id);
  };
  return <li>{task.title} <button onClick={remove}>Delete</button></li>;
}
```

It works in handlers, and in the functions they call, and asks only when the answer matters:
`isDirty.value && !cycle.window.confirm('Leave?')` asks nothing while `isDirty` is false. A
dialog that looks like the rest of the page is
[`ConfirmButton`](components.md#a-page-that-talks-to-the-server) of `lahg_ui`.

### Names and options that are wrong

The server knows its functions, so it logs a warning when it renders a page that calls one
there is not, whether in `cycle.query`, `cycle.action`, `reload` or `rpc`:

```
Lahg warning: there is no server function "tasks.ad", did you mean "tasks.add"? (views/tasks.lah:3:28)
```

It says so, too, when nothing answers the address in `cycle.navigator.to('/taks/:id', …)`.
An address that is worked out, and not written there as a text, is not checked.

`lahg analyze` and the editor read the names of functions and routes from your Dart code, without
running it. They warn when a name is almost that of another one, as LAHG2007 for a function and
LAHG2008 for an address, also in `href` and `action`. A name that is like no other may come from a
package, so they leave that to the server. The editor proposes the names, too.

Both report what `cycle` does not take, such as an option `relod` or a `reset` of a state the
component does not have, or a place in an address without a value, as the error LAHG1018. `lahg build` fails for it.

### Fields that are filled in already

A visitor may type before the script of the page has run, and browsers fill in again what
was typed when somebody comes back to a page. Such a text goes to the `onInput` and
`onChange` of the field, as if it were typed now, so the state knows it. A handler that
calls the server does not run for this: nothing is sent because a page is shown.

### Limits

- An `if`, an early `return` and `return a ? <B /> : <C />` are decided once, on the server.
  Return one element, and put the condition into it: `<div>{a ? <B /> : <C />}</div>`.
  This is reported.
- A variable that is assigned to (`let label = 'a'; if (open) label = 'b';`) keeps its value.
  Write `const label = open ? 'b' : 'a'`; this is reported.
- The first value of a state that only the server can work out, such as `useState(format(day))`,
  is that of the first row in rows that are added later. This is reported.
- `useEffect` runs on the server, once per render, and never in the browser. Compute what
  depends on the state instead of keeping it in a second state, and do in the handler what
  belongs to an event. An effect that changes the state is reported. For time there are
  [`cycle.after` and `cycle.every`](#time).
- There is no `document` and no `window`; what components can do with them is
  [listed](#elements-keys-and-the-window).
- State is sent to the browser. Never put anything secret into it.
- There is no way to run JavaScript of your own from a component.

## Only LAH and Dart

Anything else is an error, LAHG2004, in `lahg analyze`, `lahg dev`, `lahg build` and the editor.
`lahg migrate` changes the first two for you; [From v1.x to v2.0](migration-v2.0.md) says more.

| | Instead |
|---|---|
| a `.jsx` file | rename it to `.lah`; the syntax is the same. In the folder of pages, begin its name with `_`, or it becomes a page |
| a page or skeleton in `.html` | a `.lah` page, which may return [the document](#the-document) |
| `<script>` in a component, `onclick="…"`, `href="javascript:…"`, a `.js` file in the folder for static files | [state](#in-the-browser), [queries](#queries), [actions](#actions), [navigation](#navigation), [elements, keys and the window](#elements-keys-and-the-window), and Dart on the server |
| a `<script>` of another site | see [below](#scripts-of-others) |

The first two are not loaded and not sent. The last is a warning, which fails `lahg analyze`
and `lahg build` only with `--strict`. A `<script>` that holds data, such as `application/ld+json`, is fine.

### Scripts of others

Analytics, a map or a payment form may only exist as a script of another site. That works
and stays a warning: LAHG can neither check such a script nor end what it starts. It has all
the rights of your page, so take it only from somebody you trust.

```jsx
function Visit() {
  return (
    <main>
      <title>Visit us</title>
      <h1>Visit us</h1>
      <div id="map"></div>
      <script async src="https://maps.example/embed.js"></script>
    </main>
  );
}

export default Visit;
```

- **It runs when the page is loaded**, and again on every page that has it, since
  `cycle.navigator` and links load pages. It does not run when a swap (`data-lahg-get` and
  the like) brings it, so put it into the page and not into a part that is replaced.
- **Give it an element of its own**, with nothing in it that follows state and in no
  condition or list. What it puts there stays when the state changes. What it writes into
  an element that shows state is written over by the next change.
- **It does not see the state.** It can tell the state something through a field: a
  `<input type="hidden">` with an `onChange`, whose value it sets before it dispatches a
  `change` event that bubbles.
- **A Content-Security-Policy has to name its site.** `hydrationSafeCsp` allows scripts of
  your own site only, so write a policy with `script-src 'self' https://maps.example`, and
  whatever else the script loads.
- **Its address begins in the markup**, so that LAHG can see whose it is:
  ``src={`https://maps.example/js?key=${key}`}`` is fine, `src={address}` is taken for a script
  of your own.
