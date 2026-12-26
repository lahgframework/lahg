/// What happened to a form so far.
enum FormStatus {
  /// Nothing was sent, or it was reset.
  idle,

  /// It was sent, but something in it is not valid.
  invalid,

  /// It was sent and accepted.
  submitted,
}

/// The state of a form at one moment. It does not change; each step returns
/// the next one.
///
/// A component holds the same as a plain object, and `control.lah` takes the
/// same steps in the browser.
final class FormState {
  const FormState._({
    required this.initial,
    required this.values,
    this.touched = const {},
    this.errors = const {},
    this.status = FormStatus.idle,
    this.message,
  });

  /// A form showing [values], texts and booleans by field.
  FormState.start(Map<String, Object> values)
    : this._(
        initial: Map.unmodifiable(values),
        values: Map.unmodifiable(values),
      );

  /// The inverse of [toJson], for the fields of [initial] only. [json] may
  /// come from a client: whatever is not a text or a boolean of one of these
  /// fields is left out.
  factory FormState.fromJson(Object? json, {required FormState blank}) {
    final map = json is Map ? json : const <Object?, Object?>{};
    Map<String, Object> values(Object? given, Map<String, Object> otherwise) =>
        Map.unmodifiable({
          for (final MapEntry(key: name, :value) in otherwise.entries)
            name: switch (given is Map ? given[name] : null) {
              final String text when value is String => text,
              final bool on when value is bool => on,
              _ => value,
            },
        });
    final initial = values(map['initial'], blank.initial);
    final touched = map['touched'];
    return FormState._(
      initial: initial,
      values: values(map['values'], initial),
      touched: Set.unmodifiable({
        for (final name in initial.keys)
          if (touched is Map && touched[name] == true) name,
      }),
    );
  }

  /// What the form started with, or was last accepted with.
  final Map<String, Object> initial;

  /// What the fields hold now: a text, or a boolean for a checkbox.
  final Map<String, Object> values;

  /// The fields somebody has been in and left.
  final Set<String> touched;

  /// What is wrong, by field.
  final Map<String, String> errors;

  final FormStatus status;

  /// What to tell about the form as a whole.
  final String? message;

  /// The fields that differ from [initial].
  Set<String> get dirty => {
    for (final MapEntry(key: name, :value) in values.entries)
      if (value != initial[name]) name,
  };

  bool get isDirty => dirty.isNotEmpty;

  /// Something was entered into [name]. What was wrong with it is history,
  /// and so is what became of the form when it was last sent.
  FormState enter(String name, Object value) {
    _check(name, value);
    return FormState._(
      initial: initial,
      values: Map.unmodifiable({...values, name: value}),
      touched: touched,
      errors: Map.unmodifiable({...errors}..remove(name)),
    );
  }

  /// [name] was left; [problem] is what the browser thinks of its value.
  FormState leave(String name, [String problem = '']) {
    _check(name, values[name]);
    return _with(
      touched: {...touched, name},
      errors: {...errors, if (problem.isNotEmpty) name: problem},
    );
  }

  /// Back to [initial].
  FormState reset() => FormState.start(initial);

  /// It was sent and refused because of [errors]. Every field counts as
  /// touched from now on.
  FormState refuse(Map<String, String> errors, {String? message}) =>
      FormState._(
        initial: initial,
        values: values,
        touched: Set.unmodifiable(values.keys),
        errors: Map.unmodifiable(errors),
        status: FormStatus.invalid,
        message: message,
      );

  /// It was sent and accepted. What was sent is now what it is compared with;
  /// with [clear] it goes back to [initial] instead.
  FormState accept({String? message, bool clear = false}) => FormState._(
    initial: clear ? initial : values,
    values: clear ? initial : values,
    status: FormStatus.submitted,
    message: message,
  );

  /// Without what is in the fields [names].
  FormState without(Set<String> names) {
    Map<String, Object> blank(Map<String, Object> values) => {
      for (final MapEntry(key: name, :value) in values.entries)
        name: !names.contains(name)
            ? value
            : value is bool
            ? false
            : '',
    };
    return _with(initial: blank(initial), values: blank(values));
  }

  void _check(String name, Object? value) {
    if (!initial.containsKey(name)) {
      throw ArgumentError.value(name, 'name', 'the form has no such field');
    }
    if (value.runtimeType != initial[name].runtimeType) {
      throw ArgumentError.value(
        value,
        name,
        'a field holds a text, or a boolean',
      );
    }
  }

  FormState _with({
    Map<String, Object>? initial,
    Map<String, Object>? values,
    Set<String>? touched,
    Map<String, String>? errors,
  }) => FormState._(
    initial: Map.unmodifiable(initial ?? this.initial),
    values: Map.unmodifiable(values ?? this.values),
    touched: Set.unmodifiable(touched ?? this.touched),
    errors: Map.unmodifiable(errors ?? this.errors),
    status: status,
    message: message,
  );

  /// The object components work with. `dirty` and `touched` are by field;
  /// `changes` counts the dirty ones.
  Map<String, Object?> toJson() {
    final dirty = this.dirty;
    return {
      'initial': initial,
      'values': values,
      'touched': {for (final name in touched) name: true},
      'dirty': {for (final name in dirty) name: true},
      'changes': dirty.length,
      'errors': errors,
      'status': status.name,
      'message': message,
    };
  }
}
