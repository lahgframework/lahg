# Changelog

## 0.2.0

- **Island engine** — `lib/src/island.dart` is a pure, DOM-free evaluator
  for the declarative attributes `lahg_server` writes: `data-lahg-state`,
  `-on`, `-update`, `-bind`, `-value`, `-class`, `-attrs`. It parses the
  island expression subset (literals, state identifiers, `$event`, member
  access, whitelisted String/Array/Number methods, operators, ternaries,
  arrays, objects with spreads, template literals) and refuses anything
  else with an `IslandException`.
- **DOM glue** — `bin/runtime.dart` binds islands at start-up and after
  every hypermedia swap, applies bindings from live island state, and lets
  an explicit `data-lahg-get/post/...` action always win over an island
  update on the same element.
- **Safety** — `constructor`, `prototype` and `__proto__` property reads
  are refused; only whitelisted methods can be called from markup.
