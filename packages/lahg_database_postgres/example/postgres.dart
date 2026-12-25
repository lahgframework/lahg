// PostgreSQL: configuration from the environment and a query.
//
//   DATABASE_URL=postgres://user:password@localhost/app \
//     dart run example/postgres.dart

import 'package:lahg_database_postgres/lahg_database_postgres.dart';

Future<void> main() async {
  final db = await PostgresDatabase.open(PostgresConfig.fromEnv());
  try {
    final rows = await db.select(
      'SELECT n, n * n AS square FROM generate_series(1, ?) AS n WHERE n > ?',
      [5, 3],
    );
    print(rows); // [{n: 4, square: 16}, {n: 5, square: 25}]
  } finally {
    await db.close();
  }
}
