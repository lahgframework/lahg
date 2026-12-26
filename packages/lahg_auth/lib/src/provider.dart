import 'dart:async';

import 'package:lahg_server/lahg_server.dart';

/// Checks credentials of one kind.
///
/// ```dart
/// class CompanyDirectory implements AuthProvider {
///   @override
///   String get id => 'directory';
///
///   @override
///   Validator<Map<String, Object?>> get credentials => Field.object({
///     'user': Field.string(min: 1, max: 100),
///     'password': Field.string(min: 1, max: 200),
///   });
///
///   @override
///   String accountOf(Map<String, Object?> credentials) =>
///       credentials['user']! as String;
///
///   @override
///   Future<Principal?> verify(
///     LahgContext context, Map<String, Object?> credentials) async { ... }
/// }
/// ```
abstract interface class AuthProvider {
  /// Unique among the providers of an application, such as `password`. A form
  /// names the one it is for in a field `provider`.
  String get id;

  /// The fields it needs. Anything else is refused before [verify].
  Validator<Map<String, Object?>> get credentials;

  /// The account [credentials] are for, whether or not it exists. Wrong
  /// attempts are counted by it, see [Auth.maxAttempts]. `null` when the
  /// provider counts them by itself.
  String? accountOf(Map<String, Object?> credentials);

  /// Who [credentials] belong to, or `null` when they are wrong.
  ///
  /// Do not tell an unknown account from a wrong password, neither by an
  /// error nor by answering sooner. An [ApiException] is answered as it is.
  FutureOr<Principal?> verify(
    LahgContext context,
    Map<String, Object?> credentials,
  );
}

/// Email and password, checked by an [AuthService]: accounts in the table
/// `users` of the database, passwords as PBKDF2 hashes.
///
/// The service also counts wrong attempts, per address and email.
class PasswordProvider implements AuthProvider {
  PasswordProvider(this.service);

  final AuthService service;

  @override
  String get id => 'password';

  @override
  Validator<Map<String, Object?>> get credentials => _credentials;

  static final _credentials = Field.object({
    'email': Field.string(min: 1, max: 254, trim: true),
    'password': Field.string(min: 1, max: 200),
  });

  @override
  String? accountOf(Map<String, Object?> credentials) => null;

  @override
  Future<Principal> verify(
    LahgContext context,
    Map<String, Object?> credentials,
  ) async {
    final user = await service.login(
      credentials['email']! as String,
      credentials['password']! as String,
      address: addressOf(context),
    );
    return service.principalOf(user);
  }
}

/// A provider made of a function.
///
/// ```dart
/// CheckedBy(
///   'code',
///   credentials: Field.object({
///     'phone': Field.string(max: 20),
///     'code': Field.string(max: 6),
///   }),
///   account: 'phone',
///   verify: (context, input) => codes.redeem(input['phone'], input['code']),
/// )
/// ```
class CheckedBy implements AuthProvider {
  CheckedBy(
    this.id, {
    required this.credentials,
    required this.account,
    required FutureOr<Principal?> Function(
      LahgContext context,
      Map<String, Object?> credentials,
    )
    verify,
  }) : _verify = verify;

  @override
  final String id;

  @override
  final Validator<Map<String, Object?>> credentials;

  /// The field that names the account.
  final String account;

  final FutureOr<Principal?> Function(LahgContext, Map<String, Object?>)
  _verify;

  @override
  String accountOf(Map<String, Object?> credentials) =>
      '${credentials[account]}'.toLowerCase();

  @override
  FutureOr<Principal?> verify(
    LahgContext context,
    Map<String, Object?> credentials,
  ) => _verify(context, credentials);
}

/// The network address a request came from.
String addressOf(LahgContext context) =>
    context.request.connectionInfo?.remoteAddress.address ?? '';
