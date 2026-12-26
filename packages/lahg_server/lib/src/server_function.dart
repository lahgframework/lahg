/// Server functions: typed, validated and authorized functions the browser
/// calls by name.
///
/// ```dart
/// lahg.serverFunction(
///   'notes.create',
///   access: Access.authenticated,
///   input: Field.object({'title': Field.string(min: 1, max: 100)}),
///   handler: (context, input) => notes.insert({
///     'title': input['title'],
///     'owner': context.principal!.id,       // never from the input
///   }),
/// );
/// ```
///
/// In a page, `rpc('notes.create', {title: title}, {data: setNote, error:
/// setError})` or `service('notes').create(...)` calls it. The page source
/// contains the name only; the handler stays on the server.
///
/// Only functions registered here can be called. A call passes, in this
/// order: the name (`404`), [ServerFunction.access] (`401`, `403`),
/// [ServerFunction.input] (`422`), the handler.
library;

import 'dart:async';

import 'package:lahg_compiler/lahg_compiler.dart' show LahgException;

import 'access.dart';
import 'context.dart';
import 'errors.dart';

import 'package:lahg_validation/lahg_validation.dart';

/// One registered function (see the library documentation).
class ServerFunction<T> {
  ServerFunction(
    this.name, {
    required this.access,
    required this.input,
    required this.handler,
  });

  final String name;

  /// Who may call it. Always stated, so nothing is public by oversight.
  final Access access;

  /// Checks the arguments and turns them into the [handler]'s input.
  final Validator<T> input;

  /// Computes the answer: any JSON value.
  final FutureOr<Object?> Function(LahgContext context, T input) handler;

  /// Checks and runs one call.
  Future<Object?> call(LahgContext context, Object? args) async {
    await access.check(context);
    final checked = await input.validateAsync(args);
    if (!checked.isValid) throw ApiException.validation(checked.errors);
    return await handler(context, checked.value);
  }
}

/// The functions a browser may call, by name.
class ServerFunctionRegistry {
  final Map<String, ServerFunction<Object?>> _functions = {};

  static final RegExp _name = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]*$');

  Iterable<String> get names => _functions.keys;

  bool contains(String name) => _functions.containsKey(name);

  /// Registers [function]; throws a [LahgException] for a malformed or
  /// already used name.
  void register<T>(ServerFunction<T> function) {
    final name = function.name;
    if (!_name.hasMatch(name)) {
      throw LahgException(
        'invalid server function name "$name": '
        'letters, digits, ".", "_" and "-" only, starting alphanumeric',
      );
    }
    if (contains(name)) {
      throw LahgException('duplicate server function "$name"');
    }
    _functions[name] = function;
  }

  /// The function called [name], or `404 unknown_action`.
  ServerFunction<Object?> resolve(String name) =>
      _functions[name] ??
      (throw ApiException(
        status: 404,
        code: 'unknown_action',
        message: 'no server function with this name',
      ));
}
