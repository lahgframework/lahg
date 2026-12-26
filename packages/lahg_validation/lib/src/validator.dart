/// How a value is checked: [Validator], and what puts several together.
library;

import 'errors.dart';

/// An asynchronous rule that waits for everything else to be valid.
typedef PendingRule = ({String path, Future<String?> Function() test});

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

  final List<PendingRule> _pending = [];
}

/// What came out of a validation.
class ValidationResult<T> {
  ValidationResult._(this._value, Map<String, String> errors)
    : errors = Map.unmodifiable(errors);

  final T? _value;

  /// Message by field path, empty when everything is valid.
  final Map<String, String> errors;

  bool get isValid => errors.isEmpty;

  /// The checked and converted value. Throws a [ValidationException] when
  /// there is none.
  T get value => isValid ? _value as T : throw ValidationException(errors);
}

/// Checks a value and converts it to [T].
abstract class Validator<T> {
  const Validator();

  /// Whether a missing value is acceptable.
  bool get isOptional => false;

  /// The part of the rules an HTML field can express, as attributes:
  /// `{required: true, maxlength: 80}`. A convenience for people only —
  /// nothing that arrives was necessarily checked by it.
  Map<String, Object> get constraints => const {};

  /// Checks [value]; problems go to [run] under [path], and the result is
  /// then ignored.
  T? check(Object? value, Validation run, String path);

  /// What a missing (or `null`) value becomes.
  T? missing(Validation run, String path) => run.fail(path, 'is required');

  /// Returns the checked value, or throws a [ValidationException] — which a
  /// server answers with `422 validation_error`.
  ///
  /// Throws a [StateError] when the rules include asynchronous ones: those
  /// need [parseAsync].
  T parse(Object? value, {bool fromText = false}) =>
      validate(value, fromText: fromText).value;

  /// [parse] with the rules added by [ruleAsync].
  Future<T> parseAsync(Object? value, {bool fromText = false}) async =>
      (await validateAsync(value, fromText: fromText)).value;

  /// [parse] that returns the problems instead of throwing them.
  ValidationResult<T> validate(Object? value, {bool fromText = false}) {
    final run = Validation(fromText: fromText);
    final result = runValidator(this, value, run, '');
    if (run.failures == 0 && run._pending.isNotEmpty) {
      throw StateError(
        'this validator has asynchronous rules: use validateAsync or '
        'parseAsync',
      );
    }
    return ValidationResult._(result, run.errors);
  }

  /// [validate] with the rules added by [ruleAsync].
  Future<ValidationResult<T>> validateAsync(
    Object? value, {
    bool fromText = false,
  }) async {
    final run = Validation(fromText: fromText);
    final result = runValidator(this, value, run, '');
    if (run.failures == 0) {
      final messages = await Future.wait([
        for (final rule in run._pending) rule.test(),
      ]);
      for (final (index, message) in messages.indexed) {
        if (message != null) run.fail(run._pending[index].path, message);
      }
    }
    return ValidationResult._(result, run.errors);
  }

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

  /// Adds a rule that has to wait for something, like a look into a database.
  ///
  /// It runs last — all of them at once — and only when everything else is
  /// valid, so nobody can make the application work for input it refuses
  /// anyway. What [map] does later than this happens before it.
  Validator<T> ruleAsync(Future<String?> Function(T value) test) =>
      _Mapped<T, T>(this, (value, run, path) {
        run._pending.add((path: path, test: () => test(value)));
        return value;
      });

  /// Replaces what the rules so far have to say by [message].
  Validator<T> withMessage(String message) => _Message<T>(this, message);

  /// Converts a valid value, e.g. a checked map into a class.
  Validator<R> map<R>(R Function(T value) convert) =>
      _Mapped<T, R>(this, (value, run, path) => convert(value));
}

/// Runs [validator] as part of another one.
T? runValidator<T>(
  Validator<T> validator,
  Object? value,
  Validation run,
  String path,
) => value == null
    ? validator.missing(run, path)
    : validator.check(value, run, path);

class _Optional<T> extends Validator<T?> {
  const _Optional(this._inner);

  final Validator<T> _inner;

  @override
  bool get isOptional => true;

  @override
  Map<String, Object> get constraints =>
      {..._inner.constraints}..remove('required');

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
  Map<String, Object> get constraints =>
      {..._inner.constraints}..remove('required');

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
  Map<String, Object> get constraints => _inner.constraints;

  @override
  R? missing(Validation run, String path) => _next(null, run, path);

  @override
  R? check(Object? value, Validation run, String path) =>
      _next(value, run, path);

  R? _next(Object? value, Validation run, String path) {
    final before = run.failures;
    final result = runValidator(_inner, value, run, path);
    return run.failures == before ? _then(result as T, run, path) : null;
  }
}

class _Message<T> extends Validator<T> {
  const _Message(this._inner, this._message);

  final Validator<T> _inner;
  final String _message;

  @override
  bool get isOptional => _inner.isOptional;

  @override
  Map<String, Object> get constraints => _inner.constraints;

  @override
  T? missing(Validation run, String path) => _run(null, run, path);

  @override
  T? check(Object? value, Validation run, String path) =>
      _run(value, run, path);

  T? _run(Object? value, Validation run, String path) {
    final own = Validation(fromText: run.fromText);
    final result = runValidator(_inner, value, own, path);
    run._pending.addAll(own._pending);
    return own.failures == 0 ? result : run.fail(path, _message);
  }
}
