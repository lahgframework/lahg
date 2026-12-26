import 'package:lahg_core/lahg_core.dart';

/// Input that is not valid. [errors] says what is wrong, field by field.
class ValidationException extends FrameworkException {
  ValidationException(Map<String, String> errors)
    : errors = Map.unmodifiable(errors),
      super('Some values are not valid', code: 'LAHG_VALIDATION');

  /// Message by field path (`address.city`, `tags[1]`; `''` is the value
  /// itself). They never repeat the value, which may be a password.
  final Map<String, String> errors;

  @override
  String toString() =>
      'ValidationException: ${errors.entries.map((e) => e.key.isEmpty ? e.value : '${e.key} ${e.value}').join(', ')}';
}
