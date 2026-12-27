import 'package:lahg_db/lahg_db.dart';

class Book {
  const Book({required this.id, required this.title, required this.author});

  final int id;
  final String title;
  final String author;

  Map<String, Object?> toJson() => {'id': id, 'title': title, 'author': author};
}

/// Books on the list of somebody. Every method takes the owner, so none can
/// reach the list of somebody else.
class Books extends Repository<Book> {
  Books(super.database) : super(table: 'books');

  static const int perPage = 5;

  static Migration migration(SqlDialect dialect) {
    final id = switch (dialect) {
      SqlDialect.sqlite => 'INTEGER PRIMARY KEY AUTOINCREMENT',
      SqlDialect.postgres => 'BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY',
    };
    return Migration.sql('0003_books', '''
      CREATE TABLE books (
        id $id,
        owner BIGINT NOT NULL REFERENCES users (id),
        title TEXT NOT NULL,
        author TEXT NOT NULL,
        UNIQUE (owner, title)
      );
    ''');
  }

  @override
  Book fromRow(Map<String, Object?> row) => Book(
    id: row['id']! as int,
    title: row['title']! as String,
    author: row['author']! as String,
  );

  /// Page number [page] of the books of [owner] with [text] in title or
  /// author, and how many pages there are.
  Future<({List<Book> books, int page, int pages})> search(
    int owner, {
    String text = '',
    int page = 1,
  }) async {
    // What people type is a text, not a pattern.
    final like =
        '%${text.toLowerCase().replaceAllMapped(RegExp(r'[\\%_]'), (m) => '\\${m[0]}')}%';
    const where =
        r"WHERE owner = ? AND (lower(title) LIKE ? ESCAPE '\' "
        r"OR lower(author) LIKE ? ESCAPE '\')";
    final counted = await database.select(
      'SELECT COUNT(*) AS total FROM books $where',
      [owner, like, like],
    );
    final total = counted.single['total']! as int;
    final pages = total == 0 ? 1 : (total / perPage).ceil();
    final shown = page.clamp(1, pages);
    return (
      books: await query(
        'SELECT * FROM books $where ORDER BY title LIMIT ? OFFSET ?',
        [owner, like, like, perPage, (shown - 1) * perPage],
      ),
      page: shown,
      pages: pages,
    );
  }

  Future<bool> has(int owner, String title) async =>
      await findBy({'owner': owner, 'title': title}) != null;

  Future<Book> add(int owner, String title, String author) =>
      insert({'owner': owner, 'title': title, 'author': author});

  Future<bool> remove(int owner, int id) => delete(id, where: {'owner': owner});
}
