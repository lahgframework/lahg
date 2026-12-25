/// lahg_core — shared contracts for the LAHG framework.
///
/// Every LAHG package may depend on this library; `lahg_core` itself
/// depends on nothing but the Dart SDK, so the dependency graph stays
/// acyclic:
///
/// ```text
/// lahg_core
///   ↑
///   ├── lahg_compiler
///   ├── lahg_render
///   ├── lahg_server ──► lahg_compiler
///   ├── lahg_language_server ──► lahg_compiler
///   └── lahg_cli ──► all of them
/// ```
///
/// Contents:
///
/// * **Errors** — [FrameworkException] hierarchy with stable codes
///   ([ConfigurationError], [CompilerError], [RuntimeError],
///   [RenderingError], [ServerError], [LifecycleError]).
/// * **Lifecycle** — [ApplicationLifecycle] and [ComponentLifecycle] with
///   enforced state transitions.
/// * **Configuration** — typed, immutable config domains with explicit >
///   env > defaults precedence ([FrameworkConfiguration]).
/// * **Contracts** — [Disposable], [FrameworkModule],
///   [FrameworkDiagnostic].
/// * **Server-only values** — [ServerOnly] keeps secrets out of pages,
///   answers and logs.
library;

export 'src/config.dart';
export 'src/contracts.dart';
export 'src/errors.dart';
export 'src/lifecycle.dart';
export 'src/server_only.dart';

/// Version of this package, mirrored in `pubspec.yaml`.
const String lahgCoreVersion = '0.1.0';
