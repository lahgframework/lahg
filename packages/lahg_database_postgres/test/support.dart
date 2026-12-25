import 'dart:io';

import 'package:lahg_database_postgres/lahg_database_postgres.dart';

var _count = 0;

/// Creates a role with a schema of its own on the server at [url] and returns
/// the settings to connect as that role, so a test touches nothing else in
/// the database. The role at [url] must be allowed to create roles.
///
/// Call the returned function to drop both again.
Future<(PostgresConfig, Future<void> Function())> isolatedSchema(
  String url,
) async {
  final config = PostgresConfig.fromUrl(url);
  final admin = await PostgresDatabase.open(config);
  final name = 'lahg_test_${pid}_${DateTime.now().microsecond}_${_count++}';
  // The default search path starts at the schema named like the role.
  await admin.executeScript(
    "CREATE ROLE $name LOGIN PASSWORD '$name'; GRANT $name TO CURRENT_USER;"
    'CREATE SCHEMA $name AUTHORIZATION $name;',
  );
  return (
    PostgresConfig(
      host: config.host,
      port: config.port,
      database: config.database,
      username: name,
      password: name,
      sslMode: config.sslMode,
    ),
    () async {
      await admin.executeScript(
        'DROP OWNED BY $name CASCADE; DROP ROLE $name;',
      );
      await admin.close();
    },
  );
}
