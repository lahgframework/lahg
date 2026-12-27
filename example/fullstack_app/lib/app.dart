import 'dart:async';
import 'dart:io';

import 'package:lahg_database/lahg_database.dart';
import 'package:lahg_server/lahg_server.dart';

import 'notes.dart';

/// Builds the application; `start()` on the result opens the database, brings
/// its schema up to date and listens.
LahgServer createApp({
  required String root,
  required FutureOr<Database> Function() openDatabase,
  required ServerOnly<String> secret,
  String? clientRuntime,
  int port = 8080,
}) {
  late final Lahg lahg;
  final server = LahgServer(
    root: root,
    port: port,
    views: 'views',
    publicDir: 'public',
    clientRuntime: clientRuntime,
    data: (page, params, query) => _pageData(lahg, query),
    routes: (app) {
      lahg = app
        ..provide<Database>(
          (_) => _openDatabase(openDatabase),
          dispose: (database) => database.close(),
        )
        ..provide<Notes>((app) => Notes(app.read<Database>()))
        ..provide<AuthService>(
          (app) => AuthService(app.read<Database>(), secret: secret.value),
        );
      _middleware(app);
      _accounts(app);
      _serverFunctions(app);
      _restApi(app);
    },
  );
  return server;
}

Future<Database> _openDatabase(
  FutureOr<Database> Function() openDatabase,
) async {
  final database = await openDatabase();
  try {
    await Migrator(database, [
      Migration.run('0001_users', AuthSchema.create),
      DatabaseSessionStore.migration('0002_sessions'),
      Notes.migration(database.dialect),
    ]).migrate();
    return database;
  } catch (_) {
    await database.close();
    rethrow;
  }
}

/// Props of every page. A page shows only what the signed-in user may see,
/// and never receives more than it shows.
Future<Map<String, Object?>> _pageData(
  Lahg app,
  Map<String, String> query,
) async {
  final user = LahgContext.current?.principal;
  return {
    'user': user?.claims['name'],
    'problem': _problems[query['problem']],
    'notes': user == null
        ? const <Object?>[]
        : _toJson(await app.read<Notes>().of(user.userId)),
  };
}

const Map<String, String> _problems = {
  'credentials': 'Email or password is wrong.',
  'taken': 'There is already an account with this email.',
  'input': 'Enter an email and a password of at least 8 characters.',
  'busy': 'Too many attempts, try again later.',
};

void _middleware(Lahg app) {
  // Resolved per request: the database opens only when the server starts.
  SessionManager? sessions;
  app
    ..use(securityHeaders(contentSecurityPolicy: hydrationSafeCsp))
    ..use((request, next) {
      sessions ??= SessionManager(
        store: DatabaseSessionStore(app.read<Database>()),
      );
      return sessions!.middleware(request, next);
    });
}

// ---------------------------------------------------------------------------
// Accounts: plain forms, so passwords never enter the page's state
// ---------------------------------------------------------------------------

final Validator<Map<String, Object?>> _credentials = Field.object({
  'email': Field.string(min: 3, max: 200, trim: true, pattern: RegExp('.@.')),
  'password': Field.string(min: 8, max: 200),
});

void _accounts(Lahg app) {
  Future<RouteResult> enter(
    HttpRequest request,
    Future<Map<String, Object?>> Function(
      AuthService auth,
      String email,
      String password,
    )
    check,
  ) async {
    final context = request.context;
    try {
      final input = await context.validBody(_credentials);
      final auth = context.read<AuthService>();
      final user = await check(
        auth,
        input['email']! as String,
        input['password']! as String,
      );
      await context.session.signIn(await auth.principalOf(user));
      return const RedirectResult('/', status: HttpStatus.seeOther);
    } on ApiException catch (error) {
      final problem = switch (error.code) {
        'validation_error' => 'input',
        'invalid_credentials' => 'credentials',
        'email_taken' => 'taken',
        'too_many_attempts' || 'busy' => 'busy',
        _ => throw error,
      };
      return RedirectResult('/?problem=$problem', status: HttpStatus.seeOther);
    }
  }

  app
    ..post(
      '/login',
      handler: (request, _) => enter(
        request,
        (auth, email, password) => auth.login(
          email,
          password,
          address: request.connectionInfo?.remoteAddress.address ?? '',
        ),
      ),
    )
    ..post(
      '/register',
      middleware: [rateLimit(max: 20, window: const Duration(hours: 1))],
      handler: (request, _) => enter(
        request,
        (auth, email, password) =>
            auth.register(email, password, name: email.split('@').first),
      ),
    )
    ..post(
      '/logout',
      handler: (request, _) async {
        await request.context.session.signOut();
        return const RedirectResult('/', status: HttpStatus.seeOther);
      },
    );
}

// ---------------------------------------------------------------------------
// Server functions: called by components/notes.lah
// ---------------------------------------------------------------------------

final Validator<Map<String, Object?>> _newNote = Field.object({
  'title': Field.string(min: 1, max: 80, trim: true),
});

void _serverFunctions(Lahg app) {
  // The answer is merged into the state of the calling island.
  Future<Map<String, Object?>> state(LahgContext context) async => {
    'notes': _toJson(await context.read<Notes>().of(context.principal!.userId)),
  };

  app
    ..serverFunction(
      'notes.add',
      access: Access.authenticated,
      input: _newNote,
      handler: (context, input) async {
        await _add(context, input['title']! as String);
        return {...await state(context), 'title': ''};
      },
    )
    ..serverFunction(
      'notes.remove',
      access: Access.authenticated,
      input: Field.object({'id': Field.integer()}),
      handler: (context, input) async {
        final removed = await context.read<Notes>().remove(
          context.principal!.userId,
          input['id']! as int,
        );
        context.ensure(removed, hide: true);
        return state(context);
      },
    );
}

Future<Note> _add(LahgContext context, String title) async {
  try {
    return await context.read<Notes>().add(context.principal!.userId, title);
  } on DatabaseException catch (error) {
    throw switch (error.kind) {
      DatabaseErrorKind.uniqueViolation => ApiException.conflict(
        'You already have this note',
      ),
      DatabaseErrorKind.checkViolation => ApiException.conflict(
        'You can keep 100 notes at most',
      ),
      _ => error,
    };
  }
}

// ---------------------------------------------------------------------------
// The same data as a JSON API
// ---------------------------------------------------------------------------

void _restApi(Lahg app) => app.api(
  '/api',
  middleware: [authorize(Access.authenticated)],
  (api) => api
    ..get(
      '/notes',
      handler: (request, _) async {
        final context = request.context;
        return JsonResult(
          _toJson(await context.read<Notes>().of(context.principal!.userId)),
        );
      },
    )
    ..post(
      '/notes',
      handler: (request, _) async {
        final context = request.context;
        final input = await context.validBody(_newNote);
        final note = await _add(context, input['title']! as String);
        return JsonResult(note.toJson(), status: HttpStatus.created);
      },
    )
    ..delete(
      '/notes/:id',
      handler: (request, _) async {
        final context = request.context;
        final id = context.validParams(Field.object({'id': Field.integer()}));
        context.ensure(
          await context.read<Notes>().remove(
            context.principal!.userId,
            id['id']! as int,
          ),
          hide: true,
        );
        return const EmptyResult();
      },
    ),
);

List<Object?> _toJson(List<Note> notes) => [
  for (final note in notes) note.toJson(),
];

extension on Principal {
  int get userId => int.parse(id);
}
