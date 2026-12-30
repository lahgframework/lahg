/// Whether the lahg packages of a project and this tool fit together.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import '../sdk/sdk.dart';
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
  'lahg_dom',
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
  Compatibility(
    this.versions, {
    this.tool = lahgCliVersion,
    this.releases = const {},
    this.isOverridden = false,
  });

  /// Reads the versions of what the last `dart pub get` installed.
  factory Compatibility.of(Project project) => Compatibility(
    {
      for (final package in frameworkPackages)
        if (project.packageDirectory(package) case final folder?
            when Directory(folder).existsSync())
          package: ?versionIn(folder),
    },
    releases: project.releases,
    isOverridden: File(project.path(Sdk.overridesFile)).existsSync(),
  );

  /// Versions by package; what is not installed is not here.
  final Map<String, String> versions;

  /// The versions `pubspec.yaml` names. An SDK takes the place of them on one
  /// computer; everywhere else they are what the project gets.
  final Map<String, String> releases;

  /// Whether the project has a `pubspec_overrides.yaml`.
  final bool isOverridden;

  /// Version of this tool.
  final String tool;

  /// Why this cannot work, or `null`.
  String? get problem {
    final lines = {for (final version in versions.values) _line(version)};
    if (lines.length > 1) {
      return 'the lahg packages of the project have different versions: '
          '${_listed(versions)}';
    }
    if (versions['lahg_cli'] case final own? when _line(own) != _line(tool)) {
      return 'the project uses lahg $own, and this is the tool of $tool';
    }
    return _elsewhere((named, installed) => _line(named) != _line(installed));
  }

  /// Says for which packages `pubspec.yaml` names a version that [differs]
  /// from the installed one, if any.
  String? _elsewhere(bool Function(String named, String installed) differs) {
    final other = {
      for (final MapEntry(key: name, value: named) in releases.entries)
        if (versions[name] case final installed? when differs(named, installed))
          name: named,
    };
    if (other.isEmpty) return null;
    return 'pubspec.yaml names lahg ${_listed(other)}, and '
        '${versions[other.keys.first]} is installed';
  }

  /// What to do about [problem].
  String get hint {
    if ({for (final v in versions.values) _line(v)}.length > 1) {
      return 'give all of them the same version in pubspec.yaml and run '
          '"dart pub get"';
    }
    if (versions['lahg_cli'] case final own? when _line(own) != _line(tool)) {
      return 'run "dart run lahg_cli:lahg", which is the tool of the project, '
          'or install the same version';
    }
    return isOverridden
        ? 'write "ref: v$tool" in pubspec.yaml, which is what everybody else '
              'gets, or delete ${Sdk.overridesFile} and install the lahg that '
              'pubspec.yaml names'
        : 'run "dart pub get"';
  }

  /// What was not tested together but may work, or `null`.
  String? get remark {
    if (problem != null) return null;
    if (versions.values.toSet().length > 1) {
      return 'the lahg packages of the project are not of one release: '
          '${_listed(versions)}';
    }
    if (versions['lahg_cli'] case final own? when own != tool) {
      return 'the project uses lahg_cli $own, this is $tool';
    }
    return _elsewhere((named, installed) => named != installed);
  }

  /// `1.2.0 (lahg_core, lahg_server), 1.3.0 (lahg_auth)`
  static String _listed(Map<String, String> versions) {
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
