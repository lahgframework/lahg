/// Validation of untrusted input: request bodies, query strings, forms and
/// the arguments of server functions.
///
/// ```dart
/// final noteInput = Field.object({
///   'title': Field.string(min: 1, max: 100, trim: true),
///   'tags': Field.list(Field.string(max: 20), max: 5).withDefault(const []),
///   'due': Field.date().optional(),
/// });
///
/// final result = noteInput.validate({'title': ' Milk '});
/// result.value;   // {title: Milk, tags: []}
/// ```
///
/// Works anywhere Dart runs and depends on nothing but `lahg_core`.
/// `lahg_server` exports it, and answers a [ValidationException] with `422`;
/// `lahg_forms` builds forms on it.
library;

export 'src/errors.dart';
export 'src/fields.dart';
export 'src/validator.dart' hide PendingRule, runValidator;
