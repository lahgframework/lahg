/// Noticing that source files changed.
library;

import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:watcher/watcher.dart';

import '../logging/logger.dart';

enum ChangeKind { created, modified, deleted }

typedef Changes = Map<String, ChangeKind>;

/// Reports the files below [folders] whose content changed, in batches.
///
/// Operating systems announce a save as anything from nothing to four events,
/// before or after the content is there. So an event only says where to look:
/// what counts is whether a file differs from when it was last looked at.
class SourceWatcher {
  SourceWatcher(
    this.folders, {
    required this.accepts,
    required this.files,
    required this.logger,
    this.quiet = const Duration(milliseconds: 60),
    this.patience = const Duration(milliseconds: 600),
  });

  /// Folders that are watched with everything in them.
  final List<String> folders;

  /// Whether a change of the file at this path matters.
  final bool Function(String path) accepts;

  /// The files there are below a folder.
  final Iterable<String> Function(String folder) files;

  final Logger logger;

  /// How long nothing may happen before a batch is reported …
  final Duration quiet;

  /// … and how long it may take at most, when something always happens.
  final Duration patience;

  final StreamController<Changes> _changes = StreamController();
  final Map<String, (int, int)> _known = {};
  final Set<String> _touched = {};
  final List<StreamSubscription<WatchEvent>> _subscriptions = [];
  Timer? _timer;
  DateTime? _since;
  bool _closed = false;

  /// Batches of changes. A file changed twice before anyone looked is in one.
  Stream<Changes> get changes => _changes.stream;

  /// Starts watching; completes when no change can be missed any more.
  Future<void> start() async {
    for (final folder in folders) {
      _scan(folder).forEach((path, print) => _known[path] = print);
    }
    await Future.wait(folders.map(_watch));
  }

  Map<String, (int, int)> _scan(String folder) => {
    for (final file in files(folder))
      if (accepts(file)) p.normalize(file): ?_fingerprint(file),
  };

  Future<void> _watch(String folder) async {
    final watcher = DirectoryWatcher(folder);
    late final StreamSubscription<WatchEvent> subscription;
    subscription = watcher.events.listen(
      (event) => _touch(event.path),
      onError: (Object error) async {
        // Too many events at once, or the folder was replaced. Start over,
        // and compare everything: what was announced meanwhile is lost.
        logger.debug('watching $folder failed, starting over: $error');
        await subscription.cancel();
        _subscriptions.remove(subscription);
        if (_closed) return;
        await Future<void>.delayed(const Duration(milliseconds: 200));
        if (_closed) return;
        if (!Directory(folder).existsSync()) {
          logger.warn('$folder is gone and no longer watched');
          return;
        }
        await _watch(folder);
        final now = _scan(folder);
        for (final path in {
          ...now.keys,
          ..._known.keys.where((path) => p.isWithin(folder, path)),
        }) {
          _touch(path);
        }
      },
    );
    _subscriptions.add(subscription);
    await watcher.ready;
  }

  void _touch(String path) {
    if (_closed) return;
    final normal = p.normalize(p.absolute(path));
    if (!accepts(normal)) return;
    _touched.add(normal);
    _schedule();
  }

  void _schedule() {
    final now = DateTime.now();
    final since = _since ??= now;
    if (_timer != null && now.difference(since) >= patience) return;
    _timer?.cancel();
    _timer = Timer(quiet, _flush);
  }

  void _flush() {
    _timer = null;
    _since = null;
    final batch = <String, ChangeKind>{};
    final again = <String>{};
    for (final path in _touched) {
      final before = _known[path];
      final (int, int)? after;
      try {
        after = _fingerprint(path);
      } on FileSystemException {
        again.add(path); // still being written
        continue;
      }
      if (before == after) continue;
      if (after == null) {
        _known.remove(path);
        batch[path] = ChangeKind.deleted;
      } else {
        _known[path] = after;
        batch[path] = before == null ? ChangeKind.created : ChangeKind.modified;
      }
    }
    _touched
      ..clear()
      ..addAll(again);
    if (again.isNotEmpty) _schedule();
    if (batch.isNotEmpty) _changes.add(batch);
  }

  /// Length and hash of the file at [path]; `null` when there is none.
  static (int, int)? _fingerprint(String path) {
    final file = File(path);
    if (!file.existsSync()) return null;
    final bytes = file.readAsBytesSync();
    // FNV-1a, kept to 52 bits.
    var hash = 0x811c9dc5;
    for (final byte in bytes) {
      hash = ((hash ^ byte) * 0x01000193) & 0xfffffffffffff;
    }
    return (bytes.length, hash);
  }

  /// Stops watching. No batch is reported afterwards.
  Future<void> close() async {
    _closed = true;
    _timer?.cancel();
    await Future.wait([for (final s in _subscriptions) s.cancel()]);
    unawaited(_changes.close());
  }
}
