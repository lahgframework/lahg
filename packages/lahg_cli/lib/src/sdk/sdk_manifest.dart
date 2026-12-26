/// `sdk.json`: what an SDK archive consists of.
library;

import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../exit_codes.dart';

/// Version, platform, packages and checksums of an unpacked SDK.
class SdkManifest {
  const SdkManifest({
    required this.version,
    required this.platform,
    required this.dart,
    required this.packages,
    required this.files,
  });

  /// Reads the manifest of the SDK in [root].
  ///
  /// Throws a [CliException] when it is damaged or of another format.
  factory SdkManifest.read(String root) {
    Never invalid(String reason) => throw CliException(
      '${p.join(root, fileName)} $reason',
      ExitCode.environment,
      hint: 'unpack the lahg SDK again',
    );
    final Object? json;
    try {
      json = jsonDecode(File(p.join(root, fileName)).readAsStringSync());
    } on FileSystemException catch (error) {
      invalid('cannot be read: ${error.osError?.message ?? error.message}');
    } on FormatException {
      invalid('is not valid JSON');
    }
    if (json case {'format': final int other} when other != format) {
      invalid('has format $other, and this is a tool for format $format');
    }
    if (json
        case {
          'version': final String version,
          'platform': final String platform,
          'dart': final String dart,
          'packages': final Map<String, Object?> packages,
          'files': final Map<String, Object?> files,
        }
        when [
          ...packages.values,
          ...files.values,
        ].every((value) => value is String)) {
      return SdkManifest(
        version: version,
        platform: platform,
        dart: dart,
        packages: packages.cast(),
        files: files.cast(),
      );
    }
    invalid('is incomplete');
  }

  static const String fileName = 'sdk.json';

  /// Version of the layout of an SDK.
  static const int format = 1;

  final String version;

  /// Operating system and processor its program is for, such as `linux-x64`.
  final String platform;

  /// The versions of Dart it works with, as in a `pubspec.yaml`.
  final String dart;

  /// Versions of the packages by name.
  final Map<String, String> packages;

  /// SHA-256 of every file but this one, by path with `/`.
  final Map<String, String> files;

  /// The platform this program runs on.
  static String get currentPlatform => '${Abi.current()}'.replaceAll('_', '-');

  Map<String, Object?> toJson() => {
    'format': format,
    'version': version,
    'platform': platform,
    'dart': dart,
    'packages': packages,
    'files': files,
  };

  /// What is not as it was packed in the SDK in [root], one line each.
  List<String> damage(String root) {
    final problems = <String>[];
    for (final MapEntry(key: path, value: expected) in files.entries) {
      final file = File(p.join(root, path));
      if (!file.existsSync()) {
        problems.add('missing: $path');
      } else if ('${sha256.convert(file.readAsBytesSync())}' != expected) {
        problems.add('changed: $path');
      }
    }
    // A file too many can be imported, or take the place of another.
    for (final entity in Directory(
      root,
    ).listSync(recursive: true, followLinks: false)) {
      if (entity is Directory) continue;
      final path = p.relative(entity.path, from: root).replaceAll(r'\', '/');
      if (path != fileName && !files.containsKey(path)) {
        problems.add('not part of it: $path');
      }
    }
    return problems..sort();
  }
}
