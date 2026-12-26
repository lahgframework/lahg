# Configuration

Three places, for three questions:

| Where | What |
|---|---|
| `lahg:` in `pubspec.yaml` | what the `lahg` command does: folders, what to build and how |
| arguments of `LahgServer` | what the application is |
| environment variables | what differs from machine to machine |

The environment wins over what the application says, and the options of a command over
both. [Plugins](#plugins) are the exception. A wrong value stops the program with a message that names it.

## `pubspec.yaml`

Listed in the [README of lahg_cli](../packages/lahg_cli/README.md#configuration): `entry`,
`root`, `views`, `public`, `output`, `strict`, `watch`, `minify`, `treeShaking`,
`codeSplitting`, `assetHashing`, `compilationCache`, `sourceMaps`, `plugins`, `host` and
`port`.

## `LahgServer`

| Argument | Default | |
|---|---|---|
| `root` | required | folder of the application |
| `views` | none | folder of pages in `root`; without it all of `root` |
| `publicDir` | none | the only folder with files to download. **Set it**: without it, known web types are served from all of `root` |
| `port` | 8080 | `0` takes any free one |
| `routes` | none | routes, functions and middleware |
| `data` | none | props of pages |
| `plugins` | none | a [`PluginRegistry`](plugins.md) |
| `clientRuntime` | from the command | the browser runtime, when the server runs without `lahg` |
| `methodOverride` | `false` | `_method` in forms |
| `maxBodyBytes` | 1 MiB | larger bodies are refused with `413` |
| `assetCacheControl` | `no-cache` | for static files without a hashed address |
| `watchFiles` | `true` | look for changed files; `false` saves the look |
| `exposeErrors` | `false` | details of errors in answers. **Never in production** |
| `health` | none | what `/health/ready` checks |
| `log` | `false` | log requests as text |
| `onStop` | none | runs after the last request |
| `config` | defaults | a `ServerConfig` with everything in the next table |

## Environment

Read by applications that `lahg dev` or `lahg start` runs, and by `build/bin/server`. A
program started in another way passes them on itself:
`LahgServer(config: ServerConfig.fromEnv(Platform.environment), …)`.

Booleans are `true`, `1`, `yes` or `false`, `0`, `no`. Durations are seconds.

| Variable | Default | |
|---|---|---|
| `LAHG_ENV` | by command | `development`, `test` or `production` |
| `LAHG_HOST` | `127.0.0.1` | address to listen on; `0.0.0.0` for all |
| `LAHG_PORT` | 8080 | |
| `LAHG_COMPRESSION` | `true` | gzip |
| `LAHG_ETAG` | `true` | `ETag` and `304` |
| `LAHG_SERVE_STATIC` | `true` | static files |
| `LAHG_EXPOSE_ERRORS` | `false` | as `exposeErrors` |
| `LAHG_LOG_FORMAT` | `text` | or `json` |
| `LAHG_LOG_LEVEL` | `info` | `debug`, `info`, `warning`, `error`, `off` |
| `LAHG_HEALTH_CHECKS` | `false` | `/health/live`, `/health/ready` |
| `LAHG_MAX_REQUESTS` | 10000 | at the same time; more get `503`. `0`: no limit |
| `LAHG_BODY_TIMEOUT` | 30 | longest pause while a body arrives |
| `LAHG_RESPONSE_TIMEOUT` | 0 | longest time for one answer; `0`: none |
| `LAHG_IDLE_TIMEOUT` | 0 | unused connections; `0`: two minutes |
| `LAHG_SHUTDOWN_TIMEOUT` | 10 | wait for open requests when stopping |
| `LAHG_DRAIN_DELAY` | 0 | go on serving while already "not ready" |
| `LAHG_COMPILER_OPTIMIZE` | `true` | simplify modules; the output is the same |

Of the command itself: `LAHG_COMPILER_STRICT` (as `--strict`) and `LAHG_OPEN_BROWSER`
(as `lahg dev --open`).

`FrameworkConfiguration.fromEnv` also understands `LAHG_APP_NAME`, `LAHG_DEBUG`,
`LAHG_COMPILER_CACHE`, `LAHG_RENDER_RUNTIME`, `LAHG_RENDER_ISLANDS` and `LAHG_WATCH`. They
are for programs that read that object; nothing in the framework acts on them.

## Plugins

What the application passes when registering a plugin wins here; the variable is read when
it passes nothing.

| Variable | Plugin | Default |
|---|---|---|
| `DATABASE_URL` | [lahg.db](../packages/lahg_db/README.md) | required |
| `DATABASE_CONNECT_ATTEMPTS` | lahg.db | 5 |
| `DATABASE_MIGRATE` | lahg.db | `true` |
| `SESSION_LIFETIME_HOURS` | [lahg.session](../packages/lahg_session/README.md) | 168 |
| `SESSION_IDLE_MINUTES` | lahg.session | 1440 |
| `SESSION_SECURE` | lahg.session | `true`; `false` is refused in production |

The PostgreSQL driver on its own reads `DATABASE_URL`, or `PGHOST`, `PGPORT`, `PGUSER`,
`PGPASSWORD`, `PGDATABASE` and `PGSSLMODE`.

There are no `.env` files. Let the shell, the service manager or the platform set
variables, and keep secrets out of `pubspec.yaml` and the repository.
