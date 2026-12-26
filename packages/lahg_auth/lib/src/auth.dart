import 'dart:io';

import 'package:lahg_server/lahg_server.dart';

import 'provider.dart';

/// Signs people in and out.
///
/// Needs sessions: `SessionPlugin` from `lahg_session`, or
/// `lahg.useSessions`.
class Auth {
  Auth(
    Iterable<AuthProvider> providers, {
    int maxAttempts = 10,
    Duration attemptWindow = const Duration(minutes: 15),
  }) : this.later(
         () => providers,
         maxAttempts: maxAttempts,
         attemptWindow: attemptWindow,
       );

  /// Makes the providers when they are first needed.
  Auth.later(
    this._make, {
    this.maxAttempts = 10,
    this.attemptWindow = const Duration(minutes: 15),
  });

  final Iterable<AuthProvider> Function() _make;

  /// The first one is used when a request does not name any.
  ///
  /// Throws an [ArgumentError] when there is none, or two of one id.
  late final List<AuthProvider> providers = _checked(_make());

  static List<AuthProvider> _checked(Iterable<AuthProvider> providers) {
    final all = List<AuthProvider>.unmodifiable(providers);
    if (all.isEmpty) throw ArgumentError('at least one provider is needed');
    final ids = <String>{};
    for (final provider in all) {
      if (!ids.add(provider.id)) {
        throw ArgumentError('two providers are called "${provider.id}"');
      }
    }
    return all;
  }

  /// Attempts per address and account within [attemptWindow]; further ones
  /// answer `429 too_many_attempts`. Signing in starts the count again.
  ///
  /// Behind a proxy everybody has the proxy's address, so that then somebody
  /// can lock another one out for that time. Counts are kept in this process.
  final int maxAttempts;
  final Duration attemptWindow;

  late final RateLimiter _attempts = RateLimiter(
    max: maxAttempts,
    window: attemptWindow,
  );

  /// Checks [credentials] and signs their owner in under a new session
  /// identifier.
  ///
  /// [fromText] accepts what a form can send. Throws an [ApiException]:
  /// `422 validation_error`, `401 invalid_credentials`,
  /// `429 too_many_attempts`, `400 unknown_provider`, or what the provider
  /// has to say.
  Future<Principal> login(
    LahgContext context,
    Object? credentials, {
    String? provider,
    bool fromText = false,
  }) async {
    final chosen = provider == null
        ? providers.first
        : providers.where((p) => p.id == provider).firstOrNull ??
              (throw ApiException(
                status: HttpStatus.badRequest,
                code: 'unknown_provider',
                message: 'There is no such way to sign in',
              ));
    final checked = await chosen.credentials.validateAsync(
      credentials,
      fromText: fromText,
    );
    if (!checked.isValid) throw ApiException.validation(checked.errors);

    // Counted before the check, so parallel guesses cannot outrun the limit.
    final account = chosen.accountOf(checked.value);
    final key = '${chosen.id} ${addressOf(context)} $account';
    if (account != null && _attempts.hit(key) != null) {
      throw ApiException(
        status: HttpStatus.tooManyRequests,
        code: 'too_many_attempts',
        message: 'Too many login attempts, try again later',
      );
    }
    final principal = await chosen.verify(context, checked.value);
    if (principal == null) {
      throw ApiException(
        status: HttpStatus.unauthorized,
        code: 'invalid_credentials',
        message: 'The credentials are wrong',
      );
    }
    if (account != null) _attempts.reset(key);
    await context.session.signIn(principal);
    return principal;
  }

  /// Ends the session, on the server and in the browser.
  Future<void> logout(LahgContext context) => context.session.signOut();
}
