# lahg_dom

What components of LAHG can do with the page in the browser: elements, events,
keys, the window, and putting one element next to another.

An application does not import this package. It writes `.lah`:

```jsx
function Search(props, cycle) {
  const field = cycle.element();
  const { width } = cycle.window;
  cycle.on('keydown', (e) => { e.preventDefault(); field.focus(); }, { key: 'Mod+K' });
  return <input ref={field} aria-label="Search" placeholder={width > 600 ? 'Search (Ctrl K)' : 'Search'} />;
}
```

See [Elements, keys and the window](../../docs/language.md#elements-keys-and-the-window).

## Two libraries

| Library | What it has | Who uses it |
|---|---|---|
| `lahg_dom.dart` | the contract, in plain Dart: `elementMethods`, `elementValues`, `windowValues`, `windowMethods`, `domEvents`, `eventValues`, `KeyCombo`, `placeBox` | the compiler, which checks components against it; the language server, which completes from it |
| `browser.dart` | the code that does it, with `package:web` | the client runtime in `lahg_render` |

A method or value has to be in both: `test/browser_test.dart` goes through the
contract and asks the browser for each value.

## Keys

`KeyCombo.parse('Ctrl+Shift+P')` holds `Ctrl`, `Shift`, `Alt`, `Meta` or `Mod`,
which is Cmd on a Mac and Ctrl elsewhere. Letters ignore Caps Lock. A sign such
as `?` matches however the keyboard types it.

## Placing

`placeBox` puts something next to an anchor: on the wanted side, on the opposite
one when only that has room, and inside the window as far as it fits. In a page
that is `menu.placeBy(button, 'bottom-start')`, which also follows the anchor
while something scrolls.
