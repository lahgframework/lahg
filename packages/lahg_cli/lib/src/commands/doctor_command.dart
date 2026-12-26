library;

import 'dart:io';

import 'package:lahg_server/host.dart';
import 'package:path/path.dart' as p;

import '../exit_codes.dart';
import '../process/dart.dart';
import '../project/compatibility.dart';
import '../project/module_check.dart';
import '../project/project.dart';
import '../sdk/sdk.dart';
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
    try {
      if (Sdk.detect() case final sdk?) {
        _say(_Status.pass, 'lahg SDK ${sdk.manifest.version} in ${sdk.root}');
      }
    } on CliException catch (error) {
      _say(_Status.fail, error.message, fix: error.hint, code: error.exitCode);
    }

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
      dartExecutable(); // says how to get one
      final version = await dartVersion(directory: context.directory);
      if (version == null) {
        _say(
          _Status.fail,
          'the Dart SDK does not answer',
          fix: 'Install it again: https://dart.dev/get-dart',
          code: ExitCode.environment,
        );
        return;
      }
      final [major, minor, ...] = [
        for (final part in version.split('.').take(2)) int.parse(part),
      ];
      final fits = major == minimumSdk.$1 && minor >= minimumSdk.$2;
      _say(
        fits ? _Status.pass : _Status.fail,
        'Dart SDK $version',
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
    // Clocks get set back a little, in virtual machines all the time, and some
    // file systems only keep every other second.
    final installed = config.lastModifiedSync().add(const Duration(seconds: 3));
    if (pubspec.lastModifiedSync().isAfter(installed)) {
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
      _say(
        _Status.pass,
        '$purpose: $package ${Compatibility.versionIn(folder)}',
      );
    }
    final compatibility = Compatibility.of(project);
    if (compatibility.problem case final problem?) {
      complete = false;
      _say(
        _Status.fail,
        problem,
        fix: 'To fix it, ${compatibility.hint}.',
        code: ExitCode.environment,
      );
    } else if (compatibility.remark case final remark?) {
      _say(
        _Status.warn,
        remark,
        fix: 'Use one version of everything; that is what is tested.',
      );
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
