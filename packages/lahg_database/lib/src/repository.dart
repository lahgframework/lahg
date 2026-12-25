import 'database.dart';

/// Maps the rows of one table to objects of type [T]. Optional: everything
/// here can be written as plain SQL on [database].
///
/// ```dart
/// class Notes extends Repository<Note> {
///   Notes(super.database) : super(table: 'notes');
///
///   @override
///   Note fromRow(Map<String, Object?> row) =>
///       Note(id: row['id'] as int, body: row['body'] as String);
///
///   Future<List<Note>> of(int userId) => query(
///     'SELECT * FROM notes WHERE user_id = ? ORDER BY id DESC', [userId]);
/// }
/// ```
///
/// Inside `database.transaction(...)` every call joins the transaction by
/// itself. Table and column names must be plain identifiers; values are always
/// bound as parameters. Database failures arrive as `DatabaseException`.
abstract class Repository<T> {
  Repository(this.database, {required this.table, this.primaryKey = 'id'}) {
    _name(table);
    _name(primaryKey);
  }

  final Database database;
  final String table;
  final String primaryKey;

  /// Builds an object from one row.
  T fromRow(Map<String, Object?> row);

  /// Runs any `SELECT` (or a statement with `RETURNING`) and maps its rows.
  Future<List<T>> query(String sql, [List<Object?> params = const []]) async =>
      [for (final row in await database.select(sql, params)) fromRow(row)];

  /// The row whose primary key is [id], or `null`.
  Future<T?> find(Object id) => findBy({primaryKey: id});

  /// The first row matching every column of [where], or `null`.
  Future<T?> findBy(Map<String, Object?> where) async =>
      (await list(where: where, limit: 1)).firstOrNull;

  /// Rows matching every column of [where] (`null` means `IS NULL`), ordered
  /// by [orderBy], the primary key unless given.
  Future<List<T>> list({
    Map<String, Object?> where = const {},
    String? orderBy,
    bool descending = false,
    int? limit,
    int offset = 0,
  }) {
    final (condition, params) = _where(where);
    final order = '${_name(orderBy ?? primaryKey)}${descending ? ' DESC' : ''}';
    return query(
      'SELECT * FROM $table$condition ORDER BY $order'
      '${limit == null ? '' : ' LIMIT ? OFFSET ?'}',
      [
        ...params,
        if (limit != null) ...[limit, offset],
      ],
    );
  }

  /// Number of rows matching [where].
  Future<int> count([Map<String, Object?> where = const {}]) async {
    final (condition, params) = _where(where);
    final rows = await database.select(
      'SELECT COUNT(*) AS n FROM $table$condition',
      params,
    );
    return rows.first['n']! as int;
  }

  /// Inserts one row and returns it as stored, generated columns included.
  Future<T> insert(Map<String, Object?> values) async {
    if (values.isEmpty) throw ArgumentError('nothing to insert');
    final columns = values.keys.map(_name).join(', ');
    final marks = List.filled(values.length, '?').join(', ');
    final rows = await query(
      'INSERT INTO $table ($columns) VALUES ($marks) RETURNING *',
      values.values.toList(),
    );
    return rows.single;
  }

  /// Changes [values] of the row [id] and returns it, or `null` when there is
  /// no such row — or it does not match [where], which makes ownership part
  /// of the statement: `update(id, values, where: {'user_id': user.id})`.
  Future<T?> update(
    Object id,
    Map<String, Object?> values, {
    Map<String, Object?> where = const {},
  }) async {
    if (values.isEmpty) throw ArgumentError('nothing to update');
    final (condition, params) = _where({...where, primaryKey: id});
    final rows = await query(
      'UPDATE $table SET ${values.keys.map((c) => '${_name(c)} = ?').join(', ')}'
      '$condition RETURNING *',
      [...values.values, ...params],
    );
    return rows.firstOrNull;
  }

  /// Deletes the row [id] if it also matches [where]; tells whether it did.
  Future<bool> delete(
    Object id, {
    Map<String, Object?> where = const {},
  }) async {
    final (condition, params) = _where({...where, primaryKey: id});
    return await database.execute('DELETE FROM $table$condition', params) > 0;
  }

  static (String, List<Object?>) _where(Map<String, Object?> where) {
    if (where.isEmpty) return ('', const []);
    final terms = [
      for (final MapEntry(:key, :value) in where.entries)
        '${_name(key)} ${value == null ? 'IS NULL' : '= ?'}',
    ];
    return (
      ' WHERE ${terms.join(' AND ')}',
      [for (final value in where.values) ?value],
    );
  }

  /// Names cannot be bound as parameters, so only plain identifiers pass.
  static String _name(String name) {
    if (RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$').hasMatch(name)) return name;
    throw ArgumentError.value(name, 'name', 'not a plain SQL identifier');
  }
}
