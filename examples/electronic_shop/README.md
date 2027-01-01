# electronic_shop

Voltra, a shop for electronics: a catalogue with search and filters, a page for each product, a
basket with a checkout, and a light and a dark theme. Everything that moves is written in LAH,
with no script of its own.

```bash
cd examples/electronic_shop
dart pub get
dart run lahg_cli:lahg dev      # http://localhost:8080
dart test                       # test/browser_test.dart needs Chrome
```

Products are in `lib/catalog.dart`. The basket is in the session of a visitor, in memory, and gone
when the server stops. There is no database, and nothing is paid or sent.

| To see | Look at |
| --- | --- |
| a layout that returns `<html>` and has state, for a theme that changes at once and is in the next page | [layout.lah](components/layout.lah), `theme.set` in [app.dart](lib/app.dart) |
| something that follows scrolling, with `cycle.on`, `cycle.element` and `cycle.window` | [layout.lah](components/layout.lah) |
| pictures that lag behind, and numbers that count up, from [`lahg_ui`](../../packages/lahg_ui) | `Parallax` and `Counter` in [band.lah](components/band.lah) |
| a clock that runs, with `cycle.every` and `cycle.after` | [countdown.lah](components/countdown.lah) |
| something that leans towards the mouse | [product_card.lah](components/product_card.lah) |
| state that components share, and state that is kept on the next page | `toasts` and `wish-…` in [product_card.lah](components/product_card.lah), [toasts.lah](components/toasts.lah) |
| a basket whose count follows in the header, with `cycle.query` and `reload` | [product.lah](views/product.lah), [header.lah](components/header.lah), [cart.dart](lib/cart.dart) |
| a filter, a search and an order that are in the address and need no script | [shop.lah](views/shop.lah), `shopData` in [app.dart](lib/app.dart) |
| the page of `404.lah` for a product that does not exist | `NotFoundException` in [app.dart](lib/app.dart) |
| elements that appear while scrolling, in CSS alone | `animation-timeline` in [site.css](styles/site.css) |

Visitors who prefer less motion get none: see `prefersReducedMotion` in the components.

The promo codes are `NEON10` and `FIRST5`.
