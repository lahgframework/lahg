/// Packs the lahg SDK for the platform this runs on.
///
/// ```bash
/// cd packages/lahg_cli
/// dart run tool/build_sdk.dart [--out <folder>]   # default: ../../build/sdk
/// ```
///
/// Writes `lahg-sdk-<version>-<platform>.tar.gz`, with the compiled `lahg`
/// command, all packages, the documentation and `sdk.json`, and next to it
/// `….sha256` in the format of `sha256sum`. The same source and the same Dart
/// give the same bytes, in whatever folder; on macOS all but `bin/lahg`, into
/// which Dart writes the random name of a temporary folder. Only files
/// git knows are packed.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:lahg_cli/src/project/compatibility.dart';
import 'package:lahg_cli/src/sdk/sdk_manifest.dart';
import 'package:lahg_cli/src/version.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

Future<void> main(List<String> arguments) async {
  final root = p.dirname(
    p.dirname(p.dirname(p.dirname(p.fromUri(Platform.script)))),
  );
  final String out;
  switch (arguments) {
    case []:
      out = p.join(root, 'build', 'sdk');
    case ['--out', final folder]:
      out = p.absolute(folder);
    default:
      stderr.writeln('usage: dart run tool/build_sdk.dart [--out <folder>]');
      exit(2);
  }
  try {
    stdout.writeln(await _build(root, out));
  } on _Failure catch (failure) {
    stderr.writeln(failure.message);
    exit(1);
  }
}

class _Failure implements Exception {
  _Failure(this.message);
  final String message;
}

/// Returns the path of the archive.
Future<String> _build(String root, String out) async {
  final work = Directory.systemTemp.createTempSync('lahg_sdk_');
  try {
    final files = <String, Uint8List>{
      ...await _program(root, work.path),
      ..._sources(root),
      'README.md': utf8.encode(_readme),
      'THIRD_PARTY_LICENSES': utf8.encode(_licenses(root)),
    };
    final paths = files.keys.toList()..sort();
    final manifest = SdkManifest(
      version: lahgCliVersion,
      platform: SdkManifest.currentPlatform,
      dart: _dartConstraint(root),
      packages: _versions(root),
      files: {
        for (final path in paths) path: '${sha256.convert(files[path]!)}',
      },
    );
    files[SdkManifest.fileName] = utf8.encode(
      '${const JsonEncoder.withIndent('  ').convert(manifest)}\n',
    );

    final name = 'lahg-sdk-$lahgCliVersion-${manifest.platform}.tar.gz';
    final folder = 'lahg-sdk-$lahgCliVersion';
    final archive = gzip.encode(
      _tar({
        for (final path in files.keys.toList()..sort())
          '$folder/$path': files[path]!,
      }),
    );
    Directory(out).createSync(recursive: true);
    final file = File(p.join(out, name))..writeAsBytesSync(archive);
    File('${file.path}.sha256')
        .writeAsStringSync('${sha256.convert(archive)}  $name\n');
    return file.path;
  } finally {
    work.deleteSync(recursive: true);
  }
}

/// `bin/lahg` and the libraries it loads from `lib/`.
Future<Map<String, Uint8List>> _program(String root, String work) async {
  final result = await Process.run(Platform.resolvedExecutable, [
    'build',
    'cli',
    '--target=lib/src/lahg.dart',
    '--output=$work',
  ], workingDirectory: p.join(root, 'packages', 'lahg_cli'));
  if (result.exitCode != 0) {
    throw _Failure('dart build cli failed:\n${result.stdout}${result.stderr}');
  }
  final bundle = p.join(work, 'bundle');
  return {
    for (final file in Directory(
      bundle,
    ).listSync(recursive: true).whereType<File>())
      p.relative(file.path, from: bundle).replaceAll(r'\', '/'): file
          .readAsBytesSync(),
  };
}

/// What git knows of the packages and the documentation, without tests.
Map<String, Uint8List> _sources(String root) {
  final result = Process.runSync(
    'git',
    ['ls-files', '-z', 'packages', 'docs', 'LICENSE'],
    workingDirectory: root,
    stdoutEncoding: utf8,
  );
  if (result.exitCode != 0) throw _Failure('git failed: ${result.stderr}');
  final paths = (result.stdout as String).split('\x00');
  if (!paths.contains('LICENSE')) throw _Failure('git knows no LICENSE');
  return {
    for (final path in paths)
      if (path.isNotEmpty && _isShipped(path))
        path: File(p.join(root, path)).readAsBytesSync(),
  };
}

/// The licenses of what is compiled into the program: they ask to be passed on
/// with it.
String _licenses(String root) {
  final home = p.join(root, 'packages', 'lahg_cli');
  final config = File(p.join(home, '.dart_tool', 'package_config.json'));
  final folders = {
    for (final package
        in (jsonDecode(config.readAsStringSync()) as Map)['packages'] as List)
      (package as Map)['name'] as String: p.fromUri(
        config.absolute.uri.resolve('${package['rootUri']}'),
      ),
  };
  final found = <String>{};
  final open = ['lahg_cli'];
  while (open.isNotEmpty) {
    final name = open.removeLast();
    if (!found.add(name)) continue;
    final pubspec = loadYaml(
      File(p.join(folders[name]!, 'pubspec.yaml')).readAsStringSync(),
    );
    if (pubspec case {'dependencies': final Map<Object?, Object?> more}) {
      open.addAll(more.keys.cast());
    }
  }
  String text(String name, String path) {
    final file = File(path);
    if (!file.existsSync()) throw _Failure('$name has no license: $path');
    final license = file.readAsStringSync().replaceAll('\r\n', '\n').trim();
    return '${'=' * 78}\n$name\n${'=' * 78}\n\n$license\n';
  }

  final sdk = p.dirname(p.dirname(Platform.resolvedExecutable));
  return [
    'The program in bin/ and the libraries in lib/ contain the following software.\n',
    text('Dart', p.join(sdk, 'LICENSE')),
    for (final name in found.difference(frameworkPackages).toList()..sort())
      text(name, p.join(folders[name]!, 'LICENSE')),
  ].join('\n');
}

bool _isShipped(String path) {
  final parts = path.split('/');
  if (parts.first != 'packages') return true;
  return !const {'test', 'tool'}.contains(parts[2]) &&
      parts.last != 'pubspec.lock';
}

Map<String, String> _versions(String root) {
  final names = [
    for (final folder in Directory(
      p.join(root, 'packages'),
    ).listSync().whereType<Directory>())
      if (File(p.join(folder.path, 'pubspec.yaml')).existsSync())
        p.basename(folder.path),
  ]..sort();
  if (names.toSet().difference(frameworkPackages).isNotEmpty ||
      names.length != frameworkPackages.length) {
    throw _Failure('frameworkPackages does not list what is in packages/');
  }
  return {
    for (final name in names)
      name:
          Compatibility.versionIn(p.join(root, 'packages', name)) ??
          (throw _Failure('$name has no version')),
  };
}

String _dartConstraint(String root) {
  final pubspec = loadYaml(
    File(p.join(root, 'packages', 'lahg_cli', 'pubspec.yaml'))
        .readAsStringSync(),
  );
  return ((pubspec as Map)['environment'] as Map)['sdk'] as String;
}

/// A tar archive (ustar) without anything that differs between two runs:
/// owner, time, order.
Uint8List _tar(Map<String, Uint8List> files) {
  final archive = BytesBuilder(copy: false);
  files.forEach((path, content) {
    final header = Uint8List(512);
    void text(int offset, int length, String value) {
      final bytes = utf8.encode(value);
      if (bytes.length > length) throw _Failure('too long for tar: $path');
      header.setAll(offset, bytes);
    }

    void octal(int offset, int length, int value) =>
        text(offset, length, value.toRadixString(8).padLeft(length - 1, '0'));

    // The name has two fields; a path is split at a slash.
    var split = 0;
    if (utf8.encode(path).length > 100) {
      split = path.indexOf('/', path.length - 101);
      if (split < 0) throw _Failure('too long for tar: $path');
      text(345, 155, path.substring(0, split));
      split++;
    }
    final isProgram = path.split('/')[1] == 'bin';
    text(0, 100, path.substring(split));
    octal(100, 8, isProgram ? 493 /* 0755 */ : 420 /* 0644 */);
    octal(108, 8, 0);
    octal(116, 8, 0);
    octal(124, 12, content.length);
    octal(136, 12, 946684800); // 2000-01-01: some programs dislike 1970
    text(148, 8, ' ' * 8);
    text(156, 1, '0');
    text(257, 6, 'ustar\x00');
    text(263, 2, '00');
    final sum = header.fold(0, (sum, byte) => sum + byte);
    text(148, 8, '${sum.toRadixString(8).padLeft(6, '0')}\x00 ');
    archive
      ..add(header)
      ..add(content)
      ..add(Uint8List(-content.length % 512));
  });
  archive.add(Uint8List(1024));
  return archive.takeBytes();
}

const _readme =
    '''
# LAHG SDK $lahgCliVersion

`bin/lahg` is the command, `packages/` what applications are made of, and `docs/` how all
of it works. It needs the Dart SDK (https://dart.dev/get-dart), version 3.14 or newer.

Add the `bin` folder to the `PATH`, then:

```console
lahg sdk verify
lahg create shop --template fullstack
cd shop
lahg dev
```

Go on with [docs/getting-started.md](docs/getting-started.md).

LAHG is under the MIT license, see `LICENSE`. The software in its program is listed in
`THIRD_PARTY_LICENSES`.
''';
