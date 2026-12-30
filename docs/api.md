# API reference

What the packages export, and what you can rely on. Doc comments in the source say more;
`dart doc` in a package turns them into HTML. Guides with examples:

| | |
|---|---|
| the LAH language, in `.lah` files | [language.md](language.md) |
| compiler | [lahg_compiler](../packages/lahg_compiler/README.md) |
| rendering, streaming, browser runtime | [lahg_compiler](../packages/lahg_compiler/README.md#structured-and-async-rendering), [lahg_render](../packages/lahg_render/README.md), [lahg_dom](../packages/lahg_dom/README.md) |
| HTTP server, routing, sessions, RPC | [lahg_server](../packages/lahg_server/README.md) |
| command | [lahg_cli](../packages/lahg_cli/README.md) |

Every exported name with its signature is recorded in
[integration_test/api](../integration_test/api), one file per package. A test fails when
code and record differ, or when an exported name has no doc comment.

## Stability

All packages have the same version and are released together; use them from the same
release. `lahg dev`, `build` and `doctor` refuse packages of different minor versions.
Versions follow [semantic versioning](https://semver.org): since 1.0.0 only a major version
may break what is stable.

| | may contain |
|---|---|
| patch, 1.0.0 → 1.0.1 | corrections |
| minor, 1.0 → 1.1 | additions, deprecations, changes of what is *advanced* or *internal* |
| major, 1 → 2 | removal of what was deprecated |

A correction may change what a page looks like where it was wrong before, and may refuse
what was never safe. These are not breaking either, so allow for them:

- a new member of a class. Implement or extend only what is meant for it: `LahgPlugin` with
  `ServerPlugin`, `CompilerPlugin` and `BuildPlugin`, `Database`, `SessionStore`,
  `CacheStore`, `AuthProvider`, `FrameworkModule` and `Disposable`. These get no new member
  without a default in a minor version;
- a new optional parameter, a new value of an enumeration, a new code of an error or
  warning, a new field in JSON that `lahg` prints;
- the wording of messages. Compare codes, not texts.

| | What | Changes |
|---|---|---|
| **Stable** | the language and its attributes; `lahg_server`, `lahg_database`, `lahg_database_postgres`, `lahg_core` and the official packages, except as listed below; from `lahg_compiler` `LahgCompiler`, `CompilerOptions`, `CompilationResult`, `PageCompiler`, `RenderResult`, `Diagnostic`, `LahgErrorCodes`, `Deferred`, `HydrationPayload`, `CompilerPlugin`, `BuildPlugin`; from `lahg_render` `ClientRuntime`; commands, options, exit codes and settings of `lahg`; environment variables | as above, after a deprecation |
| **Advanced** | the syntax tree, `Lexer`, `Parser`, `Evaluator`, `LahgRuntime`, `RenderContext`, `AstRewriter`, `shakeModules`, `ModuleGraph`, the minifiers and other parts of the compiler; `lahg_language_server`; `lahg_dom` and the island functions of `lahg_render`; `ComponentLifecycle` and `ComponentState` of `lahg_core`, which describe the life of a component to tools and are not used by the framework itself | in any minor version, listed in the changelog. A plugin should not list all kinds of nodes in a `switch` without a default |
| **Internal** | `lahg_core/language.dart`, `lahg_compiler/plugin_host.dart`, `lahg_server/host.dart`, `lahg_cli/dev_host.dart`, everything under `src/`, `/_lahg/` addresses, the format of `lahg.json` and `assets.json` and of the hydration payload, `sdk.json`, generated class names, comments and `data-lahg-each`, `-block`, `-bind` and other attributes the compiler writes | in any minor version, without notice |

`lahg_server` exports `lahg_core` and `lahg_compiler`, so an application needs one import.
The tier of a name is the same there.

The version in `PluginInfo` is not that of the package. It says which contract a plugin
keeps for others that name it in `requires`, and changes only with that: `lahg.db`,
`lahg.session` and `lahg.auth` are still at 0.1.0.

**Deprecation.** Something stable is not removed at once. It keeps working for at least one
minor version, is marked `@Deprecated` with what to use instead and when it goes, and is
listed in the changelog and the migration guide. Something insecure may go sooner; the
release notes say so then.

Deprecated now:

| | Instead | Goes in |
|---|---|---|
| `islandDropsAttribute` (`lahg_render`) | `attributeText` answers `null` | 2.0.0 |
| `.jsx` files, pages and skeletons in `.html`, scripts of an application | [LAH and Dart](language.md#only-lah-and-dart) | 2.0.0 |
| `HtmlDocument` (`lahg_compiler`), `index.html` as the default for `entry` of `Lahg` and `LahgServer` | a `.lah` page that returns [`<html>`](language.md#the-document); `index.lah` | 2.0.0 |

[From v1.x to v2.0](migration-v2.0.md) says how to change an application.

## Plugins

`package:lahg_core/lahg_core.dart`, also exported by `lahg_server`:

| | |
|---|---|
| `LahgPlugin` | base class: `info`, `configSchema`, `initialize`, `dispose`, `config` |
| `PluginInfo` | `id`, `version`, `description`, `requires`, `apiVersion` |
| `PluginConfigSchema`, `PluginSetting` | what can be set |
| `PluginConfig` | the values: `string`, `integer`, `boolean`, `strings`, `secret`, `has` |
| `PluginContext` | `config`, `isProduction`, `onDispose`, `plugin<T>()`, `log` |
| `PluginRegistry` | `register`, `initialize`, `dispose`, `stateOf`, `has`, `active` |
| `PluginState`, `ExtensionPoint`, `PluginException` | |

`package:lahg_compiler/lahg_compiler.dart`, also exported by `lahg_server`:

| | |
|---|---|
| `CompilerPlugin` | `transformSource`, `transformModule`, `check`, `transformStylesheet`, `transformDocument` |
| `SourceEditor`, `ParsedModule`, `AstRewriter`, `Diagnostic` | what its hooks work with |
| `BuildPlugin` | `beforeBuild`, `processFile`, `finishFiles`, `afterBuild` |
| `BuildContext`, `StaticFile`, `StaticFiles`, `BuildSummary` | what its hooks work with |

`package:lahg_server/lahg_server.dart`:

| | |
|---|---|
| `ServerPlugin` | `install`, `onStart`, `onStop` |
| `ServerExtensions` | `use`, `route`, `provide`, `onRequest`, `onResponse`, `onError`, `isProduction` |
| `LahgServer(plugins:)`, `Lahg(plugins:)` | |
| `context.validBody`, `validQuery`, `validParams` | input checked by a `Validator` |
| `Lahg.pageAddressOf(path)` | the one address of the page a request path leads to |

## lahg_validation

`Field`, `Validator`, `ObjectValidator`, `ValidationResult`, `ValidationException`,
`Validation.maxErrors`.

## lahg_forms

| | |
|---|---|
| `FormDefinition(schema, initial:, secrets:)` | `start`, `props`, `check` |
| `FormState`, `FormStatus` | `enter`, `leave`, `reset`, `refuse`, `accept`, `without` |
| `app.formFunction(name, form, access:, onSubmit:)` | a server function for a form |
| `FormResult.done`, `FormResult.invalid` | its answers |
| `package:lahg_forms/control.lah` | `Control`; `enter`, `leave`, `reset` |

## lahg_db

`DatabasePlugin`, `DatabaseConfig`, `openDatabase`, `databaseAnswers`,
`database.retryTransaction`, and everything of `lahg_database`: `Database`, `Migrator`,
`Migration`, `Repository`, `SqliteDatabase`, `DatabaseException`.

## lahg_session

`SessionPlugin`, `Sessions.endAllOf`, `SessionKey` with `session.read`, `write` and
`take`; from `lahg_server` `Session`, `SessionStore`, `DatabaseSessionStore`,
`MemorySessionStore`.

## lahg_auth

`AuthPlugin`, `Auth`, `AuthProvider`, `PasswordProvider`, `CheckedBy`, `requireSignIn`,
`safeNext`, `addressOf`; from `lahg_server` `AuthService`, `AuthSchema`, `Principal`,
`Access`, `authorize`, `authenticate`.

## lahg_cache

`Cache`, `CacheStore`, `CacheEntry`, `MemoryCacheStore`, `CacheException`;
`package:lahg_cache/store_check.dart`: `checkCacheStore`.

## lahg_ui

Components, one per file, each the default export:

| `package:lahg_ui/primitives/` | `package:lahg_ui/composites/` |
|---|---|
| `badge`, `button`, `card`, `checkbox`, `dialog`, `input`, `label`, `radio`, `select`, `spinner`, `textarea` | `alert-dialog`, `code-block`, `combobox`, `confirm-button`, `confirm-dialog`, `dropdown-field`, `form-field`, `login-form`, `menu`, `pagination`, `password-field`, `search-field`, `sortable-list`, `tabs`, `toast`, `tooltip` |

Props are in its [README](../packages/lahg_ui/README.md). `choice`, `field-frame`,
`message-dialog` and `utilities/` are for the package itself and may change.

## lahg_testing

| | |
|---|---|
| components | `renderComponent`, `renderFile`, `Rendered`, `isAccessible`, `accessibilityProblems`, `accessibleName`, `roleOf`, `parseDocument`, `textOf` |
| servers | `startServer`, `serveFiles`, `TestServer`, `TestClient`, `TestResponse`, `buildClientRuntime` |
| browser | `openBrowser`, `findBrowser`, `Browser` |
| files | `projectWith`, `writeFile` |
| plugins | `startPlugins`, `checkPluginLifecycle`, `isPluginException` |
