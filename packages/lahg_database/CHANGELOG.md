# Changelog

## 2.5.0

- No changes since 2.4.0.

## 2.4.0

- No changes since 2.3.0.

## 2.3.0

- No changes since 2.2.0.

## 2.2.0

- No changes since 2.1.0.

## 2.1.0

- No changes since 2.0.1.

## 2.0.1

- No changes since 2.0.0.

## 2.0.0

- No changes since 1.9.0.

## 1.9.0

- No changes since 1.8.0.

## 1.8.0

- No changes since 1.7.0.

## 1.7.0

- No changes since 1.6.0.

## 1.6.0

- No changes since 1.5.1.

## 1.5.1

- No changes since 1.5.0.

## 1.5.0

- No changes since 1.4.0.

## 1.4.0

- No changes since 1.3.0.

## 1.3.0

- No changes since 1.2.0.

## 1.2.0

- No changes since 1.1.0.

## 1.1.0

- No changes since 1.0.2.

## 1.0.2

- No changes since 1.0.1.

## 1.0.1

- No changes since 1.0.0.

## 1.0.0

- No changes since 0.9.0. The interfaces are stable from here on.

## 0.9.0

- No changes. All packages have the same version from now on.

## 0.1.0

- `Migrator` and `Migration`: tracked, transactional schema changes.
- `Repository<T>`.
- `DatabaseException` with a `kind`, the same for every driver. **Breaking:** it
  replaces `SqliteException`, which is now its `cause`.
- `Database.dialect` and `executeScript`. **Breaking** for custom drivers, which
  must implement them.
- `execute` returns the number of changed rows. **Breaking** for custom drivers.
- `SqliteDatabase.memory()`, `openIn()`; `open(foreignKeys:, busyTimeout:)`.
- `close()` waits for an open transaction. A transaction handle is unusable after
  its transaction ended.
- `sqlite:` URLs are percent-decoded: write a literal `%` as `%25`.
