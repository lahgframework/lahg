# lahg_core

What the other packages have in common. It depends on none of them, only on the Dart SDK.

| | |
|---|---|
| Errors | `FrameworkException` with a `code`; `ConfigurationError`, `LifecycleError` and others |
| Lifecycle | `ApplicationLifecycle`, `ComponentLifecycle`: states, and which may follow which |
| Configuration | `FrameworkConfiguration` with `ServerConfig`, `CompilerConfig` and others: immutable, checked, from the environment with `fromEnv` |
| Secrets | `ServerOnly<T>` prints as `[server-only]` and cannot be encoded as JSON |
| Plugins | `LahgPlugin`, `PluginRegistry`, `PluginConfigSchema`; see the [guide](../../docs/plugins.md) |
| Contracts | `Disposable`, `FrameworkModule`, `FrameworkDiagnostic` |

```dart
import 'dart:io';

import 'package:lahg_core/lahg_core.dart';

void main() {
  final config = ServerConfig.fromEnv(Platform.environment)..validate();
  print('${config.host}:${config.port}');
}
```

`lahg_server` exports all of this. Every setting is in
[docs/configuration.md](../../docs/configuration.md).

`package:lahg_core/language.dart` has the operators, methods and attributes of `.lah`
expressions. The compiler and the browser runtime share it, so that both give the same
result. It may change at any time.

## Tests

```bash
dart test
```
