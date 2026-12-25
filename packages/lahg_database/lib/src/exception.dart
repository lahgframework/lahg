import 'package:lahg_core/lahg_core.dart';

/// What went wrong, independent of the database that reported it.
enum DatabaseErrorKind {
  /// A `UNIQUE` or primary key value already exists.
  uniqueViolation,

  /// A referenced row is missing, or still referenced.
  foreignKeyViolation,

  /// A required column got no value.
  notNullViolation,

  /// A `CHECK` constraint refused the value.
  checkViolation,

  /// Lost against a concurrent transaction (busy, deadlock, serialization):
  /// running the same work again may succeed.
  conflict,

  /// The database cannot be reached or refused the connection.
  connection,

  /// Took longer than allowed.
  timeout,

  /// Anything else: bad SQL, wrong types, a full disk, ...
  other,
}

/// A failure every driver reports in the same shape.
///
/// [message] names tables, columns and constraints, never values — but it
/// still describes the schema, so it belongs in the server log. The driver's
/// own error is in [cause]; it may contain row values and is therefore left
/// out of [toString].
class DatabaseException extends FrameworkException {
  const DatabaseException(
    super.message, {
    this.kind = DatabaseErrorKind.other,
    super.cause,
    super.stackTrace,
  }) : super(code: 'LAHG_DB1001');

  final DatabaseErrorKind kind;

  /// Whether running the whole transaction again may succeed.
  bool get isRetryable => kind == DatabaseErrorKind.conflict;

  @override
  String toString() => 'DatabaseException(${kind.name}): $message';
}
