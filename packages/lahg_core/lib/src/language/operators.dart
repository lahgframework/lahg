/// What the operators and built-in methods of `.lah` expressions do to values.
///
/// The server evaluates an expression to render a page, and the browser runtime
/// evaluates the same expression again when state changes. Both use this
/// library: were there two versions, a page would change the moment it
/// becomes interactive.
///
/// The rules are JavaScript's, with these differences:
///
/// * `null` and `undefined` are one value. As a number it is `NaN`, like
///   `undefined`; as text it is `null`.
/// * `==` means `===`, and lists and objects are equal when their contents are:
///   state travels as JSON, which has no identity.
/// * `+` joins two lists.
library;

import 'dart:math' as math;

/// JavaScript's idea of a true value.
bool isTruthy(Object? value) {
  if (value == null || value is bool) return value == true;
  if (value is num) return value != 0 && !value.isNaN;
  if (value is String) return value.isNotEmpty;
  return true;
}

/// `operator operand`. A callable [operand] of `typeof` is for the caller to
/// recognize.
Object? unaryOperation(String operator, Object? operand) => switch (operator) {
  '!' => !isTruthy(operand),
  '-' => _exact(-toNumber(operand), operand, 0),
  '+' => operand is num ? operand : toNumber(operand),
  'typeof' => typeName(operand),
  _ => throw ArgumentError('unsupported operator "$operator"'),
};

/// What `typeof` says about a [value] that is not callable.
String typeName(Object? value) => switch (value) {
  null => 'undefined',
  bool() => 'boolean',
  num() => 'number',
  String() => 'string',
  _ => 'object',
};

/// `left operator right` for every operator that evaluates both sides.
Object? binaryOperation(String operator, Object? left, Object? right) {
  switch (operator) {
    case '+':
      if (left is List && right is List) return [...left, ...right];
      if (_isText(left) || _isText(right)) {
        return '${stringify(left)}${stringify(right)}';
      }
      return _exact(toNumber(left) + toNumber(right), left, right);
    case '-':
      return _exact(toNumber(left) - toNumber(right), left, right);
    case '*':
      return _exact(toNumber(left) * toNumber(right), left, right);
    case '/':
      return toNumber(left) / toNumber(right);
    case '%':
      // JavaScript's `%` keeps the sign of the left side; Dart's does not.
      return _exact(toNumber(left).remainder(toNumber(right)), left, right);
    case '**':
      return _whole(_power(toNumber(left), toNumber(right)));
    case '==':
    case '===':
      return isEqual(left, right);
    case '!=':
    case '!==':
      return !isEqual(left, right);
    case '<':
      return _ordered(left, right, (order) => order < 0);
    case '>':
      return _ordered(left, right, (order) => order > 0);
    case '<=':
      return _ordered(left, right, (order) => order <= 0);
    case '>=':
      return _ordered(left, right, (order) => order >= 0);
  }
  throw ArgumentError('unsupported operator "$operator"');
}

/// Whether adding [value] to anything gives a text.
bool _isText(Object? value) => value != null && value is! num && value is! bool;

/// The largest number up to which every whole number has a `double`.
const int _maxExact = 9007199254740991;

/// [result], as an `int` when both sides were: Dart tells `3` from `3.0`.
/// Beyond [_maxExact] it stays a `double`, where an `int` would overflow.
num _exact(double result, Object? left, Object? right) =>
    left is int &&
        right is int &&
        result.abs() <= _maxExact &&
        !(result == 0 && result.isNegative)
    ? result.toInt()
    : result;

/// [result], as an `int` when it is a whole number that fits.
num _whole(double result) =>
    result.abs() <= _maxExact && result == result.truncateToDouble()
    ? result.toInt()
    : result;

double _power(double base, double exponent) =>
    // Dart says 1 here, and JavaScript that nobody knows.
    exponent.isNaN || base.abs() == 1 && exponent.isInfinite
    ? double.nan
    : math.pow(base, exponent).toDouble();

/// The functions of `Math`, the only ones there are.
const Set<String> mathFunctions = {
  'abs',
  'ceil',
  'floor',
  'max',
  'min',
  'round',
};

/// Calls [name], one of [mathFunctions].
num mathFunction(String name, List<Object?> args) {
  if (name == 'max' || name == 'min') {
    final isMax = name == 'max';
    var found = isMax ? double.negativeInfinity : double.infinity;
    for (final arg in args) {
      final value = toNumber(arg);
      if (value.isNaN) return value;
      if (isMax ? value > found : value < found) found = value;
    }
    return _whole(found);
  }
  final value = args.isEmpty ? double.nan : toNumber(args.first);
  return _whole(switch (name) {
    'abs' => value.abs(),
    'ceil' => value.ceilToDouble(),
    'floor' => value.floorToDouble(),
    // A half goes up, also below zero; `round` of Dart goes away from it.
    'round' when value.isFinite =>
      value - value.floorToDouble() >= 0.5
          ? value.floorToDouble() + 1
          : value.floorToDouble(),
    'round' => value,
    _ => throw ArgumentError('Math has no "$name"'),
  });
}

/// What arithmetic makes of a value.
double toNumber(Object? value) {
  if (value is num) return value.toDouble();
  if (value is bool) return value ? 1 : 0;
  if (value == null || value is Map) return double.nan;
  final text = stringify(value).trim();
  if (text.isEmpty) return 0;
  final parsed = double.tryParse(text);
  if (parsed != null) return parsed;
  return _prefixed.hasMatch(text)
      ? int.tryParse(
              text.substring(2),
              radix: switch (text[1]) {
                'x' || 'X' => 16,
                'o' || 'O' => 8,
                _ => 2,
              },
            )?.toDouble() ??
            double.nan
      : double.nan;
}

final RegExp _prefixed = RegExp('^0[xXoObB][0-9a-fA-F]+\$');

/// `===`. Lists and objects are compared by content.
bool isEqual(Object? left, Object? right) {
  if (left is num && right is num) return left.toDouble() == right.toDouble();
  if (left is List && right is List) {
    if (left.length != right.length) return false;
    for (var i = 0; i < left.length; i++) {
      if (!isEqual(left[i], right[i])) return false;
    }
    return true;
  }
  if (left is Map && right is Map) {
    if (left.length != right.length) return false;
    for (final MapEntry(:key, :value) in left.entries) {
      if (!right.containsKey(key) || !isEqual(value, right[key])) return false;
    }
    return true;
  }
  return left == right;
}

/// Nothing is smaller, greater or equal to what is not a number.
bool _ordered(Object? left, Object? right, bool Function(int order) test) {
  final a = left is List || left is Map ? stringify(left) : left;
  final b = right is List || right is Map ? stringify(right) : right;
  if (a is String && b is String) return test(a.compareTo(b));
  final x = toNumber(a);
  final y = toNumber(b);
  if (x.isNaN || y.isNaN) return false;
  return test(x == y ? 0 : x.compareTo(y)); // 0.compareTo(-0.0) is not 0
}

/// How a value reads as text; whole numbers have no `.0`, and what a page is
/// told about a failed call, `{code, message, status, fields}`, is its message.
String stringify(Object? value) {
  if (value == null) return 'null';
  if (value is String) return value;
  if (value is bool) return '$value';
  if (value is num) {
    if (value == 0) return '0'; // also -0.0
    final text = '$value';
    return text.endsWith('.0') ? text.substring(0, text.length - 2) : text;
  }
  if (value is List) {
    return value.map((item) => item == null ? '' : stringify(item)).join(',');
  }
  if (value is Map) {
    // Not a pattern: that is several times as much code in the browser.
    if (value.length == 4 &&
        value['code'] is String &&
        value['status'] is num &&
        value['fields'] is Map) {
      if (value['message'] case final String message) return message;
    }
    return '{${[for (final MapEntry(:key, :value) in value.entries) '$key: ${stringify(value)}'].join(', ')}}';
  }
  return '$value';
}

// ---------------------------------------------------------------------------
// Methods
// ---------------------------------------------------------------------------

/// What [callMethod] returns for a method that does not exist.
const Object noSuchMethodResult = _NoMethod();

class _NoMethod {
  const _NoMethod();
}

/// The longest text `repeat`, `padStart` and `padEnd` make: a count that came
/// with a request must not fill the memory of the server.
const int maxTextLength = 1 << 24;

/// The position [key] names in a list or text, as in `list[key]`, or `null`
/// when it names none: `-1`, `0.5`, `1 / 0`, `"first"`.
int? listIndex(Object? key) {
  if (key is num) {
    if (!key.isFinite || key < 0 || key != key.truncateToDouble()) return null;
    return key.toInt();
  }
  final text = '$key';
  return _position.hasMatch(text) ? int.parse(text) : null;
}

final RegExp _position = RegExp(r'^(0|[1-9]\d{0,14})$');

/// Calls the built-in method [name] of a text, list or number.
///
/// Methods that take a function (`map`, `filter`, ...) are not here: calling
/// one is up to the evaluator. Returns [noSuchMethodResult] when [target] has
/// no such method, and throws an [ArgumentError] for arguments that make no
/// sense.
Object? callMethod(Object? target, String name, List<Object?> args) =>
    switch (target) {
      String() => _ofText(target, name, args),
      List() => _ofList(target, name, args),
      num() => _ofNumber(target, name, args),
      _ => noSuchMethodResult,
    };

/// The methods of a list that [callListMethod] knows.
const Set<String> listMethods = {
  'map',
  'filter',
  'find',
  'findIndex',
  'some',
  'every',
};

/// Calls the method [name] of [list] that asks [function] for every item and
/// its index, or returns [noSuchMethodResult].
Object? callListMethod(
  List<Object?> list,
  String name,
  Object? Function(Object? item, int index) function,
) {
  if (name == 'map') {
    return [for (final (i, item) in list.indexed) function(item, i)];
  }
  if (!listMethods.contains(name)) return noSuchMethodResult;
  final found = <Object?>[];
  for (final (i, item) in list.indexed) {
    final holds = isTruthy(function(item, i));
    switch (name) {
      case 'filter':
        if (holds) found.add(item);
      case 'every':
        if (!holds) return false;
      default:
        if (holds) {
          return switch (name) {
            'find' => item,
            'findIndex' => i,
            _ => true,
          };
        }
    }
  }
  return switch (name) {
    'filter' => found,
    'every' => true,
    'some' => false,
    'find' => null,
    _ => -1,
  };
}

/// A new list with the items of [list] in order: as [compare] says, with a
/// number below, above or equal to zero, and otherwise from small to great,
/// numbers by their value and everything else as text, with nothing at the
/// end. Items that are equal stay in the order they had.
List<Object?> sortList(
  List<Object?> list, [
  Object? Function(Object? a, Object? b)? compare,
]) {
  final items = [...list.indexed]
    ..sort((a, b) {
      final order = compare == null
          ? _natural(a.$2, b.$2)
          : toNumber(compare(a.$2, b.$2));
      if (order > 0) return 1;
      return order < 0 ? -1 : a.$1 - b.$1;
    });
  return [for (final (_, item) in items) item];
}

num _natural(Object? a, Object? b) {
  if (a == null || b == null) return (a == null ? 1 : 0) - (b == null ? 1 : 0);
  return a is num && b is num
      ? a.compareTo(b)
      : stringify(a).compareTo(stringify(b));
}

Iterable<Object?> _flat(List<Object?> list, int depth) => list.expand(
  (item) => item is List && depth > 0 ? _flat(item, depth - 1) : [item],
);

Object? _ofText(String target, String name, List<Object?> args) {
  final length = target.length;
  switch (name) {
    case 'toUpperCase':
      return target.toUpperCase();
    case 'toLowerCase':
      return target.toLowerCase();
    case 'trim':
      return target.trim();
    case 'trimStart':
      return target.trimLeft();
    case 'trimEnd':
      return target.trimRight();
    case 'includes':
    case 'contains':
      return target.contains(_text(args, 0), _within(args, 1, length, 0));
    case 'startsWith':
      return target.startsWith(_text(args, 0), _within(args, 1, length, 0));
    case 'endsWith':
      return target
          .substring(0, _within(args, 1, length, length))
          .endsWith(_text(args, 0));
    case 'indexOf':
      return target.indexOf(_text(args, 0), _within(args, 1, length, 0));
    case 'lastIndexOf':
      return target.lastIndexOf(
        _text(args, 0),
        _within(args, 1, length, length),
      );
    case 'slice':
      final (start, end) = _range(args, length);
      return target.substring(start, end);
    case 'substring':
      final start = _within(args, 0, length, 0);
      final end = _within(args, 1, length, length);
      return start <= end
          ? target.substring(start, end)
          : target.substring(end, start);
    case 'split':
      if (args.isEmpty || args.first == null) return [target];
      return target.split(_text(args, 0));
    case 'replace':
      return target.replaceFirst(_text(args, 0), _text(args, 1));
    case 'replaceAll':
      return target.replaceAll(_text(args, 0), _text(args, 1));
    case 'repeat':
      final count = _int(args, 0, 0);
      if (count < 0) throw ArgumentError('repeat() expects a positive count');
      _checkLength(length * count.toDouble());
      return target * count;
    case 'padStart':
    case 'padEnd':
      final width = _int(args, 0, 0);
      _checkLength(width.toDouble());
      final missing = width - length;
      final pad = _text(args, 1, ' ');
      if (missing <= 0 || pad.isEmpty) return target;
      final padding = (pad * (missing ~/ pad.length + 1)).substring(0, missing);
      return name == 'padStart' ? '$padding$target' : '$target$padding';
    case 'concat':
      return '$target${args.map(stringify).join()}';
    case 'charAt':
      return _at(target.length, _int(args, 0, 0), (i) => target[i]) ?? '';
    case 'charCodeAt':
      return _at(target.length, _int(args, 0, 0), target.codeUnitAt) ??
          double.nan;
    case 'at':
      return _at(length, _fromEnd(args, length), (i) => target[i]);
    case 'toString':
      return target;
  }
  return noSuchMethodResult;
}

Object? _ofList(List<Object?> target, String name, List<Object?> args) {
  final first = args.isEmpty ? null : args.first;
  switch (name) {
    case 'includes':
      return target.any((item) => isEqual(item, first));
    case 'indexOf':
      return target.indexWhere((item) => isEqual(item, first));
    case 'lastIndexOf':
      return target.lastIndexWhere((item) => isEqual(item, first));
    case 'slice':
      final (start, end) = _range(args, target.length);
      return target.sublist(start, end);
    case 'join':
      return target
          .map((item) => item == null ? '' : stringify(item))
          .join(_text(args, 0, ','));
    case 'concat':
      return [
        ...target,
        for (final value in args)
          if (value is List) ...value else value,
      ];
    case 'reverse':
      return target.reversed.toList();
    case 'sort':
      return sortList(target);
    case 'flat':
      return _flat(target, _int(args, 0, 1)).toList();
    case 'toSpliced':
      final start = _within(
        [_fromEnd(args, target.length)],
        0,
        target.length,
        0,
      );
      if (args.isEmpty) return target.toList();
      final left = target.length - start;
      final taken = args.length == 1 ? left : _within(args, 1, left, 0);
      return [
        ...target.take(start),
        ...args.skip(2),
        ...target.skip(start + taken),
      ];
    case 'fill':
      return List<Object?>.filled(target.length, first);
    case 'at':
      return _at<Object?>(
        target.length,
        _fromEnd(args, target.length),
        (i) => target[i],
      );
    case 'toString':
      return stringify(target);
  }
  return noSuchMethodResult;
}

Object? _ofNumber(num target, String name, List<Object?> args) {
  switch (name) {
    case 'toFixed':
      final digits = _int(args, 0, 0);
      if (digits < 0 || digits > 20) {
        throw ArgumentError('toFixed() expects 0 to 20 digits');
      }
      return target.toStringAsFixed(digits);
    case 'toPrecision':
      if (args.isEmpty || args.first == null) return stringify(target);
      final digits = _int(args, 0, 0);
      if (digits < 1 || digits > 21) {
        throw ArgumentError('toPrecision() expects 1 to 21 digits');
      }
      return target.toStringAsPrecision(digits);
    case 'toString':
      final radix = _int(args, 0, 10);
      if (radix < 2 || radix > 36) {
        throw ArgumentError('toString() expects a base from 2 to 36');
      }
      if (radix == 10 || !target.isFinite) return stringify(target);
      if (target != target.truncateToDouble() || target.abs() > _maxExact) {
        throw ArgumentError(
          'toString() writes only whole numbers in another base than 10',
        );
      }
      return target.toInt().toRadixString(radix);
  }
  return noSuchMethodResult;
}

void _checkLength(double length) {
  if (length > maxTextLength) {
    throw ArgumentError('a text of more than $maxTextLength characters');
  }
}

String _text(List<Object?> args, int index, [String fallback = '']) =>
    index < args.length && args[index] != null
    ? stringify(args[index])
    : fallback;

int _int(List<Object?> args, int index, int fallback) {
  if (index >= args.length || args[index] == null) return fallback;
  final value = toNumber(args[index]);
  if (value.isNaN) return 0;
  return value.clamp(-_maxExact, _maxExact).toInt();
}

/// The argument at [index] as a position in something [length] long.
int _within(List<Object?> args, int index, int length, int fallback) =>
    _int(args, index, fallback).clamp(0, length);

/// The argument as an index, counted from the end when negative.
int _fromEnd(List<Object?> args, int length) {
  final index = _int(args, 0, 0);
  return index < 0 ? index + length : index;
}

(int, int) _range(List<Object?> args, int length) {
  int position(int index, int fallback) {
    final value = _int(args, index, fallback);
    return (value < 0 ? value + length : value).clamp(0, length);
  }

  final start = position(0, 0);
  final end = position(1, length);
  return (start, end < start ? start : end);
}

T? _at<T>(int length, int index, T Function(int index) read) =>
    index >= 0 && index < length ? read(index) : null;
