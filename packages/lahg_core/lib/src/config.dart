/// Typed configuration system.
///
/// Precedence (highest first):
///
/// 1. explicit runtime configuration,
/// 2. environment variables,
/// 3. framework defaults.
///
/// Configuration objects are immutable value types: they are constructed
/// once (via [fromEnv] or a plain constructor), validated eagerly, and
/// never mutated globally.
library;

import 'errors.dart';

/// Base class for every typed configuration domain.
///
/// Subclasses define fields, call [validate] in their constructor, and
/// document their environment variable prefix.
abstract class FrameworkConfig {
  const FrameworkConfig();

  /// Throws [ConfigurationError] when a value is out of range or
  /// inconsistent. Called from subclass constructors.
  void validate() {}

  /// Reads `PREFIX_KEY` from [env], returning [fallback] when unset.
  ///
  /// [env] defaults to [Map.from] of `Platform.environment` only when a
  /// subclass opts in — the base class never touches the platform, so
  /// tests stay deterministic.
  static String? readEnv(
    Map<String, String> env,
    String key, {
    String? fallback,
  }) {
    final value = env[key];
    if (value == null || value.isEmpty) return fallback;
    return value;
  }

  /// Parses an integer env value or throws [ConfigurationError].
  static int readInt(
    Map<String, String> env,
    String key, {
    required int fallback,
    int? min,
    int? max,
  }) {
    final raw = env[key];
    if (raw == null || raw.isEmpty) return fallback;
    final value = int.tryParse(raw);
    if (value == null) {
      throw ConfigurationError(
        '$key must be an integer, got "$raw"',
        code: 'LAHG_CORE1101',
      );
    }
    if (min != null && value < min) {
      throw ConfigurationError(
        '$key must be >= $min, got $value',
        code: 'LAHG_CORE1102',
      );
    }
    if (max != null && value > max) {
      throw ConfigurationError(
        '$key must be <= $max, got $value',
        code: 'LAHG_CORE1103',
      );
    }
    return value;
  }

  /// Parses a boolean env value (`true`/`1`/`yes` vs `false`/`0`/`no`).
  static bool readBool(
    Map<String, String> env,
    String key, {
    required bool fallback,
  }) {
    final raw = env[key];
    if (raw == null || raw.isEmpty) return fallback;
    final normalized = raw.toLowerCase();
    if (const {'true', '1', 'yes'}.contains(normalized)) return true;
    if (const {'false', '0', 'no'}.contains(normalized)) return false;
    throw ConfigurationError(
      '$key must be a boolean (true/false), got "$raw"',
      code: 'LAHG_CORE1104',
    );
  }
}

/// Application-level configuration.
class ApplicationConfig extends FrameworkConfig {
  const ApplicationConfig({
    this.name = 'lahg-app',
    this.environment = 'production',
    this.debug = false,
  });

  /// Application name (used in logs and error reports).
  final String name;

  /// `'development'`, `'test'` or `'production'`.
  final String environment;

  /// Enables verbose diagnostics. Must stay `false` in production.
  final bool debug;

  /// Builds config from environment variables with defaults.
  ///
  /// Recognised keys: `LAHG_APP_NAME`, `LAHG_ENV`, `LAHG_DEBUG`.
  factory ApplicationConfig.fromEnv([Map<String, String>? env]) {
    final e = env ?? const <String, String>{};
    return ApplicationConfig(
      name: FrameworkConfig.readEnv(e, 'LAHG_APP_NAME', fallback: 'lahg-app')!,
      environment: FrameworkConfig.readEnv(
        e,
        'LAHG_ENV',
        fallback: 'production',
      )!,
      debug: FrameworkConfig.readBool(e, 'LAHG_DEBUG', fallback: false),
    );
  }

  @override
  void validate() {
    const environments = {'development', 'test', 'production'};
    if (!environments.contains(environment)) {
      throw ConfigurationError(
        'environment must be one of $environments, got "$environment"',
        code: 'LAHG_CORE1110',
      );
    }
    if (debug && environment == 'production') {
      throw ConfigurationError(
        'debug cannot be enabled in production',
        code: 'LAHG_CORE1111',
      );
    }
    if (name.trim().isEmpty) {
      throw ConfigurationError('name must not be empty', code: 'LAHG_CORE1112');
    }
  }

  /// Copy with overrides, then re-validated.
  ApplicationConfig copyWith({String? name, String? environment, bool? debug}) {
    final next = ApplicationConfig(
      name: name ?? this.name,
      environment: environment ?? this.environment,
      debug: debug ?? this.debug,
    );
    next.validate();
    return next;
  }
}

/// Compiler configuration.
class CompilerConfig extends FrameworkConfig {
  const CompilerConfig({
    this.cacheModules = true,
    this.warningsAsErrors = false,
    this.optimize = true,
  });

  /// Whether parsed modules are cached between renders.
  final bool cacheModules;

  /// Treat compiler warnings as errors (strict CI mode).
  final bool warningsAsErrors;

  /// Whether modules are simplified before they run: constant expressions,
  /// code that is never reached and markup that never changes are worked out
  /// once. The output is the same either way.
  final bool optimize;

  /// Recognised keys: `LAHG_COMPILER_CACHE`, `LAHG_COMPILER_STRICT`,
  /// `LAHG_COMPILER_OPTIMIZE`.
  factory CompilerConfig.fromEnv([Map<String, String>? env]) {
    final e = env ?? const <String, String>{};
    return CompilerConfig(
      cacheModules: FrameworkConfig.readBool(
        e,
        'LAHG_COMPILER_CACHE',
        fallback: true,
      ),
      warningsAsErrors: FrameworkConfig.readBool(
        e,
        'LAHG_COMPILER_STRICT',
        fallback: false,
      ),
      optimize: FrameworkConfig.readBool(
        e,
        'LAHG_COMPILER_OPTIMIZE',
        fallback: true,
      ),
    );
  }

  @override
  void validate() {
    // Booleans only — nothing to range-check. Hook kept for subclassing
    // and future options so validation always runs.
  }
}

/// Rendering configuration.
class RenderConfig extends FrameworkConfig {
  const RenderConfig({this.clientRuntime = true, this.islands = true});

  /// Whether interactive documents receive the client runtime script.
  final bool clientRuntime;

  /// Whether island state is serialised into markup.
  final bool islands;

  factory RenderConfig.fromEnv([Map<String, String>? env]) {
    final e = env ?? const <String, String>{};
    return RenderConfig(
      clientRuntime: FrameworkConfig.readBool(
        e,
        'LAHG_RENDER_RUNTIME',
        fallback: true,
      ),
      islands: FrameworkConfig.readBool(
        e,
        'LAHG_RENDER_ISLANDS',
        fallback: true,
      ),
    );
  }

  @override
  void validate() {}
}

/// How the server writes its log.
enum LogFormat {
  /// Lines for people, on standard error.
  text,

  /// One JSON object per line, on standard output, one of them for each
  /// request.
  json,
}

/// How serious a log entry is. Entries below the configured level are not
/// written.
enum LogLevel { debug, info, warning, error, off }

/// HTTP server configuration.
class ServerConfig extends FrameworkConfig {
  const ServerConfig({
    this.host = '127.0.0.1',
    this.port = 8080,
    this.exposeErrors = false,
    this.serveStatic = true,
    this.compression = true,
    this.etags = true,
    this.logFormat = LogFormat.text,
    this.logLevel = LogLevel.info,
    this.healthChecks = false,
    this.maxConcurrentRequests = 10000,
    this.bodyTimeout = const Duration(seconds: 30),
    this.responseTimeout = Duration.zero,
    this.idleTimeout = Duration.zero,
    this.shutdownTimeout = const Duration(seconds: 10),
    this.drainDelay = Duration.zero,
  });

  /// Bind address.
  final String host;

  /// TCP port (1–65535).
  final int port;

  /// Whether error responses include the failure detail.
  final bool exposeErrors;

  /// Whether non-HTML assets are served.
  final bool serveStatic;

  /// Whether text is sent compressed to clients that accept gzip.
  final bool compression;

  /// Whether pages and other complete answers carry an `ETag`, so a client
  /// that already has the same content gets a `304`. Static files always do.
  final bool etags;

  final LogFormat logFormat;
  final LogLevel logLevel;

  /// Whether `/health/live` and `/health/ready` are answered.
  final bool healthChecks;

  /// Requests answered at the same time; further ones get a `503` at once
  /// instead of waiting in line. `0` for no limit.
  final int maxConcurrentRequests;

  /// How long a request body may pause before the request is given up.
  /// [Duration.zero] waits forever, here and below.
  final Duration bodyTimeout;

  /// How long answering one request may take, sending included. Leave it at
  /// zero for an application with endless responses.
  final Duration responseTimeout;

  /// How long an idle keep-alive connection stays open; zero for the default
  /// of `HttpServer`, two minutes.
  final Duration idleTimeout;

  /// How long a stopping server waits for running requests.
  final Duration shutdownTimeout;

  /// How long a stopping server goes on accepting requests while
  /// `/health/ready` already says it is not ready, which gives a load
  /// balancer time to look elsewhere.
  final Duration drainDelay;

  /// Recognised keys: `LAHG_HOST`, `LAHG_PORT`, `LAHG_EXPOSE_ERRORS`,
  /// `LAHG_SERVE_STATIC`, `LAHG_COMPRESSION`, `LAHG_ETAG`, `LAHG_LOG_FORMAT`,
  /// `LAHG_LOG_LEVEL`, `LAHG_HEALTH_CHECKS`, `LAHG_MAX_REQUESTS`, and in
  /// seconds `LAHG_BODY_TIMEOUT`, `LAHG_RESPONSE_TIMEOUT`,
  /// `LAHG_IDLE_TIMEOUT`, `LAHG_SHUTDOWN_TIMEOUT`, `LAHG_DRAIN_DELAY`.
  ///
  /// A key that is not set takes its value from [defaults].
  factory ServerConfig.fromEnv([
    Map<String, String>? env,
    ServerConfig defaults = const ServerConfig(),
  ]) {
    final e = env ?? const <String, String>{};
    T oneOf<T extends Enum>(String key, List<T> values, T fallback) {
      final name = FrameworkConfig.readEnv(e, key)?.toLowerCase();
      if (name == null) return fallback;
      return values.asNameMap()[name] ??
          (throw ConfigurationError(
            '$key must be one of ${values.map((v) => v.name).join(', ')}, '
            'got "$name"',
            code: 'LAHG_CORE1122',
          ));
    }

    Duration seconds(String key, Duration fallback) =>
        FrameworkConfig.readEnv(e, key) == null
        ? fallback
        : Duration(
            seconds: FrameworkConfig.readInt(e, key, fallback: 0, min: 0),
          );

    return ServerConfig(
      compression: FrameworkConfig.readBool(
        e,
        'LAHG_COMPRESSION',
        fallback: defaults.compression,
      ),
      etags: FrameworkConfig.readBool(e, 'LAHG_ETAG', fallback: defaults.etags),
      logFormat: oneOf('LAHG_LOG_FORMAT', LogFormat.values, defaults.logFormat),
      logLevel: oneOf('LAHG_LOG_LEVEL', LogLevel.values, defaults.logLevel),
      healthChecks: FrameworkConfig.readBool(
        e,
        'LAHG_HEALTH_CHECKS',
        fallback: defaults.healthChecks,
      ),
      maxConcurrentRequests: FrameworkConfig.readInt(
        e,
        'LAHG_MAX_REQUESTS',
        fallback: defaults.maxConcurrentRequests,
        min: 0,
      ),
      bodyTimeout: seconds('LAHG_BODY_TIMEOUT', defaults.bodyTimeout),
      responseTimeout: seconds(
        'LAHG_RESPONSE_TIMEOUT',
        defaults.responseTimeout,
      ),
      idleTimeout: seconds('LAHG_IDLE_TIMEOUT', defaults.idleTimeout),
      shutdownTimeout: seconds(
        'LAHG_SHUTDOWN_TIMEOUT',
        defaults.shutdownTimeout,
      ),
      drainDelay: seconds('LAHG_DRAIN_DELAY', defaults.drainDelay),
      host: FrameworkConfig.readEnv(e, 'LAHG_HOST', fallback: defaults.host)!,
      port: FrameworkConfig.readInt(
        e,
        'LAHG_PORT',
        fallback: defaults.port,
        min: 0,
        max: 65535,
      ),
      exposeErrors: FrameworkConfig.readBool(
        e,
        'LAHG_EXPOSE_ERRORS',
        fallback: defaults.exposeErrors,
      ),
      serveStatic: FrameworkConfig.readBool(
        e,
        'LAHG_SERVE_STATIC',
        fallback: defaults.serveStatic,
      ),
    );
  }

  @override
  void validate() {
    // 0 is allowed: it asks the OS for an ephemeral port (tests, `:0`).
    if (port < 0 || port > 65535) {
      throw ConfigurationError(
        'port must be between 0 and 65535, got $port',
        code: 'LAHG_CORE1120',
      );
    }
    if (host.trim().isEmpty) {
      throw ConfigurationError('host must not be empty', code: 'LAHG_CORE1121');
    }
    if (maxConcurrentRequests < 0) {
      throw ConfigurationError(
        'maxConcurrentRequests must not be negative, '
        'got $maxConcurrentRequests',
        code: 'LAHG_CORE1123',
      );
    }
    for (final (name, value) in [
      ('bodyTimeout', bodyTimeout),
      ('responseTimeout', responseTimeout),
      ('idleTimeout', idleTimeout),
      ('shutdownTimeout', shutdownTimeout),
      ('drainDelay', drainDelay),
    ]) {
      if (value.isNegative) {
        throw ConfigurationError(
          '$name must not be negative, got $value',
          code: 'LAHG_CORE1124',
        );
      }
    }
  }

  /// Copy with overrides, then re-validated.
  ServerConfig copyWith({
    String? host,
    int? port,
    bool? exposeErrors,
    bool? serveStatic,
    bool? compression,
    bool? etags,
    LogFormat? logFormat,
    LogLevel? logLevel,
    bool? healthChecks,
    int? maxConcurrentRequests,
    Duration? bodyTimeout,
    Duration? responseTimeout,
    Duration? idleTimeout,
    Duration? shutdownTimeout,
    Duration? drainDelay,
  }) {
    final next = ServerConfig(
      compression: compression ?? this.compression,
      etags: etags ?? this.etags,
      logFormat: logFormat ?? this.logFormat,
      logLevel: logLevel ?? this.logLevel,
      healthChecks: healthChecks ?? this.healthChecks,
      maxConcurrentRequests:
          maxConcurrentRequests ?? this.maxConcurrentRequests,
      bodyTimeout: bodyTimeout ?? this.bodyTimeout,
      responseTimeout: responseTimeout ?? this.responseTimeout,
      idleTimeout: idleTimeout ?? this.idleTimeout,
      shutdownTimeout: shutdownTimeout ?? this.shutdownTimeout,
      drainDelay: drainDelay ?? this.drainDelay,
      host: host ?? this.host,
      port: port ?? this.port,
      exposeErrors: exposeErrors ?? this.exposeErrors,
      serveStatic: serveStatic ?? this.serveStatic,
    );
    next.validate();
    return next;
  }
}

/// Development tooling configuration.
class DevConfig extends FrameworkConfig {
  const DevConfig({this.watch = false, this.openBrowser = false});

  /// Watch source files and recompile on change.
  final bool watch;

  /// Open the default browser after start.
  final bool openBrowser;

  factory DevConfig.fromEnv([Map<String, String>? env]) {
    final e = env ?? const <String, String>{};
    return DevConfig(
      watch: FrameworkConfig.readBool(e, 'LAHG_WATCH', fallback: false),
      openBrowser: FrameworkConfig.readBool(
        e,
        'LAHG_OPEN_BROWSER',
        fallback: false,
      ),
    );
  }

  @override
  void validate() {
    if (watch && openBrowser == false) return;
  }
}

/// Aggregate of every configuration domain, validated as a unit.
class FrameworkConfiguration {
  const FrameworkConfiguration({
    this.application = const ApplicationConfig(),
    this.compiler = const CompilerConfig(),
    this.render = const RenderConfig(),
    this.server = const ServerConfig(),
    this.dev = const DevConfig(),
  });

  final ApplicationConfig application;
  final CompilerConfig compiler;
  final RenderConfig render;
  final ServerConfig server;
  final DevConfig dev;

  /// Validates every domain; throws the first [ConfigurationError].
  void validate() {
    application.validate();
    compiler.validate();
    render.validate();
    server.validate();
    dev.validate();
  }

  /// Builds the full configuration from environment variables.
  factory FrameworkConfiguration.fromEnv([Map<String, String>? env]) {
    final config = FrameworkConfiguration(
      application: ApplicationConfig.fromEnv(env),
      compiler: CompilerConfig.fromEnv(env),
      render: RenderConfig.fromEnv(env),
      server: ServerConfig.fromEnv(env),
      dev: DevConfig.fromEnv(env),
    );
    config.validate();
    return config;
  }

  /// Copy with per-domain overrides, re-validated as a unit.
  FrameworkConfiguration copyWith({
    ApplicationConfig? application,
    CompilerConfig? compiler,
    RenderConfig? render,
    ServerConfig? server,
    DevConfig? dev,
  }) {
    final next = FrameworkConfiguration(
      application: application ?? this.application,
      compiler: compiler ?? this.compiler,
      render: render ?? this.render,
      server: server ?? this.server,
      dev: dev ?? this.dev,
    );
    next.validate();
    return next;
  }
}
