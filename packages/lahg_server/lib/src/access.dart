/// Who is asking, and whether they may: [Principal], [Access] and the
/// middleware built on them.
library;

import 'dart:async';

import 'context.dart';
import 'errors.dart';
import 'middleware.dart' show LahgMiddleware;

/// The authenticated caller of a request.
///
/// Only code on the server creates one, from a session or a verified
/// credential; nothing a client sends is ever taken as a principal.
class Principal {
  Principal(
    Object id, {
    Iterable<String> roles = const [],
    Map<String, Object?> claims = const {},
  }) : id = '$id',
       roles = Set.unmodifiable(roles),
       claims = Map.unmodifiable(claims);

  /// The inverse of [toJson].
  factory Principal.fromJson(Map<String, Object?> json) => Principal(
    json['id']! as String,
    roles: (json['roles']! as List).cast<String>(),
    claims: (json['claims']! as Map).cast<String, Object?>(),
  );

  /// Stable identifier, e.g. the user's primary key.
  final String id;

  final Set<String> roles;

  /// Further facts about the caller (`{'name': ...}`), JSON values only when
  /// the principal is kept in a session.
  final Map<String, Object?> claims;

  bool hasRole(String role) => roles.contains(role);

  Map<String, Object?> toJson() => {
    'id': id,
    'roles': roles.toList(),
    'claims': claims,
  };

  /// Without [claims], which may be personal.
  @override
  String toString() => 'Principal($id, roles: ${roles.join(', ')})';
}

/// A rule deciding who may use a route or a server function.
///
/// Except for [public], every rule denies a request without a [Principal]
/// with `401`, before its own condition is even looked at. A caller who is
/// known but not allowed gets `403`.
class Access {
  const Access._(this._test, {bool open = false}) : _open = open;

  /// Everyone, signed in or not.
  static const Access public = Access._(null, open: true);

  /// Every signed-in caller.
  static const Access authenticated = Access._(null);

  /// Callers with this role.
  static Access role(String role) => anyRole({role});

  /// Callers with at least one of [roles].
  static Access anyRole(Set<String> roles) =>
      Access._((_, principal) => roles.any(principal.hasRole));

  /// Signed-in callers for whom [test] returns `true`.
  static Access where(
    FutureOr<bool> Function(LahgContext context, Principal principal) test,
  ) => Access._(test);

  final bool _open;
  final FutureOr<bool> Function(LahgContext context, Principal principal)?
  _test;

  /// Returns when [context] may pass; throws `401 authentication_required` or
  /// `403 permission_denied` otherwise.
  Future<void> check(LahgContext context) async {
    if (_open) return;
    final principal = context.principal;
    if (principal == null) throw ApiException.unauthenticated();
    final test = _test;
    if (test != null && !await test(context, principal)) {
      throw ApiException.forbidden();
    }
  }
}

/// Middleware letting only requests through that pass [access]:
///
/// ```dart
/// lahg.group('/admin', build, middleware: [authorize(Access.role('admin'))]);
/// ```
///
/// Whatever establishes the principal — `lahg.useSessions`, [authenticate] —
/// must run before it.
LahgMiddleware authorize(Access access) => (request, next) async {
  await access.check(request.context);
  await next();
};

/// Finds out who sent a request, from an API key, a signed header, ...
/// Returns `null` when the request carries no such credential, and throws an
/// [ApiException] to refuse it.
typedef Authenticator = FutureOr<Principal?> Function(LahgContext context);

/// Middleware asking [authenticators] in order until one knows the caller. It
/// never refuses anonymous requests — that is [authorize]'s decision — and
/// keeps a principal established earlier.
LahgMiddleware authenticate(Iterable<Authenticator> authenticators) {
  final all = List.of(authenticators);
  return (request, next) async {
    final context = request.context;
    for (final find in all) {
      if (context.principal != null) break;
      context.principal = await find(context);
    }
    await next();
  };
}
