/// Shared contracts: disposal, modules and diagnostics.
library;

/// A resource that must be released explicitly.
///
/// Implementations must be safe to call more than once: the second call
/// is a no-op.
abstract interface class Disposable {
  /// Releases owned resources. Completes when cleanup finishes.
  Future<void> dispose();
}

/// A unit of the framework that can be initialized and torn down as a
/// whole (a compiler, a server, a runtime host).
///
/// Lifecycle rules:
/// * [initialize] may be called once; calling it again after success is a
///   no-op, calling it after [dispose] throws [LifecycleError].
/// * [dispose] is idempotent.
abstract interface class FrameworkModule {
  /// Whether [initialize] has completed successfully.
  bool get isInitialized;

  /// Prepares the module. Must be called before use.
  Future<void> initialize();

  /// Releases everything the module owns. Idempotent.
  Future<void> dispose();
}

/// A structured diagnostic produced anywhere in the framework.
///
/// Mirrors the compiler's diagnostic shape so servers, tooling and the CLI
/// can report problems from any package in one format.
abstract interface class FrameworkDiagnostic {
  /// Stable machine-readable code.
  String get code;

  /// Human-readable description.
  String get message;

  /// Whether this diagnostic blocks the operation.
  bool get isError;

  /// 1-based line, when the diagnostic has a source position.
  int? get line;

  /// 1-based column, when the diagnostic has a source position.
  int? get column;

  /// Source file path, when applicable.
  String? get file;
}
