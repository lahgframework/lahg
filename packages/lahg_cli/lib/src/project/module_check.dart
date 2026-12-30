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

  /// Problems of every module, file by file, and scripts among the static
  /// files.
  List<Problem> run() {
    // Several pages may find the same in a component they share.
    final known = <(String?, int?, int?, String)>{};
    return [
      for (final file in project.modules)
        for (final found in analyzer.check(file, page: project.isPage(file)))
          if (known.add((found.file, found.line, found.column, found.message)))
            Problem.of(found, display: project.display),
      for (final file in project.filesIn(project.public))
        if (foreignFile(file) case final found?
            when known.add((found.file, null, null, found.message)))
          Problem.of(found, display: project.display),
    ];
  }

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
