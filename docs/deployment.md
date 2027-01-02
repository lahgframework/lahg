# Deployment

## Build

```console
lahg build --strict
```

`build/` is all that is needed: one compiled program, pages, static files, the browser
runtime. It runs on the operating system and processor it was built on, without the Dart
SDK. The same source in the same folder gives the same files; the program contains the name
of the folder it was built in. With `--strict`, warnings fail the build; use
it in CI, because a warning, such as an undefined name, usually means that something on a
page will not work.

Start it with

```console
cd build && LAHG_ENV=production LAHG_HOST=127.0.0.1 LAHG_PORT=8080 ./bin/server
```

or, where the command is installed, with `lahg start` in the project. Paths the
application opens itself, such as `sqlite:data/shop.db`, are relative to the folder it is
started in. Keep data outside of `build/`, which the next build replaces.

## Checklist

| | |
|---|---|
| `LAHG_ENV=production` | `lahg start` sets it, `bin/server` does not. Plugins refuse unsafe settings with it |
| HTTPS | sessions need it: their cookie is `Secure`. The server speaks HTTP; a proxy adds TLS |
| `publicDir` | set, so that only that folder can be downloaded |
| `exposeErrors` | not set |
| sessions | in a database (`DatabaseSessionStore`), not in memory |
| secrets | in the environment, not in files of the project |
| `LAHG_LOG_FORMAT=json` | one object per request, for whatever collects logs |
| `LAHG_HEALTH_CHECKS=true` | for whatever restarts or balances |
| backups | of the database; `lahg` makes none |

## Behind a proxy

Put nginx, Caddy or the balancer of your platform in front. It ends TLS, keeps slow
clients away and can limit requests by address.

```nginx
server {
  listen 443 ssl;
  server_name shop.example;

  location / {
    proxy_pass http://127.0.0.1:8080;
    proxy_http_version 1.1;
    proxy_set_header Host $host;
    proxy_set_header Connection "";
    client_max_body_size 1m;
  }
}
```

- **Pass the `Host` header on.** The protection against forged requests compares it with
  `Origin`; without it, forms are refused with `403`.
- LAHG does not read `X-Forwarded-For`, which anyone can send. `rateLimit()` and the limit
  for logins see the address of the proxy: give `rateLimit(key: …)` a header your proxy
  sets, and limit logins in the proxy as well.
- For pages that stream (`Deferred`), turn off buffering: `proxy_buffering off`.
- Without a proxy, a client that sends its headers slowly holds a connection for up to
  twice the idle timeout, four minutes by default. `LAHG_IDLE_TIMEOUT=15` makes that half
  a minute.

## As a service

systemd, for example:

```ini
[Unit]
Description=shop
After=network.target

[Service]
User=shop
WorkingDirectory=/srv/shop
ExecStart=/srv/shop/build/bin/server
Environment=LAHG_ENV=production LAHG_PORT=8080 LAHG_LOG_FORMAT=json
EnvironmentFile=/etc/shop.env
Restart=on-failure
TimeoutStopSec=30

[Install]
WantedBy=multi-user.target
```

On `SIGTERM` the server takes no new connections and lets open requests finish, for
`LAHG_SHUTDOWN_TIMEOUT` seconds at most.

## In a container

```dockerfile
FROM dart:3.14 AS build
WORKDIR /app
COPY . .
RUN dart pub get && dart run lahg_cli:lahg build --strict

FROM debian:stable-slim
COPY --from=build /app/build /app
RUN mkdir /data && chown 1000 /data
VOLUME /data
WORKDIR /data
ENV LAHG_ENV=production LAHG_HOST=0.0.0.0 LAHG_PORT=8080 LAHG_LOG_FORMAT=json
USER 1000
EXPOSE 8080
CMD ["/app/bin/server"]
```

If the project uses the SDK, put the archive for Linux next to the `Dockerfile` and let the
first part be

```dockerfile
FROM dart:3.14 AS build
ADD lahg-sdk-2.5.0-linux-x64.tar.gz /opt
ENV PATH="/opt/lahg-sdk-2.5.0/bin:$PATH"
WORKDIR /app
COPY . .
RUN rm -f pubspec_overrides.yaml && lahg sdk use && lahg build --strict
```

`LAHG_HOST=0.0.0.0` is needed there: the default only answers to the container itself.
The server is started in `/data`, so that is where `sqlite:data/shop.db` ends up. Give it a
name to keep it when the container is replaced: `docker run -v shop-data:/data …`. A folder
of the host mounted there has to be writable by user 1000.

## More than one server

Processes share nothing, so move what they keep in memory:

- sessions to a database,
- SQLite to PostgreSQL: a SQLite file belongs to one machine,
- `lahg_cache` keeps a cache per process; entries removed in one stay in the others,
- limits of requests and logins count per process.

Rolling restarts work with `/health/ready`: it says `unavailable` as soon as the server is
asked to stop. `LAHG_DRAIN_DELAY=5` keeps it answering for five more seconds, until the
balancer has noticed.

**Migrations** run when the server starts, one process at a time. Those that delete data
are refused; run them by hand. With `DATABASE_MIGRATE=false` a server does not start while
migrations are missing, which suits a separate step in the deployment. During a rolling
restart old code runs against the new schema, so add columns first and remove them in a
later release.

## Security headers

Every answer has `X-Content-Type-Options`, `X-Frame-Options`, `Referrer-Policy` and
`X-Lahg-Version`. The last tells anyone the version of the framework; a proxy can remove
it (`proxy_hide_header X-Lahg-Version`). A Content-Security-Policy is yours to choose:

```dart
import 'package:lahg_server/lahg_server.dart';

void addHeaders(Lahg lahg) => lahg.use(
  securityHeaders(
    frameOptions: 'DENY',
    contentSecurityPolicy: hydrationSafeCsp,
    headers: {'Strict-Transport-Security': 'max-age=31536000'},
  ),
);
```

A policy of your own needs `'self'` in `style-src`. Without it pages still work, but each
one contains all its styles. A policy that only the proxy adds is not known to the
server, so it has to allow them.

## Styles

`lahg build` writes larger stylesheets to files that browsers keep. The first page somebody
opens contains its styles, so it is shown as early as possible; the pages after it only
link them. Nothing has to be set up, and a proxy has to pass on the `Sec-Fetch-*` headers,
which it does unless told otherwise. Without them, every page contains its styles.

Safari does not load the files ahead: there, the second page does.

## Browsers

The runtime is tested in current versions of Chrome, Firefox and WebKit, the engine of
Safari. Pages work without scripts as far as they are links and forms.
