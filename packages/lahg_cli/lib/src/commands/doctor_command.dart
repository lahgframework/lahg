library;

import 'dart:io';

import 'package:lahg_server/host.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import '../exit_codes.dart';
import '../process/dart.dart';
import '../project/module_check.dart';
import '../project/project.dart';
import '../version.dart';
import 'command.dart';

enum _Status { pass, warn, fail, info }

/// Looks, and changes nothing: no file is written, no package fetched.
class DoctorCommand extends LahgCommand {
  DoctorCommand(super.context);

  /// The oldest SDK the lahg packages work with.
  static const (int, int) minimumSdk = (3, 14);

  @override
  String get name => 'doctor';

  @override
  String get description =>
      'Check the installation and the project, and say what to fix.';

  final Map<_Status, int> _counts = {};
  int _code = ExitCode.success;

  @override
  Future<int> run() async {
    expectNoArguments();
    _title('Installation');
    await _checkSdk();
    _say(_Status.pass, 'lahg $lahgCliVersion');

    _title('\nProject');
    final directory = Project.findDirectory(context.directory);
    if (directory == null) {
      _say(_Status.info, 'not in a project, so there is nothing more to check');
    } else {
      await _checkProject();
    }

    final failures = _counts[_Status.fail] ?? 0;
    final warnings = _counts[_Status.warn] ?? 0;
    _title(
      failures + warnings == 0
          ? '\nEverything is in order.'
          : '\n$failures to fix, $warnings to look at.',
    );
    return _code;
  }

  void _title(String text) {
    if (!logger.isQuiet) logger.write(text);
  }

  void _say(_Status status, String what, {String? fix, int code = 0}) {
    _counts.update(status, (n) => n + 1, ifAbsent: () => 1);
    if (status == _Status.fail && _code == ExitCode.success) _code = code;
    if (logger.isQuiet && status != _Status.warn && status != _Status.fail) {
      return;
    }
    final (label, color) = switch (status) {
      _Status.pass => ('[PASS]', 32),
      _Status.warn => ('[WARN]', 33),
      _Status.fail => ('[FAIL]', 31),
      _Status.info => ('[INFO]', 36),
    };
    logger.write('${logger.paint(label, color)} $what');
    if (fix != null) logger.write('       $fix');
  }

  Future<void> _checkSdk() async {
    try {
      final result = await runDart(['--version'], directory: context.directory);
      final version = RegExp(r'(\d+)\.(\d+)\.\d+\S*').firstMatch(result.output);
      if (result.exitCode != 0 || version == null) {
        _say(
          _Status.fail,
          'the Dart SDK does not answer',
          fix: 'Install it again: https://dart.dev/get-dart',
          code: ExitCode.environment,
        );
        return;
      }
      final (major, minor) = (
        int.parse(version.group(1)!),
        int.parse(version.group(2)!),
      );
      final fits = major == minimumSdk.$1 && minor >= minimumSdk.$2;
      _say(
        fits ? _Status.pass : _Status.fail,
        'Dart SDK ${version.group(0)}',
        fix: fits
            ? null
            : 'lahg needs ${minimumSdk.$1}.${minimumSdk.$2} or newer, below '
                  '${minimumSdk.$1 + 1}.0.',
        code: ExitCode.environment,
      );
    } on CliException catch (error) {
      _say(_Status.fail, error.message, fix: error.hint, code: error.exitCode);
    }
  }

  Future<void> _checkProject() async {
    final Project project;
    try {
      project = context.project();
    } on CliException catch (error) {
      _say(_Status.fail, error.message, fix: error.hint, code: error.exitCode);
      return;
    }
    _say(_Status.pass, '${project.name} in ${project.directory}');
    if (!_checkDependencies(project)) return;
    try {
      project.checkRunnable();
      _say(
        _Status.pass,
        'the configuration is valid (${project.config.entry})',
      );
    } on CliException catch (error) {
      _say(_Status.fail, error.message, fix: error.hint, code: error.exitCode);
    }
    _checkModules(project);
    await _checkPort(project);
    _checkBuild(project);
  }

  /// Whether the packages are there; without them little else can be checked.
  bool _checkDependencies(Project project) {
    final config = project.packageConfig;
    if (!config.existsSync()) {
      _say(
        _Status.fail,
        'the dependencies are not installed',
        fix: 'Run "dart pub get".',
        code: ExitCode.environment,
      );
      return false;
    }
    final pubspec = File(project.path('pubspec.yaml'));
    if (pubspec.lastModifiedSync().isAfter(config.lastModifiedSync())) {
      _say(
        _Status.warn,
        'pubspec.yaml changed after the dependencies were installed',
        fix: 'Run "dart pub get".',
      );
    }
    var complete = true;
    for (final (package, purpose) in const [
      ('lahg_compiler', 'compiler'),
      ('lahg_server', 'server'),
      ('lahg_render', 'browser runtime'),
      ('lahg_cli', 'development tools'),
    ]) {
      final folder = project.packageDirectory(package);
      if (folder == null || !Directory(folder).existsSync()) {
        complete = false;
        _say(
          _Status.fail,
          'the $purpose ($package) is not installed',
          fix: folder != null
              ? 'Its folder $folder is gone; run "dart pub get".'
              : package == 'lahg_cli' || package == 'lahg_render'
              ? 'Add lahg_cli to dev_dependencies and run "dart pub get".'
              : 'Run "dart pub get".',
          code: ExitCode.environment,
        );
        continue;
      }
      final version = _versionIn(folder);
      if (package == 'lahg_cli' && version != lahgCliVersion) {
        _say(
          _Status.warn,
          'the project uses lahg_cli $version, this is $lahgCliVersion',
          fix: 'Run "dart run lahg_cli:lahg", or install the same version.',
        );
      } else {
        _say(_Status.pass, '$purpose: $package $version');
      }
    }
    if (!project.dependencies.contains('test')) {
      _say(
        _Status.warn,
        '"lahg test" needs package:test',
        fix: 'Run "dart pub add dev:test".',
      );
    }
    return complete;
  }

  static String? _versionIn(String folder) {
    try {
      final yaml = loadYaml(
        File(p.join(folder, 'pubspec.yaml')).readAsStringSync(),
      );
      return (yaml as YamlMap)['version'] as String?;
    } on Exception {
      return null;
    } on TypeError {
      return null;
    }
  }

  void _checkModules(Project project) {
    final problems = ModuleCheck(project).run();
    final errors = problems.where((problem) => problem.isError).length;
    final warnings = problems.length - errors;
    final count = project.modules.length;
    if (errors > 0) {
      _say(
        _Status.fail,
        '$errors errors in $count .lah, .jsx and .html files',
        fix: 'Run "lahg analyze" to see them.',
        code: ExitCode.compilation,
      );
    } else if (warnings > 0) {
      _say(
        _Status.warn,
        '$warnings warnings in $count .lah, .jsx and .html files',
        fix: 'Run "lahg analyze" to see them.',
      );
    } else {
      _say(_Status.pass, '$count .lah, .jsx and .html files without problems');
    }
  }

  Future<void> _checkPort(Project project) async {
    final port = project.config.port;
    if (port == null || port == 0) return;
    try {
      final socket = await ServerSocket.bind(
        project.config.host ?? '127.0.0.1',
        port,
      );
      await socket.close();
      _say(_Status.pass, 'port $port is free');
    } on SocketException {
      _say(
        _Status.warn,
        'port $port is in use, perhaps by this application',
        fix: 'If not, choose another one with --port.',
      );
    }
  }

  void _checkBuild(Project project) {
    final built = File(p.join(project.output, BundleManifest.fileName))
        .existsSync();
    _say(
      _Status.info,
      built
          ? 'built into ${project.display(project.output)}'
          : 'not built for production yet ("lahg build")',
    );
  }
}
