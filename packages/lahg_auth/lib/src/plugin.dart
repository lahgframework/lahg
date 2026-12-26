import 'dart:io';

import 'package:lahg_server/lahg_server.dart';

import 'auth.dart';
import 'guard.dart';
import 'provider.dart';

/// Sign-in for an application: the routes a login form posts to, and guards
/// for pages.
///
/// ```dart
/// plugins
///   ..register(SessionPlugin(...))
///   ..register(
///     AuthPlugin(
///       providers: (app) => [PasswordProvider(app.read<AuthService>())],
///     ),
///     config: {'protect': ['/account', '/account/*']},
///   );
/// ```
///
/// | setting | default | |
/// |---|---|---|
/// | `loginPage` | `/login` | page with the form, which is yours |
/// | `home` | `/` | where to go afterwards |
/// | `loginPath` | `/login` | takes the form (`POST`) |
/// | `logoutPath` | `/logout` | signs out (`POST`) |
/// | `protect` | none | paths for signed-in visitors |
///
/// A form that fails leads back to `loginPage` with the reason as
/// `?problem=`: `validation_error`, `invalid_credentials`,
/// `too_many_attempts`, or the code of what the provider threw. Requests with
/// a JSON body get JSON.
///
/// Requires `SessionPlugin` from `lahg_session`. Handlers get the [Auth] with
/// `context.read<Auth>()`.
class AuthPlugin extends LahgPlugin with ServerPlugin {
  AuthPlugin({required this.providers});

  /// Makes the providers, once every service of the application is there.
  final Iterable<AuthProvider> Function(Lahg app) providers;

  static const String id = 'lahg.auth';

  @override
  PluginInfo get info => const PluginInfo(
    id: id,
    version: '0.1.0',
    description: 'Signs people in and out, and guards pages.',
    requires: {'lahg.session': '0.1.0'},
  );

  @override
  PluginConfigSchema get configSchema => const PluginConfigSchema({
    'loginPage': PluginSetting.string(defaultValue: '/login'),
    'home': PluginSetting.string(defaultValue: '/'),
    'loginPath': PluginSetting.string(defaultValue: '/login'),
    'logoutPath': PluginSetting.string(defaultValue: '/logout'),
    'protect': PluginSetting.strings(
      defaultValue: [],
      description: 'Paths for signed-in visitors: /account, /account/*',
    ),
  });

  Auth? _auth;
  Lahg? _app;

  @override
  void initialize(PluginContext context) {
    for (final name in ['loginPage', 'home', 'loginPath', 'logoutPath']) {
      final path = config.string(name);
      if (!path.startsWith('/') || !isLocalRedirect(path)) {
        throw ConfigurationError('"$name" must be a path on this site');
      }
    }
    final protect = config.strings('protect');
    for (final path in protect) {
      if (!path.startsWith('/')) {
        throw ConfigurationError(
          '"protect" takes paths starting with "/", got "$path"',
        );
      }
    }
    for (final name in ['loginPage', 'loginPath']) {
      if (matchesPath(config.string(name), protect)) {
        throw ConfigurationError(
          '"protect" covers "$name", so nobody could sign in',
        );
      }
    }
  }

  @override
  void install(ServerExtensions server) {
    final guarded = config.strings('protect');
    final guard = requireSignIn(loginPage: config.string('loginPage'));
    server
      ..provide<Auth>((app) => _auth = Auth.later(() => providers(app)))
      ..route(
        config.string('loginPath'),
        methods: {'POST'},
        handler: (request, _) => _login(request.context),
      )
      ..route(
        config.string('logoutPath'),
        methods: {'POST'},
        handler: (request, _) async {
          await _auth!.logout(request.context);
          return _isForm(request.context)
              ? _seeOther(config.string('home'))
              : const EmptyResult();
        },
      );
    if (guarded.isEmpty) return;
    final paths = [for (final path in guarded) path.toLowerCase()];
    server.use((request, next) {
      final path = request.context.path;
      // The same page may answer under several addresses, see pageAddressOf.
      final isGuarded = [
        path,
        ?_app!.pageAddressOf(path),
      ].any((path) => matchesPath(_plain(path), paths));
      return isGuarded ? guard(request, next) : next();
    });
  }

  /// In lower case, because files may be found in any, and without the slash
  /// at the end, which makes no difference to routing.
  static String _plain(String path) =>
      (path.length > 1 && path.endsWith('/')
              ? path.substring(0, path.length - 1)
              : path)
          .toLowerCase();

  /// Providers that do not work out keep the server from starting.
  @override
  void onStart(Lahg app) {
    _app = app;
    _auth!.providers;
  }

  @override
  void dispose() {
    _auth = null;
    _app = null;
  }

  Future<RouteResult> _login(LahgContext context) async {
    if (!_isForm(context)) {
      final body = await context.json();
      final fields = body is Map ? {...body} : const <Object?, Object?>{};
      final provider = fields.remove('provider');
      final principal = await _auth!.login(
        context,
        fields,
        provider: provider == null ? null : '$provider',
      );
      return JsonResult({'id': principal.id});
    }
    final fields = {...await context.form()}..remove(csrfField);
    final next = fields.remove('next');
    final provider = fields.remove('provider');
    try {
      await _auth!.login(context, fields, provider: provider, fromText: true);
      return _seeOther(safeNext(next, fallback: config.string('home')));
    } on ApiException catch (error) {
      if (error.status >= 500 && error.code != 'busy') rethrow;
      return _seeOther(
        Uri(
          path: config.string('loginPage'),
          queryParameters: {
            'problem': error.code,
            if (next != null && safeNext(next) == next) 'next': next,
          },
        ).toString(),
      );
    }
  }

  static bool _isForm(LahgContext context) =>
      context.contentType?.mimeType != 'application/json';

  static RouteResult _seeOther(String path) =>
      RedirectResult(path, status: HttpStatus.seeOther);
}
