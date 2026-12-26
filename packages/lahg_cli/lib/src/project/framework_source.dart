/// Where a new project gets the lahg packages from.
library;

import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import '../exit_codes.dart';
import '../sdk/sdk.dart';

/// The lahg packages this tool belongs to. They are not on pub.dev, so a new
/// project depends on them the way this tool was installed: from the same git
/// commit, from the same folder, or from the same SDK.
class FrameworkSource {
  const FrameworkSource.path(String this.packages)
    : commit = null,
      sdk = null,
      url = repository;

  const FrameworkSource.git(String this.commit, {this.url = repository})
    : packages = null,
      sdk = null;

  /// The packages of [sdk]. A project names the release in git, which is the
  /// same for everybody, and the folder in a file of its own.
  FrameworkSource.sdk(Sdk this.sdk)
    : packages = sdk.packages,
      commit = 'v${sdk.manifest.version}',
      url = repository;

  /// The `packages/` folder of a checkout or an SDK.
  final String? packages;

  /// The commit of a git installation, or the tag of a release.
  final String? commit;

  /// The SDK this tool is from, if any.
  final Sdk? sdk;

  /// The repository [commit] is in.
  final String url;

  static const String repository = 'https://github.com/lahgframework/lahg.git';

  /// Finds out how this tool was installed.
  static Future<FrameworkSource> detect() async {
    if (Sdk.detect() case final sdk?) return FrameworkSource.sdk(sdk);
    // `dart install` compiles the tool to
    // `<somewhere>/bundle/bin/lahg` and keeps the lock file next to `bundle`.
    final lock = File(
      p.join(
        p.dirname(p.dirname(p.dirname(Platform.resolvedExecutable))),
        'pubspec.lock',
      ),
    );
    if (lock.existsSync()) {
      final source = ofLock(lock.readAsStringSync());
      if (source != null) return source;
    }
    Uri? uri;
    try {
      uri = await Isolate.resolvePackageUri(
        Uri.parse('package:lahg_cli/lahg_cli.dart'),
      );
    } on UnsupportedError {
      // A compiled program knows no packages.
    }
    return of(uri == null ? null : p.dirname(p.dirname(p.fromUri(uri))));
  }

  /// The source `lahg_cli` has in the lock file [text], or `null`.
  static FrameworkSource? ofLock(String text) {
    final Object? lock;
    try {
      lock = loadYaml(text);
    } on YamlException {
      return null;
    }
    if (lock case {
      'packages': {
        'lahg_cli': {
          'source': 'git',
          'description': {
            'url': final String url,
            'resolved-ref': final String commit,
          },
        },
      },
    }) {
      // A password in the address is for this machine, not for a file that
      // gets committed.
      final address = Uri.tryParse(url);
      return FrameworkSource.git(
        commit,
        url: address == null || !address.userInfo.contains(':')
            ? url
            : '${address.replace(userInfo: '')}',
      );
    }
    if (lock
        case {
          'packages': {
            'lahg_cli': {
              'source': 'path',
              'description': {'path': final String path},
            },
          },
        }
        when _isPackages(p.dirname(path))) {
      return FrameworkSource.path(p.normalize(p.dirname(path)));
    }
    return null;
  }

  /// The source of the `lahg_cli` package in [folder].
  static FrameworkSource of(String? folder) {
    if (folder != null) {
      final packages = p.dirname(p.normalize(folder));
      // `<pub cache>/git/lahg-<commit>/packages/lahg_cli`
      final checkout = p.dirname(packages);
      final commit = RegExp(r'-([0-9a-f]{40})$')
          .firstMatch(p.basename(checkout))
          ?.group(1);
      if (commit != null && p.basename(p.dirname(checkout)) == 'git') {
        return FrameworkSource.git(commit);
      }
      if (_isPackages(packages)) return FrameworkSource.path(packages);
    }
    throw const CliException(
      'cannot tell where the lahg packages are',
      ExitCode.environment,
      hint: 'name a checkout of the lahg repository with --lahg-path',
    );
  }

  /// The checkout at [path], which may be its root or its `packages` folder.
  static FrameworkSource checkout(String path) {
    final folder = p.normalize(p.absolute(path));
    for (final candidate in [p.join(folder, 'packages'), folder]) {
      if (_isPackages(candidate)) return FrameworkSource.path(candidate);
    }
    throw CliException(
      '$path is not a checkout of the lahg repository',
      ExitCode.usage,
    );
  }

  static bool _isPackages(String folder) => [
    'lahg_server',
    'lahg_cli',
  ].every((name) => File(p.join(folder, name, 'pubspec.yaml')).existsSync());

  /// Files a project needs besides its `pubspec.yaml` to depend on
  /// [wanted] and what these need.
  Map<String, String> filesFor(Iterable<String> wanted) => {
    if (sdk case final sdk?) Sdk.overridesFile: sdk.overridesFor(wanted),
  };

  /// The pubspec lines for [package] in a project at [project].
  String dependency(String package, String project) {
    if (commit case final commit?) {
      return '  $package:\n'
          '    git:\n'
          '      url: $url\n'
          '      ref: $commit\n'
          '      path: packages/$package\n';
    }
    final target = p.join(packages!, package);
    // On Windows there is no relative path to another drive.
    final path = p.relative(target, from: project).replaceAll(r'\', '/');
    return "  $package:\n    path: '${path.replaceAll("'", "''")}'\n";
  }
}
