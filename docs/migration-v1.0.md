# From v0.9 to v1.0

No code has to change: compiler, browser runtime and server are those of v0.9.0. Give all
lahg packages in `pubspec.yaml` the version or commit of v1.0.0 and run `dart pub get`.

**Versions are compared.** `lahg dev`, `lahg build` and `lahg doctor` stop with exit code 5
when the lahg packages of a project have different minor versions, or not that of the
command:

```text
the lahg packages of the project have different versions: 0.9.0 (lahg_auth), 1.0.0 (lahg_server)
```

Update the others, or run the command of the project, `dart run lahg_cli:lahg`. A different
patch version is only a warning of `lahg doctor`.

**The SDK** is a new way to [install](getting-started.md#install-the-command) lahg. To use it
in an existing project, add `pubspec_overrides.yaml` to `.gitignore` and run `lahg sdk use`.

**What is stable** and what a minor version may change is in
[api.md](api.md#stability).
