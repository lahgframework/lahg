/// Whether the lahg packages of a project and this tool fit together.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import '../version.dart';
import 'project.dart';

/// The packages that are released together, with one version.
const Set<String> frameworkPackages = {
  'lahg_auth',
  'lahg_cache',
  'lahg_cli',
  'lahg_compiler',
  'lahg_core',
  'lahg_database',
  'lahg_database_postgres',
  'lahg_db',
  'lahg_forms',
  'lahg_language_server',
  'lahg_render',
  'lahg_server',
  'lahg_session',
  'lahg_testing',
  'lahg_ui',
  'lahg_validation',
};

/// The versions of the framework in a project, compared.
///
/// The packages use each other's internal interfaces, and so does this tool.
/// Those change in minor versions, so `1.2` and `1.3` do not mix; `1.2.0` and
/// `1.2.1` do, although it is not what was tested.
class Compatibility {
  Compatibility(this.versions, {this.tool = lahgCliVersion});

  /// Reads the versions of what the last `dart pub get` installed.
  factory Compatibility.of(Project project) => Compatibility({
    for (final package in frameworkPackages)
      if (project.packageDirectory(package) case final folder?
          when Directory(folder).existsSync())
        package: ?versionIn(folder),
  });

  /// Versions by package; what is not installed is not here.
  final Map<String, String> versions;

  /// Version of this tool.
  final String tool;

  /// Why this cannot work, or `null`.
  String? get problem {
    final lines = {for (final version in versions.values) _line(version)};
    if (lines.length > 1) {
      return 'the lahg packages of the project have different versions: '
          '${_listed()}';
    }
    if (versions['lahg_cli'] case final own? when _line(own) != _line(tool)) {
      return 'the project uses lahg $own, and this is the tool of $tool';
    }
    return null;
  }

  /// What to do about [problem].
  String get hint => {for (final v in versions.values) _line(v)}.length > 1
      ? 'give all of them the same version in pubspec.yaml and run '
            '"dart pub get"'
      : 'run "dart run lahg_cli:lahg", which is the tool of the project, or '
            'install the same version';

  /// What was not tested together but may work, or `null`.
  String? get remark {
    if (problem != null) return null;
    if (versions.values.toSet().length > 1) {
      return 'the lahg packages of the project are not of one release: '
          '${_listed()}';
    }
    if (versions['lahg_cli'] case final own? when own != tool) {
      return 'the project uses lahg_cli $own, this is $tool';
    }
    return null;
  }

  /// `1.2.0 (lahg_core, lahg_server), 1.3.0 (lahg_auth)`
  String _listed() {
    final byVersion = <String, List<String>>{};
    for (final MapEntry(key: name, value: version) in versions.entries) {
      byVersion.putIfAbsent(version, () => []).add(name);
    }
    final all = byVersion.keys.toList()..sort();
    return [
      for (final version in all) '$version (${byVersion[version]!.join(', ')})',
    ].join(', ');
  }

  static String _line(String version) => version.split('.').take(2).join('.');

  /// The version the package in [folder] gives itself, or `null`.
  static String? versionIn(String folder) {
    try {
      final pubspec = loadYaml(
        File(p.join(folder, 'pubspec.yaml')).readAsStringSync(),
      );
      return pubspec is Map && pubspec['version'] is String
          ? pubspec['version'] as String
          : null;
    } on FileSystemException {
      return null;
    } on YamlException {
      return null;
    }
  }
}
