/// `lahg build`: an application as a folder that runs without the Dart SDK.
library;

import 'dart:convert';
import 'dart:io';

import 'package:lahg_compiler/lahg_compiler.dart'
    show LahgRuntime, PackageConfig;
import 'package:lahg_server/host.dart';
import 'package:lahg_server/lahg_server.dart' show Lahg;
import 'package:path/path.dart' as p;

import '../development/app_process.dart' show writeIfChanged;
import '../diagnostics/dart_errors.dart';
import '../diagnostics/problem.dart';
import '../exit_codes.dart';
import '../logging/logger.dart';
import '../process/dart.dart';
import '../project/module_check.dart';
import '../project/project.dart';
import 'browser_assets.dart';

/// What a build produced.
typedef BuildReport = ({int pages, int files, int bytes, Duration elapsed});

/// Builds [project] into its output folder:
///
/// ```text
/// build/
///   lahg.json        what is here; `lahg start` reads it
///   lahg.js          browser runtime, when there are pages
///   bin/server[.exe] the application, compiled
///   lib/             native libraries it needs, if any
///   app/             pages, components, styles and static files
/// ```
///
/// Pages are rendered on the server when they are asked for, so their source
/// is part of the output — never of what is sent to browsers. The output is
/// put in place as a whole: a build that fails leaves the previous one alone.
class Builder {
  Builder(this.project, this.logger);

  final Project project;
  final Logger logger;

  /// Folder of imported `.lah` packages inside `app/`. The leading dot keeps
  /// the server from serving it.
  static const String _packages = '.lahg/packages';

  Future<BuildReport> run() async {
    final watch = Stopwatch()..start();
    project.checkRunnable();
    _checkOutput();

    logger.info('checking ${project.name}');
    final check = ModuleCheck(project);
    _report(check.run(), 'pages');
    final pages = project.modules.where(project.isPage).length;

    logger.info('compiling');
    final stage = Directory(p.join(project.workspace, 'stage'));
    final bundle = Directory(p.join(project.workspace, 'bundle'));
    _remove(stage);
    _remove(bundle);
    try {
      final runtime = project.modules.isEmpty
          ? Future<File?>.value()
          : buildClientRuntime(project);
      runtime.ignore(); // awaited below; the other failure may come first
      await _compile(bundle);
      final script = await runtime;

      stage.createSync(recursive: true);
      _copyTree(p.join(bundle.path, 'bundle'), stage.path);
      Directory(p.join(stage.path, 'app')).createSync();
      _copySources(check, p.join(stage.path, 'app'));
      _copyStatic(p.join(stage.path, 'app'));
      if (script != null) script.copySync(p.join(stage.path, 'lahg.js'));
      final executable = Platform.isWindows ? 'server.exe' : 'server';
      File(p.join(stage.path, BundleManifest.fileName)).writeAsStringSync(
        '${const JsonEncoder.withIndent('  ').convert(BundleManifest(name: project.name, executable: 'bin/$executable', root: 'app', clientRuntime: script == null ? null : 'lahg.js', host: project.config.declared.contains('host') ? project.config.host : null, port: project.config.declared.contains('port') ? project.config.port : null).toJson())}\n',
      );
      _putInPlace(stage);
    } finally {
      _remove(stage);
      _remove(bundle);
    }

    final files = Directory(project.output)
        .listSync(recursive: true)
        .whereType<File>()
        .toList();
    return (
      pages: pages,
      files: files.length,
      bytes: files.fold(0, (sum, file) => sum + file.lengthSync()),
      elapsed: watch.elapsed,
    );
  }

  void _report(List<Problem> problems, String what) {
    for (final problem in problems) {
      problem.log(logger);
    }
    final errors = problems.where((problem) => problem.isError).length;
    if (errors > 0) {
      throw CliException(
        errors == 1
            ? '1 problem in the $what'
            : '$errors problems in the $what',
        ExitCode.compilation,
      );
    }
    if (project.config.strict && problems.isNotEmpty) {
      throw CliException(
        '${problems.length} warnings in the $what, which "strict" forbids',
        ExitCode.compilation,
      );
    }
  }

  /// Only a folder made by an earlier build may be replaced.
  void _checkOutput() {
    final output = Directory(project.output);
    if (!output.existsSync() ||
        File(p.join(output.path, BundleManifest.fileName)).existsSync() ||
        output.listSync().isEmpty) {
      return;
    }
    throw CliException(
      'the output folder ${project.display(output.path)} exists and was not '
      'made by "lahg build", so it is not replaced',
      ExitCode.failure,
      hint: 'delete it, or choose another one with --out-dir',
    );
  }

  Future<void> _compile(Directory bundle) async {
    final wrapper = File(p.join(project.workspace, 'server.dart'));
    final entry = p
        .relative(project.entry, from: project.workspace)
        .replaceAll(r'\', '/');
    writeIfChanged(
      wrapper,
      '// Generated by "lahg build".\n'
      "import 'package:lahg_server/host.dart';\n\n"
      "import '$entry' as app;\n\n"
      'Future<void> main(List<String> arguments) =>\n'
      '    runBundle(app.main, arguments);\n',
    );
    final result = await runDart([
      'build',
      'cli',
      '--target=${wrapper.path}',
      '--output=${bundle.path}',
    ], directory: project.directory);
    logger.debug(result.output);
    if (result.exitCode == 0) return;
    final problems = dartProblems(
      result.output,
      directory: project.directory,
      display: project.display,
      packageDirectory: project.packageDirectory,
    );
    if (problems.isEmpty) {
      throw CliException(
        'the application does not compile:\n${result.output.trim()}',
        ExitCode.compilation,
      );
    }
    _report(problems, 'Dart code');
  }

  /// Copies every module and imported stylesheet.
  void _copySources(ModuleCheck check, String app) {
    final root = LahgRuntime.normalizePath(project.root);
    final packages = <String, String>{};
    final config = project.packageConfig.existsSync()
        ? PackageConfig.read(project.packageConfig)
        : null;
    for (final file in check.allFiles.toList()..sort()) {
      if (file.startsWith('$root/')) {
        _copy(file, p.join(app, file.substring(root.length + 1)));
        continue;
      }
      final package = config?.libDirs.entries
          .map((e) => (e.key, LahgRuntime.normalizePath(e.value)))
          .where((e) => file.startsWith('${e.$2}/'))
          .firstOrNull;
      if (package == null) {
        throw CliException(
          '$file is imported but lies outside of the application root '
          '${project.display(project.root)}',
          ExitCode.compilation,
          hint: 'move it into the application, or import it from a package',
        );
      }
      final (name, folder) = package;
      packages[name] = '$_packages/$name';
      _copy(
        file,
        p.join(app, _packages, name, 'lib', file.substring(folder.length + 1)),
      );
    }
    if (packages.isEmpty) return;
    // Where the compiler looks a `package:` import up.
    File(p.join(app, '.dart_tool', 'package_config.json'))
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(
        '${const JsonEncoder.withIndent('  ').convert({
          'configVersion': 2,
          'packages': [
            for (final name in packages.keys.toList()..sort()) {'name': name, 'rootUri': '../${packages[name]}', 'packageUri': 'lib/'},
          ],
        })}\n',
      );
  }

  /// Copies the files the server would hand out, judged by the server's own
  /// rules: what it refuses to serve does not leave the project.
  void _copyStatic(String app) {
    final public = Directory(project.public).existsSync();
    final lahg = Lahg(
      root: project.root,
      views: Directory(project.views).existsSync()
          ? project.config.views
          : null,
      publicDir: public ? project.config.public : null,
    );
    final folder = public ? project.public : project.root;
    for (final file in project.filesIn(folder)) {
      final url = '/${p.relative(file, from: folder).replaceAll(r'\', '/')}';
      if (lahg.resolveAsset(url) == null) {
        if (public) logger.debug('not served, so not copied: $url');
        continue;
      }
      _copy(file, p.join(app, p.relative(file, from: project.root)));
    }
  }

  static void _copy(String from, String to) {
    Directory(p.dirname(to)).createSync(recursive: true);
    File(from).copySync(to);
  }

  static void _copyTree(String from, String to) {
    for (final entry in Directory(from).listSync(recursive: true)) {
      if (entry is! File) continue;
      _copy(entry.path, p.join(to, p.relative(entry.path, from: from)));
    }
  }

  void _putInPlace(Directory stage) {
    final output = Directory(project.output);
    final previous = Directory(p.join(project.workspace, 'previous'));
    _remove(previous);
    try {
      if (output.existsSync()) output.renameSync(previous.path);
    } on FileSystemException catch (error) {
      throw CliException(
        'the previous build cannot be replaced: '
        '${error.osError?.message ?? error.message}',
        ExitCode.failure,
        hint: 'it may still be running; stop it first',
      );
    }
    try {
      output.parent.createSync(recursive: true);
      stage.renameSync(output.path);
    } on FileSystemException {
      if (previous.existsSync()) previous.renameSync(output.path);
      rethrow;
    }
    _remove(previous);
  }

  static void _remove(Directory directory) {
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  }
}
