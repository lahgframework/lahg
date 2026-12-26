import 'dart:async';
import 'dart:io';

import 'package:lahg_cache/lahg_cache.dart';
import 'package:lahg_db/lahg_db.dart';
import 'package:lahg_forms/lahg_forms.dart';
import 'package:lahg_server/lahg_server.dart';

import 'books.dart';
import 'plugins.dart';

/// Builds the application. `DATABASE_URL` says where its data is (SQLite in
/// `data/` by default) and `APP_SECRET` protects the accounts.
LahgServer createApp({
  Map<String, String> environment = const {},
  Object root = '.',
  int port = 8080,
  String? clientRuntime,
}) {
  final settings = {
    'DATABASE_URL': 'sqlite:data/library.db',
    'DATABASE_MIGRATE': 'true',
    ...environment,
  };
  if (settings['DATABASE_URL'] == 'sqlite:data/library.db') {
    Directory('data').createSync();
  }
  late final Lahg lahg;
  return LahgServer(
    root: root,
    port: port,
    views: 'views',
    publicDir: 'public',
    clientRuntime: clientRuntime,
    plugins: createPlugins(settings),
    health: HealthChecks(checks: {'database': databaseAnswers}),
    data: (page, params, query) => _dataOf(lahg, page, query),
    routes: (app) => lahg = app
      ..use(securityHeaders(contentSecurityPolicy: hydrationSafeCsp))
      ..provide<Books>((app) => Books(app.read<Database>()))
      ..provide<Cache>(
        (_) =>
            Cache(MemoryCacheStore(), defaultTtl: const Duration(minutes: 5)),
        dispose: (cache) => cache.close(),
      )
      ..provide<AuthService>(
        (app) => AuthService(app.read<Database>(), secret: _secret(settings)),
      )
      ..post(
        '/register',
        middleware: [rateLimit(max: 20, window: const Duration(hours: 1))],
        handler: _register,
      )
      ..formFunction(
        'books.add',
        newBook,
        access: Access.authenticated,
        onSubmit: _add,
      )
      ..serverFunction(
        'books.remove',
        access: Access.authenticated,
        input: Field.object({
          'id': Field.integer(),
          'text': Field.string(max: 100),
          'page': Field.integer(min: 1),
        }),
        handler: _remove,
      ),
  );
}

String _secret(Map<String, String> settings) {
  if (settings['APP_SECRET'] case final secret? when secret.isNotEmpty) {
    return secret;
  }
  if (settings['LAHG_ENV'] == 'production') {
    throw const ConfigurationError('APP_SECRET is not set');
  }
  return randomToken();
}

/// Props of the pages.
Future<Map<String, Object?>> _dataOf(
  Lahg app,
  String page,
  Map<String, String> query,
) async {
  final user = LahgContext.current?.principal;
  return {
    'user': user?.claims['name'],
    ...switch (page) {
      'views/index.lah' => {'total': await _total(app)},
      'views/books/index.lah' when user != null => {
        'text': query['q'] ?? '',
        'query': Uri.encodeQueryComponent(query['q'] ?? ''),
        ...await _list(
          app.read<Books>(),
          user.userId,
          query['q'] ?? '',
          int.tryParse(query['page'] ?? '') ?? 1,
        ),
      },
      'views/books/new.lah' => {'book': newBook.props()},
      _ => const {},
    },
  };
}

/// Books on all lists. Everybody asks for it, so it is counted once in five
/// minutes, or when it changed.
Future<int> _total(Lahg app) => app.read<Cache>().getOrLoad(
  'books:total',
  () => app.read<Books>().count(),
  tags: {'books'},
);

Future<Map<String, Object?>> _list(
  Books books,
  int owner,
  String text,
  int page,
) async {
  final found = await books.search(owner, text: text, page: page);
  return {
    'books': [for (final book in found.books) book.toJson()],
    'page': found.page,
    'pages': found.pages,
  };
}

final _account = Field.object({
  'email': Field.email(),
  'password': Field.string(min: 8, max: 200),
});

Future<RouteResult> _register(
  HttpRequest request,
  Map<String, String> params,
) async {
  final context = request.context;
  try {
    final input = await context.validBody(_account);
    final auth = context.read<AuthService>();
    final email = input['email']! as String;
    final user = await auth.register(
      email,
      input['password']! as String,
      name: email.split('@').first,
    );
    await context.session.signIn(await auth.principalOf(user));
    return const RedirectResult('/books', status: HttpStatus.seeOther);
  } on ApiException catch (error) {
    if (error.status >= 500) rethrow;
    return RedirectResult(
      '/register?problem=${error.code}',
      status: HttpStatus.seeOther,
    );
  }
}

final newBook = FormDefinition(
  Field.object({
    'title': Field.string(min: 1, max: 80, trim: true),
    'author': Field.string(min: 1, max: 80, trim: true),
  }),
);

Future<FormResult> _add(
  LahgContext context,
  Map<String, Object?> values,
) async {
  final books = context.read<Books>();
  final owner = context.principal!.userId;
  final title = values['title']! as String;
  if (await books.has(owner, title)) {
    return const FormResult.invalid({'title': 'is on your list already'});
  }
  await books.add(owner, title, values['author']! as String);
  await context.read<Cache>().invalidateTag('books');
  return FormResult.done(message: '“$title” is on your list.', clear: true);
}

/// Removes a book and answers with what the page shows then.
Future<Map<String, Object?>> _remove(
  LahgContext context,
  Map<String, Object?> input,
) async {
  final books = context.read<Books>();
  final owner = context.principal!.userId;
  context.ensure(await books.remove(owner, input['id']! as int), hide: true);
  await context.read<Cache>().invalidateTag('books');
  return {
    ...await _list(
      books,
      owner,
      input['text']! as String,
      input['page']! as int,
    ),
    'asking': null,
  };
}

extension on Principal {
  int get userId => int.parse(id);
}
