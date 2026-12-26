import 'dart:async';
import 'dart:io';

import 'package:lahg_server/lahg_server.dart';

/// Gives every request a `context.session`.
///
/// ```dart
/// plugins.register(
///   SessionPlugin(store: (app) => DatabaseSessionStore(app.read<Database>())),
///   config: {'idleMinutes': 60},
/// );
/// ```
///
/// | setting | environment | default |
/// |---|---|---|
/// | `lifetimeHours` | `SESSION_LIFETIME_HOURS` | 168, a week |
/// | `idleMinutes` | `SESSION_IDLE_MINUTES` | 1440, a day |
/// | `secure` | `SESSION_SECURE` | `true` |
/// | `sameSite` | | `lax` (`strict`, `none`) |
/// | `cookieName` | | `__Host-lahg`, `lahg_session` if not secure |
/// | `trustedOrigins` | | none |
/// | `csrfExempt` | | none |
///
/// It installs the same middleware as `lahg.useSessions`, before the
/// application's own; use one or the other.
class SessionPlugin extends LahgPlugin with ServerPlugin {
  SessionPlugin({this.store, this.loadPrincipal});

  /// Makes the store, once every service of the application is there. Without
  /// it sessions live in memory: gone with every restart, and not shared
  /// between instances.
  final SessionStore Function(Lahg app)? store;

  /// See [SessionManager.loadPrincipal].
  final FutureOr<Principal?> Function(Lahg app, String principalId)?
  loadPrincipal;

  static const String id = 'lahg.session';

  @override
  PluginInfo get info => const PluginInfo(
    id: id,
    version: '0.1.0',
    description: 'Browser sessions with CSRF protection.',
  );

  @override
  PluginConfigSchema get configSchema => const PluginConfigSchema({
    'lifetimeHours': PluginSetting.integer(
      defaultValue: 7 * 24,
      min: 1,
      max: 365 * 24,
      env: 'SESSION_LIFETIME_HOURS',
      description: 'Longest life of a session, however active.',
    ),
    'idleMinutes': PluginSetting.integer(
      defaultValue: 24 * 60,
      min: 1,
      max: 365 * 24 * 60,
      env: 'SESSION_IDLE_MINUTES',
      description: 'How long a session lives without a request.',
    ),
    'secure': PluginSetting.boolean(
      defaultValue: true,
      env: 'SESSION_SECURE',
      description: 'Whether the cookie travels over HTTPS only.',
    ),
    'sameSite': PluginSetting.string(
      defaultValue: 'lax',
      allowed: {'lax', 'strict', 'none'},
    ),
    'cookieName': PluginSetting.string(),
    'trustedOrigins': PluginSetting.strings(
      defaultValue: [],
      description: 'Other origins that may send state-changing requests.',
    ),
    'csrfExempt': PluginSetting.strings(
      defaultValue: [],
      description: 'Paths without session and CSRF protection, as /hooks/*.',
    ),
  });

  SessionManager? _manager;

  @override
  void initialize(PluginContext context) {
    final secure = config.boolean('secure');
    if (!secure && context.isProduction) {
      throw const ConfigurationError(
        '"secure" must stay on in production: anyone on the way could read '
        'the cookie',
      );
    }
    if (!secure && config.string('sameSite') == 'none') {
      throw const ConfigurationError('"sameSite": none needs "secure"');
    }
    if (config.has('cookieName') &&
        !_cookieName.hasMatch(config.string('cookieName'))) {
      throw const ConfigurationError('"cookieName" is not a valid cookie name');
    }
    if (!secure &&
        config.has('cookieName') &&
        config.string('cookieName').startsWith('__')) {
      throw const ConfigurationError(
        '"cookieName" starts with "__", which needs "secure"',
      );
    }
    for (final origin in config.strings('trustedOrigins')) {
      final uri = Uri.tryParse(origin);
      if (uri == null ||
          !(uri.isScheme('https') || uri.isScheme('http')) ||
          uri.host.isEmpty ||
          uri.host.contains('*') ||
          origin != '${uri.scheme}://${uri.authority}') {
        throw ConfigurationError(
          '"trustedOrigins" takes origins like https://admin.example.com, '
          'got "$origin"',
        );
      }
    }
    for (final path in config.strings('csrfExempt')) {
      if (!path.startsWith('/')) {
        throw ConfigurationError(
          '"csrfExempt" takes paths starting with "/", got "$path"',
        );
      }
    }
    if (store == null && context.isProduction) {
      context.log(
        'sessions are kept in memory: a restart signs everybody out, and '
        'several instances do not share them',
      );
    }
  }

  static final RegExp _cookieName = RegExp(r"^[\w!#$%&'*+.^`|~-]+$");

  @override
  void install(ServerExtensions server) {
    LahgMiddleware? middleware;
    server
      ..use(
        (request, next) => (middleware ??= _ready.middleware)(request, next),
      )
      ..provide<Sessions>((_) => Sessions._(this));
  }

  @override
  void onStart(Lahg app) {
    final loadPrincipal = this.loadPrincipal;
    _manager = SessionManager(
      store: store?.call(app) ?? MemorySessionStore(),
      cookieName: config.has('cookieName') ? config.string('cookieName') : null,
      secure: config.boolean('secure'),
      sameSite: switch (config.string('sameSite')) {
        'strict' => SameSite.strict,
        'none' => SameSite.none,
        _ => SameSite.lax,
      },
      lifetime: Duration(hours: config.integer('lifetimeHours')),
      idleTimeout: Duration(minutes: config.integer('idleMinutes')),
      loadPrincipal: loadPrincipal == null
          ? null
          : (id) => loadPrincipal(app, id),
      csrf: CsrfProtection(
        trustedOrigins: config.strings('trustedOrigins'),
        exempt: config.strings('csrfExempt'),
      ),
    );
  }

  @override
  void dispose() => _manager = null;

  SessionManager get _ready =>
      _manager ?? (throw StateError('the server has not started yet'));
}

/// All sessions, whoever they belong to: `context.read<Sessions>()`.
///
/// The one of the current request is `context.session`.
class Sessions {
  Sessions._(this._plugin);

  final SessionPlugin _plugin;

  /// Signs a user out everywhere: after a password change, or to lock an
  /// account.
  Future<void> endAllOf(String principalId) =>
      _plugin._ready.store.deleteForPrincipal(principalId);
}
