import 'package:lahg_validation/lahg_validation.dart';

import 'state.dart';

/// What a form asks for: a schema, and the values it starts with.
///
/// Each field holds one text, or a boolean for a checkbox. Lists and objects
/// inside a form are not supported.
final class FormDefinition {
  /// [initial] may hold what the schema produces — numbers, dates — and leave
  /// fields out. The fields [secrets], such as passwords, are blank in every
  /// answer of the server.
  FormDefinition(
    this.schema, {
    this.initial = const {},
    this.secrets = const {},
  }) {
    for (final MapEntry(key: name, value: field) in schema.fields.entries) {
      if (field is ObjectValidator) {
        throw ArgumentError('"$name" is an object, which a form cannot hold');
      }
    }
    [...initial.keys, ...secrets].forEach(_known);
  }

  final ObjectValidator schema;
  final Map<String, Object?> initial;
  final Set<String> secrets;

  void _known(String name) {
    if (!schema.fields.containsKey(name)) {
      throw ArgumentError('the schema has no field "$name"');
    }
  }

  /// The state before anybody touched the form, showing [values] on top of
  /// [initial].
  FormState start([Map<String, Object?> values = const {}]) {
    values.keys.forEach(_known);
    final all = {...initial, ...values};
    return FormState.start({
      for (final MapEntry(key: name, value: field) in schema.fields.entries)
        name: _shown(all[name], isBoolean: _isBoolean(field)),
    });
  }

  static bool _isBoolean(Validator<Object?> field) =>
      field.constraints['type'] == 'checkbox';

  static Object _shown(Object? value, {required bool isBoolean}) =>
      switch (value) {
        null => isBoolean ? false : '',
        final bool on => on,
        final DateTime date => date.toIso8601String().split('T').first,
        _ => '$value',
      };

  /// What a page needs: `state` for `useState`, and `fields`, the HTML
  /// attributes of each field (see [Validator.constraints]).
  Map<String, Object?> props([Map<String, Object?> values = const {}]) => {
    'state': start(values).toJson(),
    'fields': {
      for (final MapEntry(key: name, value: field) in schema.fields.entries)
        name: field.constraints,
    },
  };

  /// Checks what is in [state] and converts it.
  ///
  /// A field that may be missing and was left empty is missing.
  Future<ValidationResult<Map<String, Object?>>> check(FormState state) =>
      schema.validateAsync({
        for (final MapEntry(key: name, :value) in state.values.entries)
          if (value != '' || !_mayBeMissing(schema.fields[name]!)) name: value,
      }, fromText: true);

  static bool _mayBeMissing(Validator<Object?> field) {
    final run = Validation();
    field.missing(run, '');
    return run.failures == 0;
  }
}
