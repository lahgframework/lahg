library;

import 'dart:io';

import 'package:args/args.dart';
import 'package:lahg_language_server/language_server.dart';

import '../version.dart';
import 'command.dart';

class LanguageServerCommand extends LahgCommand {
  LanguageServerCommand(super.context);

  /// Editors add options of their own (`--stdio`); there is only one way.
  @override
  final ArgParser argParser = ArgParser.allowAnything();

  @override
  String get name => 'language-server';

  @override
  String get description =>
      'Serve an editor over standard input and output (LSP).';

  @override
  Future<int> run() async {
    final code = await LanguageServer(
      RpcConnection(stdin, stdout.add),
      version: lahgCliVersion,
    ).run();
    await stdout.flush();
    return code;
  }
}
