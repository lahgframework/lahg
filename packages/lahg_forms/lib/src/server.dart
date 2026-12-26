import 'dart:async';

import 'package:lahg_server/lahg_server.dart';

import 'definition.dart';
import 'state.dart';

/// What became of a form that was sent.
final class FormResult {
  /// It was accepted. [message] is shown to whoever sent it; [clear] empties
  /// the form for the next one.
  const FormResult.done({this.message, this.clear = false})
    : isAccepted = true,
      errors = const {};

  /// Something is wrong after all: [errors] by field, or [message] about the
  /// whole.
  const FormResult.invalid(this.errors, {this.message})
    : isAccepted = false,
      clear = false;

  final bool isAccepted;

  final Map<String, String> errors;
  final String? message;
  final bool clear;
}

/// Puts a [FormDefinition] behind a server function.
extension FormFunctions on Lahg {
  /// Registers the server function [name], which takes the form [form]:
  ///
  /// ```jsx
  /// <form noValidate onSubmit={() =>
  ///   rpc('contact', {form}, {data: setForm, error: setProblem, busy: setBusy})}>
  /// ```
  ///
  /// What was sent is checked here, whatever the browser thought of it.
  /// [onSubmit] gets values that are valid and converted; it can still refuse
  /// them with [FormResult.invalid] or by throwing a [ValidationException].
  /// Anything else it throws is a failure and goes to `error`.
  ///
  /// The answer is the next state of the form. It is sent back to whoever
  /// sent the form, so put nothing into a message they may not know.
  void formFunction(
    String name,
    FormDefinition form, {
    required Access access,
    required FutureOr<FormResult> Function(
      LahgContext context,
      Map<String, Object?> values,
    )
    onSubmit,
  }) => serverFunction(
    name,
    access: access,
    input: Field.object({'form': Field.record(_anything)}),
    handler: (context, input) async {
      final sent = FormState.fromJson(input['form'], blank: form.start());
      final next = await _answer(context, form, sent, onSubmit);
      return next.without(form.secrets).toJson();
    },
  );

  static const _anything = _Anything();

  static Future<FormState> _answer(
    LahgContext context,
    FormDefinition form,
    FormState sent,
    FutureOr<FormResult> Function(LahgContext, Map<String, Object?>) onSubmit,
  ) async {
    final checked = await form.check(sent);
    if (!checked.isValid) return sent.refuse(checked.errors);
    try {
      final result = await onSubmit(context, checked.value);
      return result.isAccepted
          ? sent.accept(message: result.message, clear: result.clear)
          : sent.refuse(result.errors, message: result.message);
    } on ValidationException catch (error) {
      return sent.refuse(error.errors);
    }
  }
}

/// Leaves the look at the values to [FormState.fromJson].
class _Anything extends Validator<Object?> {
  const _Anything();

  @override
  Object? missing(Validation run, String path) => null;

  @override
  Object? check(Object? value, Validation run, String path) => value;
}
