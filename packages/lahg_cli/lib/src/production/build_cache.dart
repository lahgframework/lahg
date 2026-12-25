/// Compiled programs kept from one build to the next.
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import '../process/dart.dart';
import '../project/project.dart';

/// A folder of compiler results, each filed under everything it was made
/// from.
///
/// An entry is only used while its files are exactly what was stored: a
/// damaged one is made again. Entries appear complete or not at all, so
/// builds that run at the same time can share the folder.
class BuildCache {
  BuildCache(this.directory, {this.enabled = true, this.keep = 4});

  final Directory directory;

  /// `false` compiles every time and leaves the folder alone.
  final bool enabled;

  /// How many entries of each kind stay; the ones used longest ago go.
  final int keep;

  /// Version of the layout of an entry.
  static const int _format = 1;
  static const String _record = 'entry.json';

  static int _sequence = 0;

  /// Fills [target] with what [build] makes: from the cache when [key] was
  /// seen before, else by running it. Returns whether that was avoided.
  ///
  /// [key] is JSON and has to name everything the result depends on. Nothing
  /// is stored when [build] fails, and a cache that cannot be written only
  /// costs time.
  Future<bool> obtain(
    String kind,
    Object key,
    Directory target,
    Future<void> Function(Directory target) build,
  ) async {
    target.createSync(recursive: true);
    if (!enabled) {
      await build(target);
      return false;
    }
    final digest = sha256.convert(utf8.encode(jsonEncode([_format, key])));
    final entry = Directory(p.join(directory.path, '$kind-$digest'));
    if (_restore(entry, target)) return true;
    await build(target);
    try {
      _store(entry, target);
      _prune(kind);
    } on FileSystemException {
      // The result is there; it will be made again next time.
    }
    return false;
  }

  /// Copies [entry] to [target] if it is there and intact.
  bool _restore(Directory entry, Directory target) {
    final record = File(p.join(entry.path, _record));
    try {
      if (!record.existsSync()) return false;
      final files = (jsonDecode(record.readAsStringSync()) as Map)['files'];
      final contents = <String, File>{};
      for (final MapEntry(key: path, value: digest) in (files as Map).entries) {
        final file = File(p.join(entry.path, 'files', '$path'));
        if (digestOf(file) != digest) throw const FormatException();
        contents['$path'] = file;
      }
      contents.forEach((path, file) => _copy(file, p.join(target.path, path)));
      record.setLastModifiedSync(DateTime.now()); // used just now
      return true;
    } on Object catch (error) {
      if (error is! FormatException &&
          error is! FileSystemException &&
          error is! TypeError) {
        rethrow;
      }
      // Damaged, or being replaced by another build.
      _delete(entry);
      if (target.existsSync()) target.deleteSync(recursive: true);
      target.createSync(recursive: true);
      return false;
    }
  }

  void _store(Directory entry, Directory result) {
    final staged = Directory(p.join(directory.path, '.new-$pid-${_sequence++}'))
      ..createSync(recursive: true);
    try {
      final files = <String, String>{};
      for (final file
          in result.listSync(recursive: true).whereType<File>().toList()
            ..sort((a, b) => a.path.compareTo(b.path))) {
        final path = p.url.joinAll(
          p.split(p.relative(file.path, from: result.path)),
        );
        _copy(file, p.join(staged.path, 'files', path));
        files[path] = digestOf(file);
      }
      File(p.join(staged.path, _record))
          .writeAsStringSync(jsonEncode({'files': files}));
      staged.renameSync(entry.path);
    } on FileSystemException {
      // Another build may have stored the same result meanwhile.
      if (!entry.existsSync()) rethrow;
    } finally {
      _delete(staged);
    }
  }

  void _prune(String kind) {
    final now = DateTime.now();
    final entries = <(DateTime, Directory)>[];
    for (final folder in directory.listSync().whereType<Directory>()) {
      final name = p.basename(folder.path);
      if (name.startsWith('.new-')) {
        // Left by a build that was killed.
        if (now.difference(folder.statSync().changed).inHours >= 24) {
          _delete(folder);
        }
      } else if (name.startsWith('$kind-')) {
        final used = File(p.join(folder.path, _record)).statSync().modified;
        entries.add((used, folder));
      }
    }
    entries.sort((a, b) => b.$1.compareTo(a.$1));
    for (final (_, folder) in entries.skip(keep)) {
      _delete(folder);
    }
  }

  /// Deletes every entry.
  void clear() => _delete(directory);

  static void _delete(Directory folder) {
    try {
      if (folder.existsSync()) folder.deleteSync(recursive: true);
    } on FileSystemException {
      // In use by another build; pruned some other time.
    }
  }

  static void _copy(File file, String to) {
    Directory(p.dirname(to)).createSync(recursive: true);
    file.copySync(to);
  }
}

/// SHA-256 of [file], in hexadecimal.
String digestOf(File file) => '${sha256.convert(file.readAsBytesSync())}';

/// What the Dart compilers read for a project, as cache keys.
class SourceKeys {
  SourceKeys(this.project);

  final Project project;

  late final Map<String, ({Uri root, bool immutable})> _packages = () {
    final file = project.packageConfig.absolute;
    final config = jsonDecode(file.readAsStringSync()) as Map;
    final cache = config['pubCache'];
    final downloads = cache is! String
        ? null
        : '${cache.endsWith('/') ? cache : '$cache/'}'.toLowerCase();
    return {
      for (final package in (config['packages'] as List).cast<Map>())
        '${package['name']}': () {
          final uri = '${package['rootUri']}';
          final root = file.uri.resolve(uri.endsWith('/') ? uri : '$uri/');
          return (
            root: root,
            // Pub never changes what it downloaded, and the folder's name has
            // the version in it.
            immutable:
                downloads != null &&
                '$root'.toLowerCase().startsWith(downloads),
          );
        }(),
    };
  }();

  /// The SDK that compiles.
  late final String sdk = () {
    final dart = File(dartExecutable());
    final version = File(p.join(dart.parent.parent.path, 'version'));
    return version.existsSync()
        ? '${version.readAsStringSync().trim()} ${Platform.version.split(' ').last}'
        : Platform.version;
  }();

  /// Whether compiling the application can depend on files this class does
  /// not know: a package in a folder of its own that has a build hook.
  bool get hasLocalHooks => _packages.values.any(
    (package) =>
        !package.immutable &&
        Directory(p.join(package.root.toFilePath(), 'hook')).existsSync(),
  );

  /// Key of the packages [names], or of all of them.
  Map<String, Object> of([Iterable<String>? names]) => {
    for (final name in (names ?? _packages.keys).toList()..sort())
      if (_packages[name] case final package?)
        name: package.immutable
            ? '${package.root}'
            : _contentOf(Directory(package.root.toFilePath())),
  };

  /// [package] and everything it depends on.
  Set<String> closureOf(String package) {
    final found = <String>{};
    void visit(String name) {
      final root = _packages[name]?.root;
      if (root == null || !found.add(name)) return;
      final pubspec = File(p.join(root.toFilePath(), 'pubspec.yaml'));
      final yaml = loadYaml(pubspec.readAsStringSync());
      final dependencies = yaml is Map ? yaml['dependencies'] : null;
      if (dependencies is Map) dependencies.keys.cast<String>().forEach(visit);
    }

    visit(package);
    return found;
  }

  final Map<String, String> _contents = {};

  /// Digest of the Dart files in [folder], with their names, and its pubspec.
  String _contentOf(Directory folder) => _contents[folder.path] ??= () {
    final files = <String>[];
    void walk(Directory directory) {
      for (final entry in directory.listSync(followLinks: false)) {
        final name = p.basename(entry.path);
        if (entry is Directory) {
          if (!name.startsWith('.') &&
              name != 'build' &&
              name != 'node_modules' &&
              entry.path != project.output) {
            walk(entry);
          }
        } else if (name.endsWith('.dart') || name == 'pubspec.yaml') {
          files.add(entry.path);
        }
      }
    }

    walk(folder);
    files.sort();
    return '${sha256.convert(utf8.encode([
      for (final file in files) ...[p.relative(file, from: folder.path), digestOf(File(file))],
    ].join('\n')))}';
  }();
}
