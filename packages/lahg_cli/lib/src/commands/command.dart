/// What all commands share.
library;

import 'dart:async';
import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:lahg_core/lahg_core.dart' show ConfigurationError;

import '../config/project_config.dart';
import '../exit_codes.dart';
import '../logging/logger.dart';
import '../project/project.dart';

/// Where a command runs. Tests hand in their own.
class CliContext {
  CliContext({
    required this.logger,
    String? directory,
    Map<String, String>? environment,
    Stream<void>? interrupts,
  }) : directory = directory ?? Directory.current.path,
       environment = environment ?? Platform.environment,
       _interrupts = interrupts;

  final Logger logger;
  final String directory;
  final Map<String, String> environment;
  final Stream<void>? _interrupts;

  /// Requests to end: Ctrl+C, and `SIGTERM` where there is one.
  Stream<void> get interrupts {
    if (_interrupts case final given?) return given;
    final controller = StreamController<void>();
    final subscriptions = [
      for (final signal in [
        ProcessSignal.sigint,
        if (!Platform.isWindows) ProcessSignal.sigterm,
      ])
        signal.watch().listen((_) => controller.add(null)),
    ];
    controller.onCancel = () async {
      for (final subscription in subscriptions) {
        await subscription.cancel();
      }
    };
    return controller.stream;
  }

  /// The project around [directory].
  Project project() => Project.open(directory, environment: environment);
}

/// A command of the tool; completes with an [ExitCode].
abstract class LahgCommand extends Command<int> {
  LahgCommand(this.context);

  final CliContext context;

  Logger get logger => context.logger;

  @override
  void printUsage() => logger.write(usage);

  /// The value of `--port`, or `null`.
  int? get port {
    final text = argResults!.option('port');
    if (text == null) return null;
    final port = int.tryParse(text);
    if (port == null || port < 0 || port > 65535) {
      usageException('--port must be a number from 0 to 65535, not "$text"');
    }
    return port;
  }

  /// The value of `--host`, or `null`.
  String? get host {
    final host = argResults!.option('host');
    if (host != null && host.trim().isEmpty) {
      usageException('--host must not be empty');
    }
    return host;
  }

  /// Refuses arguments a command would silently ignore.
  void expectNoArguments() {
    if (argResults!.rest.isNotEmpty) {
      usageException('unexpected argument "${argResults!.rest.first}"');
    }
  }
}

/// Adds `--host` and `--port` to a command that serves.
void addServerOptions(LahgCommand command) {
  command.argParser
    ..addOption(
      'host',
      valueHelp: 'address',
      help: 'Address to listen on; 0.0.0.0 for all.',
    )
    ..addOption(
      'port',
      abbr: 'p',
      valueHelp: 'number',
      help: 'Port to listen on; 0 for any free one.',
    );
}

/// [config] with `--out-dir`, checked like the setting it replaces.
ProjectConfig withOutput(ProjectConfig config, String output) {
  final path = ProjectConfig.inside(output);
  if (path == null) {
    throw ConfigurationError(
      'the output folder must be inside the project: "$output"',
      code: 'LAHG_CLI_CONFIG',
    );
  }
  ProjectConfig.checkOutput(config, path);
  return config.copyWith(output: path);
}
