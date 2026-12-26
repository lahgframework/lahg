/// The validators everything is built from.
library;

import 'validator.dart';

/// The built-in validators.
abstract final class Field {
  /// Text of [min] to [max] characters, optionally [trim]med first, matching
  /// [pattern] or being [oneOf] the given values.
  static Validator<String> string({
    int min = 0,
    int? max,
    bool trim = false,
    RegExp? pattern,
    Set<String>? oneOf,
  }) => _Check<String>(
    (value, run, path) {
      if (value is! String) return run.fail(path, 'must be text');
      final text = trim ? value.trim() : value;
      if (text.length < min) {
        return run.fail(
          path,
          min == 1 ? 'must not be empty' : 'must have at least $min characters',
        );
      }
      if (max != null && text.length > max) {
        return run.fail(path, 'must have at most $max characters');
      }
      // No database stores it as text, so it can only cause trouble later.
      if (text.contains('\u0000')) {
        return run.fail(path, 'contains an invalid character');
      }
      if (pattern != null && !pattern.hasMatch(text)) {
        return run.fail(path, 'has an invalid format');
      }
      if (oneOf != null && !oneOf.contains(text)) {
        return run.fail(path, 'must be one of ${oneOf.join(', ')}');
      }
      return text;
    },
    constraints: {
      // An empty field is sent as an empty text.
      if (min > 0) 'required': true,
      if (min > 1) 'minlength': min,
      'maxlength': ?max,
      'pattern': ?_wholePattern(pattern),
    },
  );

  /// [pattern] as the attribute, which always concerns the whole value.
  static String? _wholePattern(RegExp? pattern) {
    final source = pattern?.pattern;
    if (source == null ||
        !source.startsWith('^') ||
        !source.endsWith(r'$') ||
        source.endsWith(r'\$') ||
        source.contains('|') ||
        !pattern!.isCaseSensitive ||
        pattern.isMultiLine) {
      return null;
    }
    return source.substring(1, source.length - 1);
  }

  static Validator<int> integer({int? min, int? max}) => _Check<int>(
    (value, run, path) {
      final number = run.fromText && value is String && _digits.hasMatch(value)
          ? int.tryParse(value)
          : value;
      if (number is! int) return run.fail(path, 'must be a whole number');
      return _inRange(number, min, max, run, path);
    },
    constraints: {
      'required': true,
      'type': 'number',
      'step': 1,
      'min': ?min,
      'max': ?max,
    },
  );

  static Validator<double> number({num? min, num? max}) => _Check<double>(
    (value, run, path) {
      final number = run.fromText && value is String
          ? num.tryParse(value)
          : value;
      // JSON has no infinity, but 1e999 decodes to it.
      if (number is! num || !number.isFinite) {
        return run.fail(path, 'must be a number');
      }
      return _inRange(number, min, max, run, path)?.toDouble();
    },
    constraints: {
      'required': true,
      'type': 'number',
      'step': 'any',
      'min': ?min,
      'max': ?max,
    },
  );

  static Validator<bool> boolean() => _Check<bool>((value, run, path) {
    final flag = run.fromText && value is String
        ? const {
            'true': true,
            '1': true,
            'on': true,
            'false': false,
            '0': false,
          }[value]
        : value;
    return flag is bool ? flag : run.fail(path, 'must be true or false');
  }, constraints: const {'type': 'checkbox'});

  /// A list of [min] to [max] items, each passing [item].
  static Validator<List<T>> list<T>(
    Validator<T> item, {
    int min = 0,
    int? max,
  }) => _Check<List<T>>((value, run, path) {
    if (value is! List) return run.fail(path, 'must be a list');
    if (value.length < min) {
      return run.fail(path, 'must have at least $min items');
    }
    if (max != null && value.length > max) {
      return run.fail(path, 'must have at most $max items');
    }
    final before = run.failures;
    final items = [
      for (final (index, element) in value.indexed)
        runValidator(item, element, run, '$path[$index]'),
    ];
    return run.failures == before ? items.cast<T>().toList() : null;
  });

  /// An object with exactly these [fields]. Unknown keys are refused, so a
  /// typo or a smuggled `isAdmin` is noticed; [ignoreUnknown] drops them.
  static ObjectValidator object(
    Map<String, Validator<Object?>> fields, {
    bool ignoreUnknown = false,
  }) => ObjectValidator._(Map.unmodifiable(fields), ignoreUnknown, const []);

  /// An object whose keys are data: up to [max] of them, each value passing
  /// [value].
  static Validator<Map<String, T>> record<T>(
    Validator<T> value, {
    int max = 100,
  }) => _Check<Map<String, T>>((input, run, path) {
    if (input is! Map) return run.fail(path, 'must be an object');
    if (input.length > max) {
      return run.fail(path, 'must have at most $max entries');
    }
    final before = run.failures;
    final result = {
      for (final MapEntry(:key, value: entry) in input.entries)
        '$key': runValidator(
          value,
          entry,
          run,
          path.isEmpty ? '$key' : '$path.$key',
        ),
    };
    return run.failures == before ? result.cast<String, T>() : null;
  });

  /// What the first of [choices] that accepts the value makes of it.
  static Validator<T> anyOf<T>(List<Validator<T>> choices) =>
      _Check<T>((value, run, path) {
        for (final choice in choices) {
          final result = choice.validate(value, fromText: run.fromText);
          if (result.isValid) return result.value;
        }
        return run.fail(path, 'has none of the accepted forms');
      });

  /// An email address, trimmed. Whether somebody reads what is sent there,
  /// only a message can tell.
  static Validator<String> email({int max = 254}) => _Constrained(
    string(
      min: 1,
      max: max,
      trim: true,
      pattern: _email,
    ).withMessage('must be an email address'),
    {'required': true, 'maxlength': max, 'type': 'email'},
  );

  /// A day written `2026-01-31`, as midnight UTC.
  static Validator<DateTime> date({DateTime? min, DateTime? max}) =>
      _Check<DateTime>(
        (value, run, path) {
          final day = value is String && _day.hasMatch(value)
              ? DateTime.tryParse('${value}T00:00:00Z')
              : null;
          // February 31 is read as March 3.
          if (day == null || _written(day) != value) {
            return run.fail(path, 'must be a date, like 2026-01-31');
          }
          if (min != null && day.isBefore(min)) {
            return run.fail(path, 'must not be before ${_written(min)}');
          }
          if (max != null && day.isAfter(max)) {
            return run.fail(path, 'must not be after ${_written(max)}');
          }
          return day;
        },
        constraints: {
          'required': true,
          'type': 'date',
          if (min != null) 'min': _written(min),
          if (max != null) 'max': _written(max),
        },
      );

  static final _email = RegExp(
    r"^[A-Za-z0-9.!#$%&'*+/=?^_`{|}~-]+@[A-Za-z0-9]"
    r'(?:[A-Za-z0-9-]*[A-Za-z0-9])?(?:\.[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?)+$',
  );
  static final _day = RegExp(r'^\d{4}-\d{2}-\d{2}$');
  static String _written(DateTime day) =>
      day.toIso8601String().split('T').first;

  /// No arguments at all: a missing value or an empty object.
  static Validator<void> nothing() =>
      object(const {}).optional().map<void>((_) {});

  static final RegExp _digits = RegExp(r'^-?\d+$');

  static N? _inRange<N extends num>(
    N value,
    num? min,
    num? max,
    Validation run,
    String path,
  ) {
    if (min != null && value < min) {
      return run.fail(path, 'must be at least $min');
    }
    if (max != null && value > max) {
      return run.fail(path, 'must be at most $max');
    }
    return value;
  }
}

/// An object with known fields, the base of every schema.
///
/// Schemas are values: each method returns a new one.
///
/// ```dart
/// final account = Field.object({'email': Field.email(), 'name': Field.string()});
/// final signUp = account
///     .extend({'password': password, 'again': password})
///     .refine('again', (v) => v['again'] == v['password'] ? null : 'does not match');
/// final change = account.partial();
/// ```
class ObjectValidator extends Validator<Map<String, Object?>> {
  const ObjectValidator._(this.fields, this.ignoreUnknown, this._refinements);

  final Map<String, Validator<Object?>> fields;

  /// Whether unknown keys are dropped rather than refused.
  final bool ignoreUnknown;

  final List<(String, String? Function(Map<String, Object?> values))>
  _refinements;

  /// This object with [more] fields, which replace those of the same name.
  ObjectValidator extend(Map<String, Validator<Object?>> more) =>
      ObjectValidator._(
        Map.unmodifiable({...fields, ...more}),
        ignoreUnknown,
        _refinements,
      );

  /// Only the fields [names]. Rules added by [refine] are left behind: they
  /// may need the others.
  ObjectValidator pick(Set<String> names) => ObjectValidator._(
    Map.unmodifiable({for (final name in names) name: _field(name)}),
    ignoreUnknown,
    const [],
  );

  /// All fields but [names]; like [pick] without the rules of [refine].
  ObjectValidator omit(Set<String> names) {
    names.forEach(_field);
    return pick(fields.keys.toSet().difference(names));
  }

  /// Every field optional, for changes of a part. Like [pick] without the
  /// rules of [refine].
  ObjectValidator partial() => ObjectValidator._(
    Map.unmodifiable({
      for (final MapEntry(:key, :value) in fields.entries)
        key: value.isOptional ? value : value.optional(),
    }),
    ignoreUnknown,
    const [],
  );

  /// Adds a rule about several fields, whose message belongs to [field]. It
  /// runs when all fields are valid by themselves.
  ObjectValidator refine(
    String field,
    String? Function(Map<String, Object?> values) test,
  ) {
    _field(field);
    return ObjectValidator._(fields, ignoreUnknown, [
      ..._refinements,
      (field, test),
    ]);
  }

  Validator<Object?> _field(String name) =>
      fields[name] ??
      (throw ArgumentError.value(name, 'field', 'the schema has none of'));

  @override
  Map<String, Object?>? check(Object? value, Validation run, String path) {
    if (value is! Map) return run.fail(path, 'must be an object');
    final before = run.failures;
    String at(Object? key) => path.isEmpty ? '$key' : '$path.$key';
    final result = <String, Object?>{};
    for (final MapEntry(key: name, value: field) in fields.entries) {
      if (!value.containsKey(name) && field.isOptional) continue;
      result[name] = runValidator<Object?>(field, value[name], run, at(name));
    }
    if (!ignoreUnknown) {
      for (final key in value.keys) {
        if (!fields.containsKey(key)) run.fail(at(key), 'is not expected');
      }
    }
    if (run.failures > before) return null;
    for (final (field, test) in _refinements) {
      if (test(result) case final message?) run.fail(at(field), message);
    }
    return run.failures == before ? result : null;
  }
}

class _Check<T> extends Validator<T> {
  const _Check(this._test, {this.constraints = const {}});

  final T? Function(Object value, Validation run, String path) _test;

  @override
  final Map<String, Object> constraints;

  @override
  T? check(Object? value, Validation run, String path) =>
      _test(value!, run, path);
}

/// [_inner] that tells other [constraints].
class _Constrained<T> extends Validator<T> {
  const _Constrained(this._inner, this.constraints);

  final Validator<T> _inner;

  @override
  final Map<String, Object> constraints;

  @override
  T? missing(Validation run, String path) => _inner.missing(run, path);

  @override
  T? check(Object? value, Validation run, String path) =>
      _inner.check(value, run, path);
}
