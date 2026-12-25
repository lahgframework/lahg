/// The exit codes scripts can rely on.
library;

/// What a finished command reports to the shell.
abstract final class ExitCode {
  static const int success = 0;

  /// Anything without a code of its own. `lahg test` and `lahg start` report
  /// the code of the program they ran instead.
  static const int failure = 1;

  /// Unknown command, unknown option, unusable value.
  static const int usage = 2;

  /// No lahg project here, or its configuration is invalid.
  static const int configuration = 3;

  /// `.lah`, `.jsx` or Dart code does not compile.
  static const int compilation = 4;

  /// The Dart SDK, a dependency or a port is missing or unusable.
  static const int environment = 5;
}

/// Ends a command with a message for the user; there is no stack trace to
/// show, because this is not a defect.
class CliException implements Exception {
  const CliException(this.message, this.exitCode, {this.hint});

  final String message;
  final int exitCode;

  /// What to do about it.
  final String? hint;

  @override
  String toString() => message;
}
