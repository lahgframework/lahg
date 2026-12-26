# API reference

The public API of the plugin system and the official packages. Doc comments in the
source say more; `dart doc` in a package turns them into HTML. The API of the framework
itself is in the READMEs of [lahg_server](../packages/lahg_server/README.md),
[lahg_compiler](../packages/lahg_compiler/README.md) and
[lahg_cli](../packages/lahg_cli/README.md).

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
| `badge`, `button`, `card`, `checkbox`, `dialog`, `input`, `label`, `radio`, `select`, `spinner`, `textarea` | `alert-dialog`, `confirm-dialog`, `dropdown-field`, `form-field`, `login-form`, `pagination`, `password-field`, `search-field` |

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
