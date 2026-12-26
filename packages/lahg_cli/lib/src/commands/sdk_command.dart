library;

import 'dart:io';

import 'package:path/path.dart' as p;

import '../exit_codes.dart';
import '../process/dart.dart';
import '../project/framework_source.dart';
import '../sdk/sdk.dart';
import '../version.dart';
import 'command.dart';

/// `lahg sdk`: where this tool and its packages are from.
class SdkCommand extends LahgCommand {
  SdkCommand(super.context) {
    addSubcommand(_InfoCommand(context));
    addSubcommand(_VerifyCommand(context));
    addSubcommand(_UseCommand(context));
  }

  @override
  String get name => 'sdk';

  @override
  String get description => 'Show, verify and use the installed lahg SDK.';

  /// The SDK, for commands that make no sense without one.
  static Sdk require() =>
      Sdk.detect() ??
      (throw const CliException(
        'this lahg was not installed as an SDK',
        ExitCode.environment,
        hint:
            'run the lahg program in the bin folder of an unpacked SDK; '
            '"lahg sdk info" says where this one is from',
      ));
}

class _InfoCommand extends LahgCommand {
  _InfoCommand(super.context);

  @override
  String get name => 'info';

  @override
  String get description => 'Say which version this is and where it is from.';

  @override
  Future<int> run() async {
    expectNoArguments();
    final sdk = Sdk.detect();
    if (sdk == null) {
      final source = await FrameworkSource.detect();
      logger.write(
        'lahg $lahgCliVersion\n'
        'packages  ${source.packages ?? '${source.url} at ${source.commit}'}',
      );
      return ExitCode.success;
    }
    final manifest = sdk.manifest;
    logger.write(
      'lahg SDK ${manifest.version} for ${manifest.platform}\n'
      'folder    ${sdk.root}\n'
      'needs     Dart ${manifest.dart}\n'
      'packages  ${manifest.packages.keys.join('\n          ')}',
    );
    return ExitCode.success;
  }
}

class _VerifyCommand extends LahgCommand {
  _VerifyCommand(super.context);

  @override
  String get name => 'verify';

  @override
  String get description => 'Compare every file of the SDK with its checksum.';

  @override
  Future<int> run() async {
    expectNoArguments();
    final sdk = SdkCommand.require();
    final damage = sdk.manifest.damage(sdk.root);
    if (damage.isEmpty) {
      logger.info(
        '${sdk.manifest.files.length} files of lahg SDK '
        '${sdk.manifest.version} are as they were packed',
      );
      return ExitCode.success;
    }
    throw CliException(
      'the lahg SDK in ${sdk.root} is not as it was packed:\n'
      '${damage.take(20).map((line) => '  $line').join('\n')}'
      '${damage.length > 20 ? '\n  and ${damage.length - 20} more' : ''}',
      ExitCode.failure,
      hint: 'unpack it again into an empty folder',
    );
  }
}

class _UseCommand extends LahgCommand {
  _UseCommand(super.context) {
    argParser.addFlag(
      'pub',
      defaultsTo: true,
      help: 'Install the dependencies with "dart pub get".',
    );
  }

  @override
  String get name => 'use';

  @override
  String get description =>
      'Make this project take the lahg packages from the SDK.';

  @override
  Future<int> run() async {
    expectNoArguments();
    final sdk = SdkCommand.require();
    final project = context.project();
    final file = File(project.path(Sdk.overridesFile));
    final text = sdk.overridesFor(project.dependencies);
    if (file.existsSync() &&
        !file.readAsStringSync().startsWith(Sdk.overridesMark)) {
      throw CliException(
        '${Sdk.overridesFile} is there already and not from lahg; it was '
        'left alone',
        ExitCode.configuration,
        hint: 'add these lines to it yourself:\n$text',
      );
    }
    file.writeAsStringSync(text);
    logger.info(
      '${project.name} uses lahg SDK ${sdk.manifest.version} in '
      '${p.normalize(sdk.root)}',
    );
    final version = sdk.manifest.version;
    if (project.releases.values.any((named) => named != version)) {
      logger.warn(
        'pubspec.yaml names another version, which is what everybody else '
        'gets: write "ref: v$version" there',
      );
    }
    if (!argResults!.flag('pub')) return ExitCode.success;
    final result = await runDart(['pub', 'get'], directory: project.directory);
    logger.debug(result.output);
    if (result.exitCode == 0) return ExitCode.success;
    throw CliException(
      'dart pub get failed:\n${result.output.trim()}',
      ExitCode.environment,
    );
  }
}
