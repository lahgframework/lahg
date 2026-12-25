import 'dart:io';

import 'package:postgres/postgres.dart' show SslMode;

export 'package:postgres/postgres.dart' show SslMode;

/// How to reach a PostgreSQL server.
class PostgresConfig {
  PostgresConfig({
    required this.host,
    this.port = 5432,
    required this.database,
    this.username,
    this.password,
    SslMode? sslMode,
    this.maxConnections = 10,
    this.connectTimeout = const Duration(seconds: 10),
    this.queryTimeout = const Duration(seconds: 30),
  }) : sslMode = sslMode ?? _defaultSslMode(host) {
    if (host.isEmpty) throw ArgumentError.value(host, 'host', 'is empty');
    if (database.isEmpty) {
      throw ArgumentError.value(database, 'database', 'is empty');
    }
    RangeError.checkValueInInterval(port, 1, 65535, 'port');
    RangeError.checkValueInInterval(maxConnections, 1, 1000, 'maxConnections');
  }

  /// Reads `postgres://user:password@host:5432/database?sslmode=require`.
  ///
  /// Options: `sslmode` (`disable`, `require`, `verify-full`) and
  /// `max_connections`. Errors never repeat the URL, which holds a password.
  factory PostgresConfig.fromUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || !const {'postgres', 'postgresql'}.contains(uri.scheme)) {
      throw const FormatException('expected a postgres:// URL');
    }
    final colon = uri.userInfo.indexOf(':');
    final user = colon < 0 ? uri.userInfo : uri.userInfo.substring(0, colon);
    final options = uri.queryParameters;
    return PostgresConfig(
      host: uri.host,
      port: uri.hasPort ? uri.port : 5432,
      database: uri.pathSegments.firstOrNull ?? '',
      username: user.isEmpty ? null : Uri.decodeComponent(user),
      password: colon < 0
          ? null
          : Uri.decodeComponent(uri.userInfo.substring(colon + 1)),
      sslMode: _sslMode(options['sslmode']),
      maxConnections: _int(options['max_connections'], 'max_connections') ?? 10,
    );
  }

  /// Reads `DATABASE_URL`, or else the standard `PGHOST`, `PGPORT`,
  /// `PGDATABASE`, `PGUSER`, `PGPASSWORD` and `PGSSLMODE`.
  factory PostgresConfig.fromEnv([Map<String, String>? environment]) {
    final env = environment ?? Platform.environment;
    final url = env['DATABASE_URL'];
    if (url != null && url.isNotEmpty) return PostgresConfig.fromUrl(url);
    final database = env['PGDATABASE'];
    if (database == null) {
      throw const FormatException('set DATABASE_URL, or PGHOST and PGDATABASE');
    }
    return PostgresConfig(
      host: env['PGHOST'] ?? 'localhost',
      port: _int(env['PGPORT'], 'PGPORT') ?? 5432,
      database: database,
      username: env['PGUSER'],
      password: env['PGPASSWORD'],
      sslMode: _sslMode(env['PGSSLMODE']),
    );
  }

  final String host;
  final int port;
  final String database;
  final String? username;
  final String? password;

  /// TLS towards the server. By default the certificate is verified, except
  /// on this machine, where the connection is not encrypted.
  final SslMode sslMode;

  /// Size of the pool: how many statements or transactions run at once.
  /// Further ones wait.
  final int maxConnections;

  final Duration connectTimeout;
  final Duration queryTimeout;

  static SslMode _defaultSslMode(String host) =>
      const {'localhost', '127.0.0.1', '::1'}.contains(host)
      ? SslMode.disable
      : SslMode.verifyFull;

  static SslMode? _sslMode(String? value) => switch (value) {
    null || '' => null,
    'disable' => SslMode.disable,
    'require' => SslMode.require,
    'verify-full' => SslMode.verifyFull,
    _ => throw FormatException(
      'sslmode "$value" is not supported (disable, require, verify-full)',
    ),
  };

  static int? _int(String? value, String name) {
    if (value == null || value.isEmpty) return null;
    return int.tryParse(value) ??
        (throw FormatException('$name must be a number'));
  }

  /// Without the password, so it can be logged.
  @override
  String toString() => 'postgres://$host:$port/$database';
}
