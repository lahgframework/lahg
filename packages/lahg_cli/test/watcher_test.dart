library;

import 'dart:async';
import 'dart:io';

import 'package:lahg_cli/lahg_cli.dart';
import 'package:lahg_cli/src/development/source_watcher.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support.dart';

void main() {
  late Directory folder;
  late SourceWatcher watcher;
  late StreamIterator<Changes> changes;

  setUp(() async {
    folder = temporaryFolder();
    writeFiles(folder, {'a.css': 'one', 'sub/b.css': 'one', 'c.txt': 'one'});
    watcher = SourceWatcher(
      [folder.path],
      accepts: (path) => path.endsWith('.css'),
      files: (folder) =>
          Directory(folder)
              .listSync(recursive: true)
              .whereType<File>()
              .map((file) => file.path),
      logger: Logger(level: LogLevel.error),
    );
    changes = StreamIterator(watcher.changes);
    await watcher.start();
  });
  tearDown(() => watcher.close());

  Future<Map<String, ChangeKind>> next() async {
    expect(
      await changes.moveNext().timeout(const Duration(seconds: 20)),
      isTrue,
    );
    return {
      for (final MapEntry(:key, :value) in changes.current.entries)
        p.url.joinAll(p.split(p.relative(key, from: folder.path))): value,
    };
  }

  test('tells created, modified and deleted files apart', () async {
    writeFiles(folder, {'a.css': 'two'});
    expect(await next(), {'a.css': ChangeKind.modified});
    writeFiles(folder, {'sub/new.css': 'one'});
    expect(await next(), {'sub/new.css': ChangeKind.created});
    File('${folder.path}/sub/b.css').deleteSync();
    expect(await next(), {'sub/b.css': ChangeKind.deleted});
  });

  test('reports a burst of changes once, with the final content', () async {
    for (var i = 0; i < 20; i++) {
      writeFiles(folder, {'a.css': 'burst $i', 'sub/b.css': 'burst $i'});
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(await next(), {
      'a.css': ChangeKind.modified,
      'sub/b.css': ChangeKind.modified,
    });
    // Nothing is left over: the next batch is about the next change.
    writeFiles(folder, {'last.css': ''});
    expect(await next(), {'last.css': ChangeKind.created});
  });

  test('ignores other files, and saves that change nothing', () async {
    writeFiles(folder, {'c.txt': 'two', 'a.css': 'one'});
    await Future<void>.delayed(const Duration(milliseconds: 300));
    writeFiles(folder, {'last.css': ''});
    expect(await next(), {'last.css': ChangeKind.created});
  });

  test('is silent once closed', () async {
    writeFiles(folder, {'a.css': 'two'});
    await watcher.close();
    expect(await changes.moveNext(), isFalse);
  });
}
