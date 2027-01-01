/// What the operators of the language do to values, with the errors of the
/// compiler.
///
/// Shared by the interpreter and by constant folding, so that an expression
/// computed ahead of time cannot differ from one computed during a render.
/// The rules themselves are in `lahg_core`: the browser follows them too.
library;

import 'package:lahg_core/language.dart' as language;

import 'interpreter.dart' show LahgException;

export 'package:lahg_core/language.dart'
    show
        callListMethod,
        isTruthy,
        listIndex,
        listMethods,
        mathFunction,
        mathFunctions,
        noSuchMethodResult,
        sortList,
        stringify,
        toNumber;

Object? unaryOperation(String operator, Object? operand) =>
    _checked(() => language.unaryOperation(operator, operand));

Object? binaryOperation(String operator, Object? left, Object? right) =>
    _checked(() => language.binaryOperation(operator, left, right));

/// Calls a built-in method; [language.noSuchMethodResult] if there is none.
Object? callMethod(Object? target, String name, List<Object?> args) =>
    _checked(() => language.callMethod(target, name, args));

/// Whether the method [name] of a list takes a function, which the browser can
/// call too.
bool takesFunction(String name) =>
    language.listMethods.contains(name) || name == 'sort';

/// Whether a text, a list or a number has a built-in method [name] that the
/// browser has too. What a value is, is not always known before it is there.
bool isMethodName(String name) => _methods[name] ??=
    language.listMethods.contains(name) ||
    const ['', <Object?>[], 0].any((target) {
      try {
        return !identical(
          language.callMethod(target, name, const []),
          language.noSuchMethodResult,
        );
      } on ArgumentError {
        return true; // only the arguments are missing
      }
    });

final Map<String, bool> _methods = {};

T _checked<T>(T Function() work) {
  try {
    return work();
  } on ArgumentError catch (error) {
    throw LahgException('${error.message}');
  }
}
