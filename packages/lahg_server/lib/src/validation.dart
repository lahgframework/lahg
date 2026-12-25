/// Validation of untrusted input: request bodies, query strings, route
/// parameters and the arguments of server functions.
///
/// ```dart
/// final noteInput = Field.object({
///   'title': Field.string(min: 1, max: 100, trim: true),
///   'tags': Field.list(Field.string(max: 20), max: 5).withDefault(const []),
///   'due': Field.string().optional(),
/// });
///
/// final note = await context.validBody(noteInput);   // or 422
/// ```
///
/// A failure answers `422 validation_error` with one message per field:
/// `{"error": {"code": "validation_error", "message": ..., "details":
/// {"fields": {"title": "is required", "tags[1]": "must be text"}}}}`.
library;

import 'errors.dart';

/// State of one validation: the problems found, and how to read the input.
class Validation {
  Validation({this.fromText = false});

  /// Whether every value arrives as text (a query string, a form), so
  /// numbers and booleans must be parsed.
  final bool fromText;

  /// Message by field path (`address.city`, `tags[1]`; `''` is the value
  /// itself). Only the first [maxErrors] are kept, so that a huge invalid
  /// list does not produce an even larger answer.
  final Map<String, String> errors = <String, String>{};

  static const int maxErrors = 50;

  /// Records a problem and returns `null`, the value of a failed check.
  Null fail(String path, String message) {
    if (errors.length < maxErrors) errors.putIfAbsent(path, () => message);
    failures++;
    return null;
  }

  /// Problems reported so far, including those not kept.
  int failures = 0;
}

/// Checks a value and converts it to [T].
abstract class Validator<T> {
  const Validator();

  /// Whether a missing value is acceptable.
  bool get isOptional => false;

  /// Checks [value]; problems go to [run] under [path], and the result is
  /// then ignored.
  T? check(Object? value, Validation run, String path);

  /// What a missing (or `null`) value becomes.
  T? missing(Validation run, String path) => run.fail(path, 'is required');

  /// Returns the checked value, or throws `422 validation_error`.
  T parse(Object? value, {bool fromText = false}) {
    final run = Validation(fromText: fromText);
    final result = _run(value, run, '');
    if (run.failures > 0) throw ApiException.validation(run.errors);
    return result as T;
  }

  T? _run(Object? value, Validation run, String path) =>
      value == null ? missing(run, path) : check(value, run, path);

  /// Accepts a missing or `null` value. Inside an object a missing key stays
  /// missing in the result, which is how a `PATCH` tells "leave it" from
  /// "clear it".
  Validator<T?> optional() => _Optional<T>(this);

  /// Replaces a missing or `null` value.
  Validator<T> withDefault(T value) => _Default<T>(this, value);

  /// Adds a rule of your own: [test] returns a message, or `null` when the
  /// value is fine. Runs only for values that passed so far.
  Validator<T> rule(String? Function(T value) test) =>
      _Mapped<T, T>(this, (value, run, path) {
        final message = test(value);
        return message == null ? value : run.fail(path, message);
      });

  /// Converts a valid value, e.g. a checked map into a class.
  Validator<R> map<R>(R Function(T value) convert) =>
      _Mapped<T, R>(this, (value, run, path) => convert(value));
}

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
  }) => _Check<String>((value, run, path) {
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
  });

  static Validator<int> integer({int? min, int? max}) => _Check<int>((
    value,
    run,
    path,
  ) {
    final number = run.fromText && value is String && _digits.hasMatch(value)
        ? int.tryParse(value)
        : value;
    if (number is! int) return run.fail(path, 'must be a whole number');
    return _inRange(number, min, max, run, path);
  });

  static Validator<double> number({num? min, num? max}) =>
      _Check<double>((value, run, path) {
        final number = run.fromText && value is String
            ? num.tryParse(value)
            : value;
        // JSON has no infinity, but 1e999 decodes to it.
        if (number is! num || !number.isFinite) {
          return run.fail(path, 'must be a number');
        }
        return _inRange(number, min, max, run, path)?.toDouble();
      });

  static Validator<bool> boolean() => _Check<bool>((value, run, path) {
    final flag = run.fromText
        ? const {
            'true': true,
            '1': true,
            'on': true,
            'false': false,
            '0': false,
          }[value]
        : value;
    return flag is bool ? flag : run.fail(path, 'must be true or false');
  });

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
        item._run(element, run, '$path[$index]'),
    ];
    return run.failures == before ? items.cast<T>().toList() : null;
  });

  /// An object with exactly these [fields]. Unknown keys are refused, so a
  /// typo or a smuggled `isAdmin` is noticed; [ignoreUnknown] drops them.
  static Validator<Map<String, Object?>> object(
    Map<String, Validator<Object?>> fields, {
    bool ignoreUnknown = false,
  }) => _Check<Map<String, Object?>>((value, run, path) {
    if (value is! Map) return run.fail(path, 'must be an object');
    final before = run.failures;
    String at(Object? key) => path.isEmpty ? '$key' : '$path.$key';
    final result = <String, Object?>{};
    for (final MapEntry(key: name, value: field) in fields.entries) {
      if (!value.containsKey(name) && field.isOptional) continue;
      result[name] = field._run(value[name], run, at(name));
    }
    if (!ignoreUnknown) {
      for (final key in value.keys) {
        if (!fields.containsKey(key)) run.fail(at(key), 'is not expected');
      }
    }
    return run.failures == before ? result : null;
  });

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

class _Check<T> extends Validator<T> {
  const _Check(this._test);

  final T? Function(Object value, Validation run, String path) _test;

  @override
  T? check(Object? value, Validation run, String path) =>
      _test(value!, run, path);
}

class _Optional<T> extends Validator<T?> {
  const _Optional(this._inner);

  final Validator<T> _inner;

  @override
  bool get isOptional => true;

  @override
  T? missing(Validation run, String path) => null;

  @override
  T? check(Object? value, Validation run, String path) =>
      _inner.check(value, run, path);
}

class _Default<T> extends Validator<T> {
  const _Default(this._inner, this._value);

  final Validator<T> _inner;
  final T _value;

  @override
  T? missing(Validation run, String path) => _value;

  @override
  T? check(Object? value, Validation run, String path) =>
      _inner.check(value, run, path);
}

class _Mapped<T, R> extends Validator<R> {
  const _Mapped(this._inner, this._then);

  final Validator<T> _inner;
  final R? Function(T value, Validation run, String path) _then;

  @override
  bool get isOptional => _inner.isOptional;

  @override
  R? missing(Validation run, String path) => _next(null, run, path);

  @override
  R? check(Object? value, Validation run, String path) =>
      _next(value, run, path);

  R? _next(Object? value, Validation run, String path) {
    final before = run.failures;
    final result = _inner._run(value, run, path);
    return run.failures == before ? _then(result as T, run, path) : null;
  }
}
