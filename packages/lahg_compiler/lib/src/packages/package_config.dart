/// Dart's `.dart_tool/package_config.json` — the file that turns a package
/// name into the directory it lives in.
///
/// The lahg compiler resolves `package:` module specifiers against it, the
/// same way the Dart toolchain resolves `package:` URIs, so a `.lah` package
/// installed with `pub get` is importable without any extra wiring:
///
/// ```lahg
/// import Badge from 'package:lahg_ui/badge.lah';
/// ```
///
/// This module deliberately only answers one question — *where is package
/// X?* The grammar of a specifier, the `lib/` convention and the guard that
/// keeps a specifier from climbing out of a package all live in the single
/// specifier resolver (`LahgRuntime._resolveSpecifier`), so every import
/// path in the framework is decided in exactly one place.
library;

import 'dart:convert';
import 'dart:io';

/// The parsed `package_config.json` that governs an application root.
class PackageConfig {
  PackageConfig._(this.path, this._libDirs);

  /// Absolute path of the file this instance was read from (used in error
  /// messages, so a broken or stale config is easy to find).
  final String path;

  /// Package name -> the directory `package:<name>/...` resolves against,
  /// i.e. `rootUri` + `packageUri` (usually `<package>/lib`).
  ///
  /// Stored verbatim: the resolver normalises the joined candidate, so `..`
  /// segments are collapsed *before* the escape guard compares it against
  /// the package root.
  final Map<String, String> _libDirs;

  /// The directory `package:<name>/...` resolves against, or `null` when the
  /// package is not listed in this config.
  String? libDirOf(String name) => _libDirs[name];

  /// Every listed package: name -> the directory its specifiers resolve
  /// against. Unmodifiable — a config is a snapshot of `pub get`.
  Map<String, String> get libDirs => Map<String, String>.unmodifiable(_libDirs);

  /// The config file governing [searchRoot], found by walking up the
  /// directory tree (`<dir>/.dart_tool/package_config.json`), or `null` when
  /// no ancestor of [searchRoot] carries one.
  ///
  /// Throws [FormatException] when a config found on the way up cannot be
  /// parsed: a broken config is a hard error, never a silent downgrade to
  /// relative-only resolution.
  static PackageConfig? find(Directory searchRoot) {
    var dir = searchRoot.absolute;
    while (true) {
      final file = File(
        '${dir.path}${Platform.pathSeparator}.dart_tool'
        '${Platform.pathSeparator}package_config.json',
      );
      if (file.existsSync()) return read(file);
      final parent = dir.parent;
      if (parent.path == dir.path) return null;
      dir = parent;
    }
  }

  /// Parses [file] as `package_config.json`.
  ///
  /// Throws [FormatException] with the offending path when the file is not
  /// valid JSON or does not carry a usable `packages` list.
  static PackageConfig read(File file) {
    final Object? decoded;
    try {
      decoded = jsonDecode(file.readAsStringSync());
    } on FormatException catch (error) {
      throw FormatException(
        'invalid package_config.json (${file.path}): ${error.message}',
      );
    } on FileSystemException catch (error) {
      throw FormatException(
        'unreadable package_config.json (${file.path}): ${error.message}',
      );
    }

    if (decoded is! Map<String, Object?>) {
      throw FormatException(
        'invalid package_config.json (${file.path}): expected a JSON object',
      );
    }
    final entries = decoded['packages'];
    if (entries is! List) {
      throw FormatException(
        'invalid package_config.json (${file.path}): missing "packages"',
      );
    }

    final configDir = file.parent;
    final libDirs = <String, String>{};
    for (final entry in entries) {
      if (entry is! Map) continue;
      final name = entry['name'];
      final rootUri = entry['rootUri'];
      if (name is! String || name.isEmpty || rootUri is! String) continue;
      final packageUri = entry['packageUri'];
      libDirs[name] =
          '${_resolveRootUri(rootUri, configDir)}/${packageUri is String ? packageUri : 'lib/'}';
    }
    return PackageConfig._(file.absolute.path, libDirs);
  }

  /// `rootUri` is relative to the config file's directory (`.dart_tool/`),
  /// or an absolute `file:` URI — both land on a filesystem path here.
  static String _resolveRootUri(String value, Directory configDir) {
    if (value.startsWith('file:')) {
      final uri = Uri.tryParse(value);
      if (uri != null) return uri.toFilePath();
    }
    // A Windows drive path (`C:\pkg`) parses as a URI whose scheme is "c",
    // so it has to be recognised before it is treated as relative.
    if (RegExp(r'^[a-zA-Z]:[\\/]').hasMatch(value)) return value;
    return '${configDir.path}${Platform.pathSeparator}$value';
  }
}
