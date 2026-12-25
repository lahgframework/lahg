// A JSON API: route parameters, query strings, validated bodies, errors.
//
//   dart run example/rest_api.dart
//   curl localhost:8080/api/books?limit=1
//   curl localhost:8080/api/books -H 'content-type: application/json' \
//     -d '{"title": "Dune", "year": 1965}'

import 'package:lahg_server/lahg_server.dart';

final _id = Field.object({'id': Field.integer(min: 0)});
final _page = Field.object({
  'limit': Field.integer(min: 1, max: 100).withDefault(20),
});
final _book = Field.object({
  'title': Field.string(min: 1, max: 200, trim: true),
  'year': Field.integer(min: 0).optional(),
});

LahgServer build({int port = 8080}) {
  final books = <Map<String, Object?>>[
    {'title': 'Emma', 'year': 1815},
    {'title': 'Ulysses', 'year': 1922},
  ];
  return LahgServer(
    root: 'example',
    views: 'views',
    port: port,
    routes: (lahg) => lahg.api(
      '/api',
      middleware: [rateLimit(max: 100)],
      (api) => api
        ..get(
          '/books',
          handler: (request, _) {
            final limit = request.context.validQuery(_page)['limit']! as int;
            return JsonResult(books.take(limit).toList());
          },
        )
        ..get(
          '/books/:id',
          handler: (request, _) {
            final id = request.context.validParams(_id)['id']! as int;
            if (id >= books.length) throw ApiException.notFound();
            return JsonResult(books[id]);
          },
        )
        ..post(
          '/books',
          handler: (request, _) async {
            final book = await request.context.validBody(_book);
            books.add(book);
            return JsonResult(
              book,
              status: 201,
              headers: {'Location': '/api/books/${books.length - 1}'},
            );
          },
        ),
    ),
  );
}

Future<void> main() async {
  final server = await build().start();
  print('http://localhost:${server.port}/api/books');
}
