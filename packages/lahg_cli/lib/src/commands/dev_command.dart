library;

import 'dart:async';
import 'dart:io';

import 'package:lahg_core/lahg_core.dart' show DevConfig;

import '../development/dev_session.dart';
import '../project/project.dart';
import 'command.dart';

class DevCommand extends LahgCommand {
  DevCommand(super.context) {
    addServerOptions(this);
    argParser.addFlag(
      'open',
      negatable: false,
      help: 'Open the application in the browser.',
    );
  }

  @override
  String get name => 'dev';

  @override
  String get description =>
      'Run the application and keep it up to date while you edit it.';

  @override
  Future<int> run() async {
    expectNoArguments();
    final (host, port) = (this.host, this.port);
    Project load() {
      final project = context.project();
      return project.withConfig(
        project.config.copyWith(host: host, port: port),
      );
    }

    final open =
        argResults!.flag('open') ||
        DevConfig.fromEnv(context.environment).openBrowser;
    final session = DevSession(
      load(),
      logger: logger,
      reload: load,
      onReady: (url) {
        if (open) _openBrowser(url);
        logger.info('press Ctrl+C to stop');
      },
    );
    final interrupts = context.interrupts.listen((_) => session.stop());
    try {
      return await session.run();
    } finally {
      await interrupts.cancel();
    }
  }

  Future<void> _openBrowser(String url) async {
    final (program, arguments) = Platform.isWindows
        ? ('rundll32', ['url.dll,FileProtocolHandler', url])
        : Platform.isMacOS
        ? ('open', [url])
        : ('xdg-open', [url]);
    try {
      await Process.start(program, arguments, mode: ProcessStartMode.detached);
    } on ProcessException catch (error) {
      logger.warn('cannot open a browser (${error.message}); go to $url');
    }
  }
}
