# From v0.8 to v0.9

No API was removed and no code has to change. Pages can behave differently where they were
wrong before. Look through this list, then open your pages under `lahg dev` and watch its
terminal: there are new warnings.

**Lists and conditions follow the state in more places.** These used to stay as the server
sent them, or to show the wrong row, without a word:

| | |
|---|---|
| `items.length > 0 && items.map(…)`, `a ? items.map(…) : …` | a list right inside a condition |
| `a ? … : b ? … : …`, `name \|\| <i />`, `open && children` | conditions in conditions, `\|\|` and `??`, children |
| `(item) => item.done ? <li /> : <li />`, `(item) => <>…</>` | rows that are no single element |
| `(item) => { return <li />; }`, `({ id, name }) => <li />` | callbacks with a body, or that take values apart |
| `user && <b>{user.name.trim()}</b>` | a condition whose content needs a value that is not there yet |
| `style={{ width: size }}` | styles |

If you worked around one of them, the workaround keeps working.

**New warnings**, `{…} does not follow the state in the browser`, name what still cannot,
such as `items.filter(…).map(…)`. They are logged when a page is rendered, and
`renderComponent` of `lahg_testing` fails for them, so tests may need a change. [The language](language.md#in-the-browser) shows what to write instead.

**Rows that are no single element** are surrounded by comments, `<!--lahg:row:…-->`. Tests
that compare HTML as text may notice.

**Attributes from data.** `<div {...values}>` leaves out names that would be scripts, such
as `onclick`, or that are no attribute names. A `javascript:` address in `href`, `src`,
`action`, `formAction` and `data` that comes from a value gets `unsafe:` in front. One
written in the page itself is left alone.

**`true` and `false` in some attributes.** `aria-*`, `contentEditable`, `draggable` and
`spellCheck` get the word: `aria-expanded={false}` is `aria-expanded="false"`. Before,
`false` left the attribute out.

**Evaluation follows JavaScript more closely.** `for (const c of text)` goes by characters,
not halves of them; HTML entities, escapes in texts and nested templates are read as in
JavaScript; server and browser agree on operators and methods. What a script engine would
refuse, such as writing to a value that cannot change, is an error with a position, no
longer a failure of the server.

**A request whose body ends early** is answered `400 incomplete_body` and logged in one
line. It used to be logged as an error of the server.

**Versions.** All packages have the version of the framework now, 0.9.0; before it was
0.8.0, 0.4.0 or 0.1.0. The header `X-Lahg-Version` changes with it.

**Safari on `http://localhost`** refuses the `Secure` cookie of sessions, and always did. Set
`SESSION_SECURE=false` for development there.

**Deprecated:** `islandDropsAttribute` of `lahg_render`. It will be removed in 2.0.0.
