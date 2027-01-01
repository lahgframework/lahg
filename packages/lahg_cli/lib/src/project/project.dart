/// A lahg application on disk.
library;

import 'dart:convert';
import 'dart:io';

import 'package:lahg_core/lahg_core.dart';
import 'package:lahg_language_server/analysis.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import '../config/project_config.dart';
import '../exit_codes.dart';
import 'compatibility.dart';

/// An application: a folder whose `pubspec.yaml` depends on `lahg_server`.
class Project {
  Project._(
    this.directory,
    this.name,
    this.config,
    this.dependencies,
    this.releases,
  );

  /// Absolute, normalized path of the folder.
  final String directory;

  final String name;
  final ProjectConfig config;

  /// Names of all direct and development dependencies.
  final Set<String> dependencies;

  /// The version of each dependency that `pubspec.yaml` takes from the tag of
  /// a release: `ref: v2.4.0`.
  final Map<String, String> releases;

  /// The project [from] is in: the nearest folder upwards with a
  /// `pubspec.yaml`. `null` when there is none.
  static String? findDirectory(String from) {
    var folder = p.normalize(p.absolute(from));
    while (!File(p.join(folder, 'pubspec.yaml')).existsSync()) {
      final parent = p.dirname(folder);
      if (parent == folder) return null;
      folder = parent;
    }
    return folder;
  }

  /// Opens the project around [from], with [environment] applied.
  ///
  /// Throws a [CliException] when there is none or it is not valid.
  static Project open(
    String from, {
    Map<String, String> environment = const {},
  }) {
    final directory = findDirectory(from);
    if (directory == null) {
      throw CliException(
        'no lahg project in ${p.normalize(p.absolute(from))} or above it',
        ExitCode.configuration,
        hint: 'run "lahg create <name>" to start one',
      );
    }
    return load(directory, environment: environment);
  }

  /// Reads the project in [directory].
  static Project load(
    String directory, {
    Map<String, String> environment = const {},
  }) {
    Never invalid(String message, {String? hint}) =>
        throw CliException(message, ExitCode.configuration, hint: hint);

    final Object? pubspec;
    try {
      pubspec = loadYaml(
        File(p.join(directory, 'pubspec.yaml')).readAsStringSync(),
      );
    } on YamlException catch (error) {
      final line = error.span?.start.line;
      invalid(
        'pubspec.yaml${line == null ? '' : ' (line ${line + 1})'} is not '
        'valid YAML: ${error.message}',
      );
    } on FileSystemException catch (error) {
      invalid('pubspec.yaml cannot be read: ${error.message}');
    }
    if (pubspec is! YamlMap || pubspec['name'] is! String) {
      invalid('pubspec.yaml has no name');
    }
    final dependencies = {
      for (final section in ['dependencies', 'dev_dependencies'])
        if (pubspec[section] case final YamlMap map) ...map.keys.cast<String>(),
    };
    final releases = {
      for (final section in ['dependencies', 'dev_dependencies'])
        if (pubspec[section] case final YamlMap map)
          for (final entry in map.entries)
            if (entry.value case {'git': {'ref': final String ref}})
              '${entry.key}': ?RegExp(r'^v(\d+\.\d+\.\d+\S*)$')
                  .firstMatch(ref)?[1],
    };
    if (!dependencies.contains('lahg_server')) {
      invalid(
        '${pubspec['name']} is not a lahg application: its pubspec.yaml does '
        'not depend on lahg_server',
        hint: 'change to the folder of one, or run "lahg create <name>"',
      );
    }
    final ProjectConfig config;
    try {
      config = ProjectConfig.parse(pubspec['lahg'])
          .withEnvironment(environment);
    } on ConfigurationError catch (error) {
      invalid(error.message);
    }
    return Project._(
      directory,
      pubspec['name'] as String,
      config,
      dependencies,
      releases,
    );
  }

  /// This project with another configuration.
  Project withConfig(ProjectConfig config) =>
      Project._(directory, name, config, dependencies, releases);

  /// Absolute path of [relative], a path in the project.
  String path(String relative) => p.normalize(p.join(directory, relative));

  /// Folder the application's files are served from.
  String get root => path(config.root);
  String get views => p.normalize(p.join(root, config.views));
  String get public => p.normalize(p.join(root, config.public));
  String get entry => path(config.entry);
  String get output => path(config.output);

  /// Folder for generated files. Nothing in it is worth keeping.
  String get workspace => path('.dart_tool/lahg');

  File get packageConfig => File(path('.dart_tool/package_config.json'));

  /// [absolute] as shown to people: relative to the project, with `/`.
  String display(String absolute) {
    final path = p.normalize(absolute);
    if (!p.isWithin(directory, path)) return path.replaceAll(r'\', '/');
    return p.relative(path, from: directory).replaceAll(r'\', '/');
  }

  /// Verifies what running or building needs beyond a valid configuration.
  void checkRunnable({void Function(String remark)? onRemark}) {
    if (!File(entry).existsSync()) {
      throw CliException(
        'the entry point ${config.entry} does not exist',
        ExitCode.configuration,
        hint: 'set "entry" in the lahg section of pubspec.yaml',
      );
    }
    for (final (key, path) in [
      ('root', root),
      ('views', views),
      ('public', public),
    ]) {
      if (config.declared.contains(key) && !Directory(path).existsSync()) {
        throw CliException(
          'the $key folder ${display(path)} does not exist',
          ExitCode.configuration,
          hint:
              'create it, or change "$key" in the lahg section of '
              'pubspec.yaml',
        );
      }
    }
    if (!packageConfig.existsSync()) {
      throw const CliException(
        'the dependencies are not installed',
        ExitCode.environment,
        hint: 'run "dart pub get"',
      );
    }
    final compatibility = Compatibility.of(this);
    if (compatibility.remark case final remark?) onRemark?.call(remark);
    if (compatibility.problem case final problem?) {
      throw CliException(
        problem,
        ExitCode.environment,
        hint: compatibility.hint,
      );
    }
  }

  /// Folder of the dependency [package], or `null` when the last `pub get`
  /// did not install it.
  String? packageDirectory(String package) {
    try {
      final config = jsonDecode(packageConfig.readAsStringSync());
      for (final entry in (config as Map)['packages'] as List) {
        if ((entry as Map)['name'] != package) continue;
        final uri = packageConfig.absolute.uri.resolve(
          '${entry['rootUri']}'.endsWith('/')
              ? '${entry['rootUri']}'
              : '${entry['rootUri']}/',
        );
        return p.normalize(uri.toFilePath());
      }
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
    return null;
  }

  /// [packageDirectory], or a [CliException] saying how to install it.
  String requirePackage(String package) =>
      packageDirectory(package) ??
      (throw CliException(
        'the package $package is not installed in this project',
        ExitCode.environment,
        hint: package == 'lahg_cli'
            ? 'add lahg_cli to dev_dependencies and run "dart pub get"'
            : 'run "dart pub get"',
      ));

  // -------------------------------------------------------------------------
  // Source files
  // -------------------------------------------------------------------------

  /// Folders that never hold the application's own source, whatever their
  /// place: caches, version control, build output.
  bool isIgnored(String absolute) {
    final path = p.normalize(absolute);
    if (path == output || p.isWithin(output, path)) return true;
    if (!p.isWithin(directory, path)) {
      return p
          .split(path)
          .any((s) => s == '.dart_tool' || s == '.git' || s == 'node_modules');
    }
    final segments = p.split(p.relative(path, from: directory));
    return segments.first == 'build' ||
        segments.any((s) => s.startsWith('.') || s == 'node_modules');
  }

  /// Files below [folder] that belong to the application, sorted.
  List<String> filesIn(String folder) {
    final files = <String>[];
    void walk(Directory directory) {
      final List<FileSystemEntity> entries;
      try {
        entries = directory.listSync(followLinks: false);
      } on FileSystemException {
        return;
      }
      for (final entry in entries) {
        if (isIgnored(entry.path)) continue;
        if (entry is File) files.add(p.normalize(entry.path));
        if (entry is Directory) walk(entry);
      }
    }

    walk(Directory(folder));
    return files..sort();
  }

  /// Whether [path] is a module the compiler reads.
  static bool isModule(String path) =>
      p.extension(path).toLowerCase() == '.lah';

  /// Every `.lah` file of the application, static files aside.
  List<String> get modules => [
    for (final file in filesIn(root))
      if (isModule(file) && !p.isWithin(public, file)) file,
  ];

  /// Whether the module [path] is reachable by its own URL.
  bool isPage(String path) => isModule(path) && isPagePlace(path);

  /// Whether a module at [path] would be reachable by its own URL.
  bool isPagePlace(String path) =>
      p.isWithin(views, path) &&
      !p.split(p.relative(path, from: views)).any((s) => s.startsWith('_'));

  /// A checker for the application's modules.
  LahgProject analyzer() => LahgProject(Directory(root));
}
