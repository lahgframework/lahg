/// Framework error hierarchy for LAHG.
///
/// Every framework error carries a stable [FrameworkException.code], a
/// human-readable [FrameworkException.message], and optionally the original
/// [cause] and [stackTrace] so failures can be traced across package
/// boundaries without losing information.
///
/// Expected operational failures use `Exception`-based types (these are
/// catchable with `on FrameworkException`). Programming defects should use
/// `Error` subclasses from the Dart SDK instead.
library;

/// Base type for every LAHG framework error.
///
/// ```dart
/// throw ConfigurationError(
///   'port must be between 1 and 65535',
///   code: 'LAHG_CORE1001',
/// );
/// ```
class FrameworkException implements Exception {
  const FrameworkException(
    this.message, {
    this.code = 'LAHG_CORE0000',
    this.cause,
    this.stackTrace,
  });

  /// Stable machine-readable error code (`LAHG_*` namespace).
  ///
  /// Codes are immutable across releases; messages may change.
  final String code;

  /// Human-readable, actionable description.
  final String message;

  /// Original error that triggered this one, when available.
  final Object? cause;

  /// Stack trace of [cause], when captured. Never silently discarded.
  final StackTrace? stackTrace;

  @override
  String toString() {
    final buffer = StringBuffer('$runtimeType($code): $message');
    if (cause != null) {
      buffer.write('\n  caused by: $cause');
    }
    return buffer.toString();
  }
}

/// Invalid or missing configuration → rejected before the framework starts.
class ConfigurationError extends FrameworkException {
  const ConfigurationError(
    super.message, {
    super.code = 'LAHG_CORE1001',
    super.cause,
    super.stackTrace,
  });
}

/// Compilation failed or the compiler was used incorrectly.
class CompilerError extends FrameworkException {
  const CompilerError(
    super.message, {
    super.code = 'LAHG_CORE1002',
    super.cause,
    super.stackTrace,
  });
}

/// A runtime evaluation failure (undefined variable, bad call, ...).
class RuntimeError extends FrameworkException {
  const RuntimeError(
    super.message, {
    super.code = 'LAHG_CORE1003',
    super.cause,
    super.stackTrace,
  });
}

/// Rendering produced invalid output or failed mid-render.
class RenderingError extends FrameworkException {
  const RenderingError(
    super.message, {
    super.code = 'LAHG_CORE1004',
    super.cause,
    super.stackTrace,
  });
}

/// HTTP server failure (bind error, request handling, ...).
class ServerError extends FrameworkException {
  const ServerError(
    super.message, {
    super.code = 'LAHG_CORE1005',
    super.cause,
    super.stackTrace,
  });
}

/// An invalid lifecycle transition or lifecycle misuse.
class LifecycleError extends FrameworkException {
  const LifecycleError(
    super.message, {
    super.code = 'LAHG_CORE1006',
    super.cause,
    super.stackTrace,
  });
}
