# The LAH language

LAH (Logic-Augmented Hypertext) is a declarative programming language that combines
application logic with hypertext markup to build interactive web interfaces.

A `.lah` file (or `.jsx`) is a module that looks like JavaScript with JSX. It is evaluated
by LAHG itself, on the server, and expressions that depend on state once more in the
browser. Both use the same rules, those of JavaScript except where this page says
otherwise.

## What there is

| | |
|---|---|
| modules | `import` of `.lah`, `.jsx` and `.css` files, by relative path or `package:name/path`; `export`, `export default` |
| declarations | `function`, `const`, `let`, `var`, arrow functions, destructuring with defaults and `...rest` (one level deep) |
| statements | `if`, `for`, `for…of`, `for…in`, `while`, `do…while`, `break`, `continue`, `return`, `throw`, `try…catch…finally` |
| expressions | literals, templates, `?:`, `&&`, `\|\|`, `??`, `?.`, spreads, computed keys, assignment, `++`, `typeof` |
| on texts | `length`, `at`, `charAt`, `charCodeAt`, `concat`, `endsWith`, `includes`, `indexOf`, `lastIndexOf`, `padEnd`, `padStart`, `repeat`, `replace`, `replaceAll`, `slice`, `split`, `startsWith`, `substring`, `toLowerCase`, `toUpperCase`, `trim`, `trimEnd`, `trimStart` |
| on lists | `length`, `at`, `concat`, `fill`, `includes`, `indexOf`, `join`, `lastIndexOf`, `reverse`, `slice`; with a function `every`, `filter`, `forEach`, `map`, `reduce`, `some` |
| on numbers | `toFixed`, `toPrecision`, `toString` |
| hooks | `useState`, `useReducer`, `useMemo`, `useCallback`, `useRef`, `useEffect`, `useId`, `createContext` with `useContext`, functions `use…` of your own, and the [`cycle`](../packages/lahg_compiler/README.md#the-cycle-api) object |

## What there is not

`async` and `await`, `class`, `new`, `switch`, regular expressions, and the global objects
of JavaScript: `Math`, `JSON`, `Object`, `Date`, `console`, `window`. There is no `sort`,
`find`, `findIndex` or `flat`. Using them is an error; for some it says what to
do instead. Prepare data in Dart,
where all of this is easy, and pass it as props.

## Differences from JavaScript

- `==` is `===`: `1 == '1'` is false. Lists and objects are equal when their content is.
- `undefined` is `null`.
- A list index that is no whole number, or far beyond the end, is an error when written.
- Props and other values from Dart that cannot be changed say so when code tries to.
- A loop ends with an error after 1,000,000 rounds, endless recursion with one too.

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

The text inside of `<script>` and `<style>` is escaped as well. Use files for those.

## In the browser

A component with state is an island. When state changes, the browser evaluates again what
reads it. This follows the state:

| | |
|---|---|
| texts and attributes | `{count + 1}`, `disabled={name === ''}`, `className={open ? 'on' : 'off'}`, `style={{ width: size }}` |
| conditions | `open && <p />`, `a ? <A /> : b ? <B /> : <C />`, `name \|\| <i>nobody</i>` |
| lists | `items.map((item, i) => …)`, with one element, several in `<>…</>`, a condition, a text or another list per row; `({ id, name }) => …` works too |
| components | the state may be passed on as props and `children`, through any number of components without state of their own |

| constants | `const total = price * count`, also through `useMemo`, a context, or a hook of your own that returns a value, a list or an object |

Give rows a `key`: a row that stays keeps its element, with focus and selection.

**Methods that take a function are for the server.** `items.filter((i) => i.done)` is
right in the page that is sent, and does not change afterwards. The same goes for
functions of your own and for lists whose callback has variables or an `if` before
`return`. The server logs a warning when it renders such a page:

```text
{items.filter(…).map(…)} does not follow the state in the browser, which cannot evaluate it
```

Move the condition into the row:

```jsx
function Open() {
  const [items, setItems] = useState([{ id: 1, name: 'Tea', done: false }]);
  return (
    <main>
      <title>Open</title>
      <h1>Open</h1>
      <ul>{items.map((item) => !item.done && <li key={item.id}>{item.name}</li>)}</ul>
      <button type="button" onClick={() => setItems([])}>Clear</button>
    </main>
  );
}

export default Open;
```

or let a [server function](../packages/lahg_server/README.md#server-functions) answer
with the finished list, or keep a second piece of state.

`lahg analyze` and `lahg build` report it with its place, as LAHG2001, and fail for it with
`--strict`. They try each page without its data, so what only shows up with data is left to
`lahg dev` and to [tests](testing.md) with `renderComponent`, which fail for it as well.

**Handlers** call setters, one after the other: with a value, a function of the state
(`setCount((count) => count + 1)`), or an action for the reducer. A reducer may have
constants and `if`, but no loop. Or they call `rpc()`, once: it changes the state through
`{data: setNote, error: setError, busy: setBusy}`, and nothing else in that handler
happens. Of the event they can read
`type` and, of `target`, `name`, `value`, `checked`, `type`, `href` and
`validationMessage`. Loops, conditions around a setter and variables are reported, since
the handler would do nothing.

Further limits:

- An `if`, an early `return` and `return a ? <B /> : <C />` are decided once, on the server.
  Return one element, and put the condition into it: `<div>{a ? <B /> : <C />}</div>`.
  This is reported.
- A variable that is assigned to (`let label = 'a'; if (open) label = 'b';`) keeps its value.
  Write `const label = open ? 'b' : 'a'`; this is reported.
- A component with state of its own is an island of its own. It cannot change the state of
  the one around it; inside the rows of a list, new rows start with the state the first
  row was sent with.
- `useEffect` runs on the server, once per render, and never in the browser. Compute what
  depends on the state instead of keeping it in a second state, and do in the handler what
  belongs to an event. There is no timer and no access to `document`.
  An effect that changes the state is reported.
- State is sent to the browser. Never put anything secret into it.
- All tags are `.lah` and Dart; there is no way to run JavaScript of your own from a
  component. Scripts in `public/` work as in any page.
