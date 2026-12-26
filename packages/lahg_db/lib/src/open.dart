import 'dart:async';
import 'dart:math';

import 'package:lahg_core/lahg_core.dart';
import 'package:lahg_database/lahg_database.dart';

import 'config.dart';

/// Opens the database [config] names and makes sure it answers.
///
/// A server that cannot be reached is tried again, as often as [config] says:
/// when everything starts at once, a database often needs longest. Each
/// failure goes to [log]. An unknown driver, or a file that cannot be opened,
/// fails at once.
///
/// Throws a [DatabaseException] or a [ConfigurationError]; neither contains
/// the address.
Future<Database> openDatabase(
  DatabaseConfig config, {
  void Function(String message)? log,
}) async {
  for (var attempt = 1; ; attempt++) {
    try {
      return await _open(config);
    } on DatabaseException catch (error) {
      final again =
          config.scheme != 'sqlite' &&
          (error.kind == DatabaseErrorKind.connection ||
              error.kind == DatabaseErrorKind.timeout);
      if (!again || attempt >= config.connectAttempts) rethrow;
      final delay = _delay(config.retryDelay, attempt);
      log?.call(
        'the database cannot be reached (${error.message}), trying again in '
        '${delay.inMilliseconds} ms ($attempt of ${config.connectAttempts})',
      );
      await Future<void>.delayed(delay);
    }
  }
}

Duration _delay(Duration first, int attempt) {
  const longest = Duration(seconds: 10);
  final delay = first * pow(2, min(attempt - 1, 20)).toInt();
  return delay > longest ? longest : delay;
}

Future<Database> _open(DatabaseConfig config) async {
  final Database database;
  try {
    database = Database.connect(config.url.value);
  } on FormatException catch (error) {
    // Drivers word these without the address; `source` might hold it.
    throw ConfigurationError(
      'the database cannot be opened: ${error.message}',
      code: 'LAHG_DB1002',
    );
  }
  try {
    await database.select('SELECT 1');
    return database;
  } catch (_) {
    await database.close();
    rethrow;
  }
}

/// Transactions that are worth another try.
extension TransactionRetry on Database {
  /// Like [transaction], but runs [body] again, up to [attempts] times in
  /// all, when it lost against a concurrent transaction. Everything [body]
  /// did in the database was undone by then; what else it does must bear
  /// being repeated.
  ///
  /// Inside another [retryTransaction] it runs once: only the whole can be
  /// repeated.
  Future<T> retryTransaction<T>(
    Future<T> Function(Database tx) body, {
    int attempts = 3,
  }) async {
    final isInner = Zone.current[#lahgRetry] == true;
    for (var attempt = 1; ; attempt++) {
      try {
        return await runZoned(
          () => transaction(body),
          zoneValues: const {#lahgRetry: true},
        );
      } on DatabaseException catch (error) {
        if (isInner || !error.isRetryable || attempt >= attempts) rethrow;
        await Future<void>.delayed(
          Duration(milliseconds: _random.nextInt(20 << min(attempt, 6))),
        );
      }
    }
  }
}

final Random _random = Random();
