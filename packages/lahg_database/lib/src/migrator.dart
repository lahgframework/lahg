import 'dart:convert';
import 'dart:io';

import 'database.dart';
import 'exception.dart';

/// One step of the schema's history.
class Migration {
  /// A migration made of SQL statements separated by `;`.
  ///
  /// [destructive] is detected (`DROP`, `TRUNCATE`, `DELETE FROM`) unless
  /// given. An `UPDATE` that overwrites data is not.
  Migration.sql(this.id, String sql, {bool? destructive})
    : _sql = sql,
      _run = null,
      destructive = destructive ?? _destroys(sql) {
    _checkId(id);
    if (_controlsTransaction.hasMatch(_withoutComments(sql))) {
      throw ArgumentError(
        'migration "$id" must not contain BEGIN, COMMIT or ROLLBACK: '
        'every migration already runs in its own transaction',
      );
    }
  }

  /// A migration written in Dart, for changes that need more than SQL.
  ///
  /// Everything must go through the given database. What it does cannot be
  /// inspected, so say so when it deletes data.
  Migration.run(
    this.id,
    Future<void> Function(Database db) run, {
    this.destructive = false,
  }) : _sql = null,
       _run = run {
    _checkId(id);
  }

  /// Every `*.sql` file directly inside [directory], named by its file name:
  /// `0001_users.sql` is the migration `0001_users`.
  static List<Migration> fromDirectory(Directory directory) => [
    for (final entry in directory.listSync())
      if (entry is File && entry.path.endsWith('.sql'))
        Migration.sql(
          entry.uri.pathSegments.last.replaceFirst(RegExp(r'\.sql$'), ''),
          entry.readAsStringSync(),
        ),
  ];

  /// Unique name; migrations run in the order of their ids compared as text,
  /// so number them with leading zeros or a timestamp.
  final String id;

  /// Whether this migration deletes data. Such a migration only runs with
  /// `migrate(allowDestructive: true)`.
  final bool destructive;

  final String? _sql;
  final Future<void> Function(Database db)? _run;

  /// Fingerprint of the SQL, stored to notice later edits; line endings do
  /// not count. Empty for Dart migrations.
  String get checksum {
    final sql = _sql;
    if (sql == null) return '';
    // FNV-1a: detects edits, protects nothing — no cryptography needed.
    var hash = 0xcbf29ce484222325;
    for (final byte in utf8.encode(sql.replaceAll('\r\n', '\n').trim())) {
      hash = (hash ^ byte) * 0x100000001b3;
    }
    // Through BigInt because a 64-bit int is signed.
    return BigInt.from(hash).toUnsigned(64).toRadixString(16).padLeft(16, '0');
  }

  Future<void> _apply(Database db) => _run?.call(db) ?? db.executeScript(_sql!);

  static void _checkId(String id) {
    if (!RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]*$').hasMatch(id)) {
      throw ArgumentError.value(id, 'id', 'use letters, digits, ".", "_", "-"');
    }
  }

  static String _withoutComments(String sql) =>
      sql.replaceAll(RegExp(r'--[^\n]*|/\*.*?\*/', dotAll: true), ' ');

  static bool _destroys(String sql) => RegExp(
    r'\b(drop|truncate|delete\s+from)\b',
    caseSensitive: false,
  ).hasMatch(_withoutComments(sql));

  /// `BEGIN` alone opens the body of a trigger; only as its own statement
  /// does it open a transaction.
  static final RegExp _controlsTransaction = RegExp(
    r'(^|;)\s*(commit|rollback|abort|start\s+transaction|end\s+transaction|'
    r'begin(\s+(transaction|immediate|exclusive|deferred|work))?\s*;)',
    caseSensitive: false,
  );
}

/// Where a migration stands (see [Migrator.status]).
class MigrationStatus {
  const MigrationStatus(this.id, {this.appliedAt, this.problem});

  final String id;

  /// When it was applied, `null` while it is pending.
  final DateTime? appliedAt;

  /// Why [Migrator.migrate] would refuse to run, `null` when all is well.
  final String? problem;

  bool get isApplied => appliedAt != null;
}

/// A migration could not run; the database is as it was before it.
class MigrationException extends DatabaseException {
  const MigrationException(super.message, {super.cause, super.stackTrace});

  @override
  String toString() => 'MigrationException: $message';
}

/// Applies [Migration]s in order, each exactly once.
///
/// ```dart
/// final migrator = Migrator(db, Migration.fromDirectory(Directory('migrations')));
/// await migrator.migrate();
/// ```
///
/// * **Tracking** — applied ids are recorded in the table
///   `lahg_migrations`.
/// * **Failure** — a migration and its record share one transaction, so it is
///   applied completely or not at all. The run stops there; earlier
///   migrations stay applied, and the next run continues with the failed one.
///   Statements that refuse to run in a transaction
///   (`CREATE INDEX CONCURRENTLY`, `VACUUM`) are not supported.
/// * **Concurrency** — several instances may start at once. Each claims a
///   migration by inserting its record first; the others wait on that row and
///   then skip it. A driver's query timeout also limits that wait, so raise
///   it for migrations that run long.
class Migrator {
  Migrator(this.database, Iterable<Migration> migrations)
    : migrations = List.unmodifiable(
        migrations.toList()..sort((a, b) => a.id.compareTo(b.id)),
      ) {
    for (var i = 1; i < this.migrations.length; i++) {
      final id = this.migrations[i].id;
      if (id == this.migrations[i - 1].id) {
        throw ArgumentError('duplicate migration "$id"');
      }
    }
  }

  static const String table = 'lahg_migrations';

  final Database database;

  /// The migrations in the order they run.
  final List<Migration> migrations;

  /// Every known migration, plus applied ones that no longer exist in the
  /// code, in order.
  Future<List<MigrationStatus>> status() async {
    await _createTable();
    final rows = await database.select(
      'SELECT id, checksum, applied_at FROM $table ORDER BY id',
    );
    final applied = {for (final row in rows) row['id'] as String: row};
    final known = {for (final migration in migrations) migration.id: migration};
    // Compared here, not in SQL: a database may sort text by locale.
    final last = applied.keys.fold('', (a, b) => a.compareTo(b) > 0 ? a : b);

    return [
      for (final id in {...known.keys, ...applied.keys}.toList()..sort())
        MigrationStatus(
          id,
          appliedAt: switch (applied[id]?['applied_at']) {
            final int at => DateTime.fromMillisecondsSinceEpoch(at),
            _ => null,
          },
          problem: switch ((known[id], applied[id])) {
            (null, _) => 'applied, but missing from the code',
            (final migration?, final row?)
                when row['checksum'] != migration.checksum =>
              'edited after it was applied; add a new migration instead',
            (_, null) when id.compareTo(last) < 0 =>
              'would run after "$last", which is already applied; '
                  'give it a later id',
            _ => null,
          },
        ),
    ];
  }

  /// Applies every pending migration and returns the ids applied by this
  /// call.
  ///
  /// Throws a [MigrationException] before changing anything when [status]
  /// reports a problem, or when a pending migration is destructive and
  /// [allowDestructive] is not set.
  Future<List<String>> migrate({bool allowDestructive = false}) async {
    final all = await status();
    final pending = <Migration>[];
    for (final (:id, :isApplied, :problem) in all.map(
      (s) => (id: s.id, isApplied: s.isApplied, problem: s.problem),
    )) {
      if (problem != null)
        throw MigrationException('migration "$id": $problem');
      if (isApplied) continue;
      final migration = migrations.firstWhere((m) => m.id == id);
      if (migration.destructive && !allowDestructive) {
        throw MigrationException(
          'migration "$id" deletes data; back up first, then run it with '
          'allowDestructive: true',
        );
      }
      pending.add(migration);
    }

    final done = <String>[];
    for (final migration in pending) {
      if (await _applyOnce(migration)) done.add(migration.id);
    }
    return done;
  }

  /// Returns `false` when another instance applied [migration] meanwhile.
  Future<bool> _applyOnce(Migration migration) async {
    try {
      return await database.transaction((tx) async {
        // First statement on purpose: it takes the lock that makes every
        // other instance wait until this transaction ended.
        final claimed = await tx.execute(
          'INSERT INTO $table (id, checksum, applied_at) VALUES (?, ?, ?) '
          'ON CONFLICT (id) DO NOTHING',
          [
            migration.id,
            migration.checksum,
            DateTime.now().millisecondsSinceEpoch,
          ],
        );
        if (claimed == 0) return false;
        await migration._apply(tx);
        return true;
      });
    } catch (error, stackTrace) {
      Error.throwWithStackTrace(
        MigrationException(
          'migration "${migration.id}" failed and was rolled back: '
          '${error is DatabaseException ? error.message : error}',
          cause: error,
          stackTrace: stackTrace,
        ),
        stackTrace,
      );
    }
  }

  Future<void> _createTable() async {
    const sql =
        'CREATE TABLE IF NOT EXISTS $table ('
        'id TEXT PRIMARY KEY, checksum TEXT NOT NULL, applied_at BIGINT NOT NULL)';
    try {
      await database.execute(sql);
    } on DatabaseException {
      // PostgreSQL can fail when two instances create it at the same moment;
      // the second attempt finds it there.
      await database.execute(sql);
    }
  }
}
