/// What the operators of the language do to values.
///
/// Shared by the interpreter and by constant folding, so that an expression
/// computed ahead of time cannot differ from one computed during a render.
library;

import 'interpreter.dart' show LahgException;

bool isTruthy(Object? value) {
  if (value == null || value is bool) return value == true;
  if (value is num) return value != 0 && !value.isNaN;
  if (value is String) return value.isNotEmpty;
  return true;
}

/// `operator operand`. A callable [operand] of `typeof` is for the caller to
/// recognize.
Object? unaryOperation(String operator, Object? operand) {
  switch (operator) {
    case '!':
      return !isTruthy(operand);
    case '-':
      if (operand is num) return -operand;
      final parsed = double.tryParse('$operand');
      return parsed == null ? double.nan : -parsed;
    case '+':
      if (operand is num) return operand;
      return double.tryParse('$operand') ?? double.nan;
    case 'typeof':
      return switch (operand) {
        null => 'undefined',
        bool() => 'boolean',
        num() => 'number',
        String() => 'string',
        _ => 'object',
      };
  }
  throw LahgException('unsupported operator "$operator"');
}

/// `left operator right` for every operator that evaluates both sides.
Object? binaryOperation(String operator, Object? left, Object? right) {
  switch (operator) {
    case '+':
      if (left is String || right is String) {
        return '${stringify(left)}${stringify(right)}';
      }
      if (left is num && right is num) return left + right;
      if (left is List && right is List) return [...left, ...right];
      return '${stringify(left)}${stringify(right)}';
    case '-':
    case '*':
    case '/':
    case '%':
      final l = toNumber(left);
      final r = toNumber(right);
      return switch (operator) {
        '-' => l - r,
        '*' => l * r,
        '/' => l / r,
        // JavaScript's `%` keeps the sign of the left side; Dart's does not.
        _ => l.remainder(r),
      };
    case '==':
    case '===':
      return looselyEqual(left, right);
    case '!=':
    case '!==':
      return !looselyEqual(left, right);
    case '<':
      return _compare(left, right) < 0;
    case '>':
      return _compare(left, right) > 0;
    case '<=':
      return _compare(left, right) <= 0;
    case '>=':
      return _compare(left, right) >= 0;
  }
  throw LahgException('unsupported operator "$operator"');
}

/// What arithmetic makes of a value.
double toNumber(Object? value) {
  if (value is num) return value.toDouble();
  if (value is bool) return value ? 1 : 0;
  return double.tryParse('$value') ?? double.nan;
}

/// `==` and `===`: lists and objects are compared by content.
bool looselyEqual(Object? left, Object? right) {
  if (left is num && right is num) {
    return left.toDouble() == right.toDouble();
  }
  if (left is List && right is List) {
    if (left.length != right.length) return false;
    for (var i = 0; i < left.length; i++) {
      if (!looselyEqual(left[i], right[i])) return false;
    }
    return true;
  }
  if (left is Map && right is Map) {
    if (left.length != right.length) return false;
    var matches = true;
    left.forEach((key, value) {
      if (!right.containsKey(key) || !looselyEqual(value, right[key])) {
        matches = false;
      }
    });
    return matches;
  }
  return left == right;
}

int _compare(Object? left, Object? right) {
  if (left is String && right is String) return left.compareTo(right);
  return toNumber(left).compareTo(toNumber(right));
}

/// How a value reads as text; integral doubles print like integers.
String stringify(Object? value) {
  if (value == null) return 'null';
  if (value is String) return value;
  if (value is bool) return '$value';
  if (value is num) {
    if (value is double && value.isNaN) return 'NaN';
    if (value == value.roundToDouble() && value.abs() < 1e21) {
      return value.toInt().toString();
    }
    return '$value';
  }
  if (value is List) return value.map(stringify).join(',');
  return '$value';
}
