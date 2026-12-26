/// The scripts browsers run, compiled for one project.
library;

import 'dart:convert';
import 'dart:io';

import 'package:lahg_render/lahg_render.dart';
import 'package:path/path.dart' as p;

import '../exit_codes.dart';
import '../process/dart.dart';
import '../project/project.dart';
import 'build_cache.dart';

/// Compiles the framework's browser runtime for [project] unless it is up to
/// date, and returns the file.
Future<File> buildClientRuntime(Project project) async {
  final output = File(p.join(project.workspace, ClientRuntime.scriptName));
  try {
    final runtime = ClientRuntime(
      packageRoot: Directory(project.requirePackage('lahg_render')),
      output: output,
      packages: project.packageConfig,
      dart: dartExecutable(),
    );
    await runtime.ensureBuilt();
  } on LahgClientException catch (error) {
    throw CliException(
      'the browser runtime cannot be built: ${error.message}',
      ExitCode.environment,
    );
  }
  return output;
}

/// Compiles the browser runtime the way it is deployed into [directory],
/// unless [cache] has it.
Future<({ProductionRuntime runtime, bool cached})> buildProductionRuntime(
  Project project,
  Directory directory, {
  required BuildCache cache,
  required SourceKeys keys,
  required bool split,
  String Function(List<int> bytes)? digest,
}) async {
  const record = 'runtime.json';
  final config = project.config;
  try {
    final cached = await cache.obtain(
      'runtime',
      {
        'sdk': keys.sdk,
        'packages': keys.of(keys.closureOf('lahg_render')),
        'split': split,
        'minify': config.minify,
        'sourceMaps': config.sourceMaps,
        'hash': digest != null,
      },
      directory,
      (target) async {
        final runtime =
            await ClientRuntime(
              packageRoot: Directory(project.requirePackage('lahg_render')),
              packages: project.packageConfig,
              dart: dartExecutable(),
            ).buildForProduction(
              target,
              split: split,
              minify: config.minify,
              sourceMaps: config.sourceMaps,
              digest: digest,
            );
        File(p.join(target.path, record)).writeAsStringSync(
          jsonEncode([
            for (final script in runtime.scripts)
              {'file': p.basename(script.file.path), 'url': script.url},
          ]),
        );
      },
    );
    final scripts = [
      for (final script in (jsonDecode(
        File(p.join(directory.path, record)).readAsStringSync(),
      ) as List).cast<Map<String, Object?>>())
        RuntimeScript(
          File(p.join(directory.path, script['file']! as String)),
          url: script['url']! as String,
          sourceMap: config.sourceMaps
              ? File(p.join(directory.path, '${script['file']}.map'))
              : null,
        ),
    ];
    return (
      runtime: ProductionRuntime(
        main: scripts.first,
        islands: scripts.elementAtOrNull(1),
      ),
      cached: cached,
    );
  } on LahgClientException catch (error) {
    throw CliException(
      'the browser runtime cannot be built: ${error.message}',
      ExitCode.environment,
    );
  }
}

/// Compiles the development client. Only `lahg dev` asks for it.
Future<File> buildDevClient(Project project) async {
  final package = project.requirePackage('lahg_cli');
  final source = File(
    p.join(package, 'lib/src/development/client/dev_client.dart'),
  );
  final output = File(p.join(project.workspace, 'dev_client.js'));
  // By content: files from an SDK have the same date in every version.
  final keys = SourceKeys(project);
  final key = jsonEncode([
    keys.sdk,
    digestOf(source),
    keys.of(const ['web']),
  ]);
  final record = File('${output.path}.key');
  if (output.existsSync() &&
      record.existsSync() &&
      record.readAsStringSync() == key) {
    return output;
  }
  try {
    await ClientRuntime.compileForBrowser(
      source,
      output: output,
      packages: project.packageConfig,
      dart: dartExecutable(),
    );
  } on LahgClientException catch (error) {
    throw CliException(
      'the development client cannot be built: ${error.message}',
      ExitCode.environment,
    );
  }
  record.writeAsStringSync(key);
  return output;
}
