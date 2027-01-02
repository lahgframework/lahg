/// Components that a module could import, and how to write that.
library;

import 'dart:io';

import 'package:lahg_compiler/lahg_compiler.dart';

import 'completion.dart' show definitionOf;
import 'module.dart';
import 'project.dart';

/// A text to put into a file at [offset], beside the one being completed.
class TextInsert {
  const TextInsert(this.offset, this.text);

  final int offset;
  final String text;
}

/// A component of another module.
class Importable {
  const Importable(this.name, this.path, this.source, {this.exported});

  final String name;

  /// The module it is in.
  final String path;

  /// What an import of that module names.
  final String source;

  /// Its name there; `null` for the default export.
  final String? exported;

  /// Where it is declared, to read its props.
  Declaration? declarationIn(LahgProject project) {
    final declared = project
        .module(path)
        ?.names
        ?.module
        .declarations[exported ?? name];
    if (declared?.import == null) return declared;
    final origin = definitionOf(project, path, declared!);
    return project.module(origin.path)?.names?.module.declarations[origin.name];
  }
}

/// Every component that the module at [path] could import: those of the
/// application, and of the packages that it depends on.
///
/// Left out are pages, components that say `@internal` in a comment, and those
/// that import the module at [path] themselves.
List<Importable> importableFor(LahgProject project, String path) {
  final self = LahgRuntime.normalizePath(path);
  final folder = self.substring(0, self.lastIndexOf('/') + 1);
  final found = <Importable>[];
  void addAll(String file, String source) {
    final module = project.module(file);
    if (module == null || module.text.contains('@internal')) return;
    final names = module.names;
    if (names == null) return;
    for (final name in exportsOf(module)) {
      if (ModuleNames.isComponent(name)) {
        found.add(Importable(name, file, source, exported: name));
      }
    }
    if (_defaultOf(names, file) case final name?) {
      found.add(Importable(name, file, source));
    }
  }

  final packages = project.packages;
  for (final file in project.filesIn(project.root, '.lah')) {
    if (file == self || _isPage(project.root, file)) continue;
    if (packages.values.any((lib) => file.startsWith('$lib/'))) continue;
    if (project.closureOf(file).contains(self)) continue;
    addAll(file, _relative(folder, file));
  }
  packages.forEach((name, lib) {
    for (final file in project.filesIn(lib, '.lah')) {
      addAll(file, 'package:$name/${file.substring(lib.length + 1)}');
    }
  });
  return found;
}

/// The names that [module] exports, without the default.
List<String> exportsOf(SourceModule module) => [...module.exportedNames];

/// The name to import the default export of [names] by, if it is a component:
/// its own, or for one without a name that of the [file].
String? _defaultOf(ModuleNames names, String file) {
  final expression = names.statements
      .whereType<ExportDefaultStatement>()
      .firstOrNull
      ?.expression;
  final name = switch (expression) {
    IdentifierExpression(:final name) => name,
    ArrowFunctionExpression() => [
      for (final word
          in file
              .split('/')
              .last
              .split('.')
              .first
              .split(RegExp(r'[^A-Za-z0-9]+')))
        if (word.isNotEmpty) word[0].toUpperCase() + word.substring(1),
    ].join(),
    _ => null,
  };
  return name != null && ModuleNames.isComponent(name) ? name : null;
}

/// Whether [file] is a page: in `views`, unless its name begins with `_`.
bool _isPage(String root, String file) =>
    file.startsWith('$root/views/') && !file.split('/').last.startsWith('_');

/// [file] as a module in [folder] names it.
String _relative(String folder, String file) {
  final from = folder.split('/')..removeLast();
  final to = file.split('/');
  var same = 0;
  while (same < from.length && same < to.length - 1 && from[same] == to[same]) {
    same++;
  }
  final up = from.length - same;
  return '${up == 0 ? './' : '../' * up}${to.skip(same).join('/')}';
}

/// An import statement, as far as an editor has to know it.
final _import = RegExp(
  r'''^import\b(?:([^;'"]*?)\bfrom\b)?\s*(['"])([^'"\n]*)\2[ \t]*;?''',
  multiLine: true,
);

/// What to write into [text], the module at [path], to import [component];
/// `null` when its module is imported already under another name.
///
/// This goes by the text, as the positions of the last version that parsed
/// are not those of this one.
TextInsert? importOf(
  LahgProject project,
  String path,
  String text,
  Importable component,
) {
  final file = LahgRuntime.normalizePath(path);
  final isNamed = component.exported != null;
  final name = component.name;
  Match? last;
  for (final statement in _import.allMatches(text)) {
    last = statement;
    final names = statement[1];
    if (names == null || !_isSame(project, file, statement[3]!, component)) {
      continue;
    }
    final start = statement.start + 'import'.length;
    final open = names.indexOf('{');
    final close = names.indexOf('}');
    if (!isNamed) {
      // `import { a } from` has room for a default, `import B from` has not.
      return names.trimLeft().startsWith('{')
          ? TextInsert(start + open, '$name, ')
          : null;
    }
    if (open < 0) {
      return TextInsert(start + names.trimRight().length, ', { $name }');
    }
    if (close < open) return null; // it is being written
    final inside = names.substring(open + 1, close);
    if (RegExp('\\b$name\\b').hasMatch(inside)) return null;
    final written = inside.trimRight();
    final separator = written.trim().isEmpty
        ? ' '
        : written.endsWith(',')
        ? ' '
        : ', ';
    return TextInsert(
      start + open + 1 + written.length,
      '$separator$name${inside.trim().isEmpty ? ' ' : ''}',
    );
  }
  final line = text.contains('\r\n') ? '\r\n' : '\n';
  final statement =
      "import ${isNamed ? '{ $name }' : name} from '${component.source}';";
  return last == null
      ? TextInsert(0, '$statement$line$line')
      : TextInsert(last.end, '$line$statement');
}

bool _isSame(
  LahgProject project,
  String file,
  String source,
  Importable component,
) {
  try {
    return project.resolve(file, source) == component.path;
  } on LahgException {
    return false;
  }
}

/// The packages that `pubspec.yaml` in [root] names as dependencies, or
/// `null` without one.
Set<String>? dependenciesOf(String root) {
  final List<String> lines;
  try {
    lines = File('$root/pubspec.yaml').readAsLinesSync();
  } on FileSystemException {
    return null;
  }
  final found = <String>{};
  var isInside = false;
  for (final line in lines) {
    if (RegExp(r'^\w').hasMatch(line)) {
      isInside = line.startsWith('dependencies:');
    } else if (isInside) {
      final name = RegExp(r'^ {1,4}(\w+):').firstMatch(line)?[1];
      // What belongs to a package is further to the right.
      if (name != null && !_sources.contains(name)) found.add(name);
    }
  }
  return found;
}

const _sources = {'path', 'git', 'hosted', 'sdk', 'version'};
