/// Checking all `.lah`, `.jsx` and `.html` files of an application.
library;

import 'package:lahg_compiler/lahg_compiler.dart' show LahgRuntime;
import 'package:lahg_language_server/analysis.dart';

import '../diagnostics/problem.dart';
import 'app_plugins.dart';
import 'project.dart';

/// The state of an application's modules. Checking again only parses what
/// changed.
class ModuleCheck {
  ModuleCheck(this.project) : analyzer = project.analyzer();

  final Project project;
  final LahgProject analyzer;

  /// Problems of every module, file by file.
  List<Problem> run() => [
    for (final file in project.modules)
      for (final diagnostic in analyzer.check(file, page: project.isPage(file)))
        Problem.of(diagnostic, display: project.display),
  ];

  /// [run] after [plugins] took part, and what they found themselves.
  Future<List<Problem>> runWith(AppPlugins? plugins) async {
    final found = await plugins?.apply(analyzer) ?? const <Problem>[];
    return [...run(), ...found];
  }

  /// Modules made of any of [changed], relative to the application root as the
  /// server names them. Not only those below the views folder: a route may
  /// render any of them.
  List<String> modulesUsing(Iterable<String> changed) {
    final files = {for (final path in changed) LahgRuntime.normalizePath(path)};
    final root = '${LahgRuntime.normalizePath(project.root)}/';
    return [
      for (final file in project.modules)
        if (analyzer.closureOf(file).any(files.contains))
          LahgRuntime.normalizePath(file).substring(root.length),
    ];
  }

  /// Everything the pages are made of, in packages too: normalized paths.
  Set<String> get allFiles => {
    for (final file in project.modules) ...analyzer.closureOf(file),
  };
}
