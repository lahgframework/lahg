import 'package:lahg_core/lahg_core.dart';

/// Which database to use, and how patient to be with it.
class DatabaseConfig extends FrameworkConfig {
  /// Throws a [ConfigurationError], which never repeats [url], when something
  /// is not valid.
  DatabaseConfig(
    String url, {
    this.connectAttempts = 5,
    this.retryDelay = const Duration(milliseconds: 500),
  }) : url = ServerOnly(url) {
    validate();
  }

  /// Reads `DATABASE_URL`, [fallback] when it is not set, and
  /// `DATABASE_CONNECT_ATTEMPTS`.
  factory DatabaseConfig.fromEnv(
    Map<String, String> environment, {
    String? fallback,
  }) {
    final url = FrameworkConfig.readEnv(
      environment,
      'DATABASE_URL',
      fallback: fallback,
    );
    if (url == null) {
      throw const ConfigurationError(
        'DATABASE_URL is not set',
        code: 'LAHG_DB1002',
      );
    }
    return DatabaseConfig(
      url,
      connectAttempts: FrameworkConfig.readInt(
        environment,
        'DATABASE_CONNECT_ATTEMPTS',
        fallback: 5,
        min: 1,
        max: 100,
      ),
    );
  }

  /// `sqlite:data/app.db`, `sqlite::memory:`, or an address of a registered
  /// driver such as `postgres://user:password@host/name`.
  final ServerOnly<String> url;

  /// How often to try before giving up, at least once.
  final int connectAttempts;

  /// How long to wait after the first failure; twice as long after each
  /// further one, up to ten seconds.
  final Duration retryDelay;

  /// `sqlite`, `postgres`, ...
  String get scheme => Uri.parse(url.value).scheme;

  @override
  void validate() {
    final uri = Uri.tryParse(url.value);
    if (uri == null || !uri.hasScheme) {
      throw const ConfigurationError(
        'the database URL must start with a driver, like sqlite:data/app.db',
        code: 'LAHG_DB1002',
      );
    }
    if (connectAttempts < 1) {
      throw ConfigurationError(
        'connectAttempts must be at least 1, got $connectAttempts',
        code: 'LAHG_DB1002',
      );
    }
    if (retryDelay.isNegative) {
      throw ConfigurationError(
        'retryDelay must not be negative, got $retryDelay',
        code: 'LAHG_DB1002',
      );
    }
  }

  /// Without the address, which may hold a password.
  @override
  String toString() => 'DatabaseConfig($scheme)';
}
