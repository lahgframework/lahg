/// Changing an application to what LAHG 2.0 accepts: LAH and Dart.
library;

import 'dart:io';

import 'package:html/parser.dart' as html;
import 'package:lahg_language_server/analysis.dart';
import 'package:path/path.dart' as p;

import 'html_page.dart';
import 'project.dart';
import 'script_hints.dart';

/// What [Migration.of] found.
///
/// Nothing is written before [apply].
class Migration {
  Migration._(this._project);

  factory Migration.of(Project project) => Migration._(project).._plan();

  final Project _project;

  /// The new path of each file that is not one of LAH.
  final Map<String, String> moves = {};

  /// The new text of each file whose text changes, by its new path.
  final Map<String, String> texts = {};

  /// What is left to do by hand: the place, and what about it.
  final List<(String, String)> remaining = [];

  bool get isEmpty => moves.isEmpty && texts.isEmpty && remaining.isEmpty;

  /// Files that stay where they are and get another text.
  Iterable<String> get edited =>
      texts.keys.where((file) => !moves.containsValue(file));

  /// Writes the files. A new one is complete before the old one goes.
  void apply() {
    for (final MapEntry(key: file, value: text) in texts.entries) {
      File(file).writeAsStringSync(text);
    }
    for (final MapEntry(key: from, value: to) in moves.entries) {
      if (texts.containsKey(to)) {
        File(from).deleteSync();
      } else {
        File(from).renameSync(to);
      }
    }
  }

  void _plan() {
    final files = _project.filesIn(_project.root);
    final modules = <String, String>{};
    final code = <String, String>{};
    final pages = <String, String>{};
    for (final file in {...files, ..._project.filesIn(_project.directory)}) {
      final extension = p.extension(file).toLowerCase();
      if (extension == '.dart') code[file] = File(file).readAsStringSync();
      if (!files.contains(file) || p.isWithin(_project.public, file)) continue;
      if (extension == '.lah' || extension == '.jsx') {
        modules[file] = File(file).readAsStringSync();
      }
      if (extension == '.html') pages[file] = File(file).readAsStringSync();
    }

    for (final file in modules.keys) {
      if (p.extension(file).toLowerCase() == '.jsx') _move(file);
    }
    final converted = <String>[];
    for (final MapEntry(key: file, value: text) in pages.entries) {
      // Others may be output of a tool, such as an exported website.
      final isPage =
          _project.isPagePlace(file) ||
          html.parse(text).querySelector('[module], [data-module]') != null ||
          code.values.any(_literals([file]).hasMatch);
      if (isPage && _move(file)) converted.add(file);
    }
    _convert(converted, pages, modules);
    // A page that stays goes on showing its components.
    for (final MapEntry(key: file, value: text) in pages.entries) {
      if (moves.containsKey(file)) continue;
      final changed = _imports(file, text);
      if (changed != text) texts[file] = changed;
    }
    _follow(converted.where(moves.containsKey).toList(), modules, code);
    _scripts(modules);
  }

  bool _move(String file) {
    var target = p.setExtension(file, '.lah');
    if (p.extension(file).toLowerCase() == '.jsx' && _project.isPage(target)) {
      // It had no address, and gets none.
      target = p.join(p.dirname(file), '_${p.basename(target)}');
    }
    if (File(target).existsSync() || moves.containsValue(target)) {
      final page = p.extension(file).toLowerCase() == '.html';
      _leave(
        file,
        '${p.basename(target)} exists as well'
        '${page ? ' and is the one that is shown; delete this one' : ''}',
      );
      return false;
    }
    moves[file] = target;
    return true;
  }

  void _leave(String place, String what) =>
      remaining.add((_project.display(place), what));

  /// Writes [files] as `.lah`, those that can be.
  void _convert(
    List<String> files,
    Map<String, String> pages,
    Map<String, String> modules,
  ) {
    final analyzer = _project.analyzer();
    for (final MapEntry(key: file, value: text) in modules.entries) {
      final target = moves[file];
      if (target != null) analyzer.edit(target, _imports(file, text));
    }
    for (final file in files) {
      final target = moves[file]!;
      try {
        final text = pageOfHtml(
          pages[file]!,
          path: file,
          rename: (specifier) => _renamed(file, specifier) ?? specifier,
        );
        analyzer.edit(target, text);
        final error = analyzer
            .check(target, page: _project.isPage(target))
            .where((found) => found.isError)
            .firstOrNull;
        if (error != null) throw FormatException(error.message);
        texts[target] = text;
      } on FormatException catch (error) {
        moves.remove(file);
        analyzer.discard(target);
        _leave(file, 'write it as a .lah page; ${error.message}');
      }
    }
  }

  /// Changes what names the files that move.
  void _follow(
    List<String> pages,
    Map<String, String> modules,
    Map<String, String> code,
  ) {
    for (final MapEntry(key: file, value: text) in modules.entries) {
      final changed = _paths(_imports(file, text));
      if (changed != text) texts[moves[file] ?? file] = changed;
    }
    for (final MapEntry(key: file, value: text) in code.entries) {
      final changed = _paths(text);
      if (changed != text) texts[file] = changed;
    }

    // Addresses, and names without their folder: only somebody who knows the
    // application can tell what they mean.
    final names = {
      for (final MapEntry(key: file, value: target) in moves.entries)
        if (_project.isPagePlace(file) || p.extension(file) != '.html')
          p.basename(file): p.basename(target),
    };
    if (names.isEmpty) return;
    final mention = RegExp(
      '''['"`/](?:${names.keys.map(RegExp.escape).join('|')})(?=['"`?#])''',
    );
    for (final file in {...modules.keys, ...code.keys, ...pages}) {
      final text = texts[moves[file] ?? file] ?? modules[file] ?? code[file]!;
      var line = 0;
      for (final content in text.split('\n')) {
        line++;
        if (mention.firstMatch(content) case final match?) {
          final name = match[0]!.substring(1);
          remaining.add((
            '${_project.display(moves[file] ?? file)}:$line',
            'it names $name, which is ${names[name]} now; '
                'an address has no ending',
          ));
        }
      }
    }
  }

  /// [text] with the specifiers of modules that move, as seen from [file].
  String _imports(String file, String text) =>
      text.replaceAllMapped(RegExp(r'''(['"])([^'"\n]+\.jsx)\1'''), (match) {
        final renamed = _renamed(file, match[2]!);
        return renamed == null ? match[0]! : '${match[1]}$renamed${match[1]}';
      });

  String? _renamed(String file, String specifier) {
    if (specifier.startsWith('package:')) return null;
    final target = moves[p.normalize(p.join(p.dirname(file), specifier))];
    return target == null ? null : _besides(specifier, target);
  }

  /// The path [old] with the file name of [target].
  static String _besides(String old, String target) =>
      '${old.substring(0, old.lastIndexOf('/') + 1)}${p.basename(target)}';

  /// [text] with the paths of files that move, as routes have them: from the
  /// folder of the application.
  String _paths(String text) => moves.isEmpty
      ? text
      : text.replaceAllMapped(_literals(moves.keys), (match) {
          final path = match[2]!;
          final target = moves[p.normalize(p.join(_project.root, path))]!;
          return '${match[1]}${_besides(path, target)}${match[1]}';
        });

  RegExp _literals(Iterable<String> files) {
    final paths = [
      for (final file in files)
        RegExp.escape(p.split(p.relative(file, from: _project.root)).join('/')),
    ];
    return RegExp('''(['"])((?:\\./)?(?:${paths.join('|')}))\\1''');
  }

  /// Says what the script [file] does and what does the same in LAH.
  void _explain(String file) {
    final String script;
    try {
      script = File(file).readAsStringSync();
    } on FileSystemException {
      return; // it is no text
    }
    for (final (:lines, :found, :instead) in scriptHints(script)) {
      final more = lines.skip(1).take(5).join(', ');
      remaining.add((
        '${_project.display(file)}:${lines.first}',
        '$found -> $instead'
            '${more.isEmpty ? '' : ' (also in line $more'
                      '${lines.length > 6 ? ' and others' : ''})'}',
      ));
    }
  }

  /// Lists the scripts of the application.
  void _scripts(Map<String, String> modules) {
    final analyzer = _project.analyzer();
    for (final file in modules.keys) {
      final names = analyzer.module(file)?.names;
      if (names == null) continue;
      for (final found in ownScripts(file, names)) {
        remaining.add((
          '${_project.display(moves[file] ?? file)}:${found.line}',
          '${found.message}; ${found.suggestion}',
        ));
      }
    }
    for (final file in _project.filesIn(_project.public)) {
      if (p.extension(file).toLowerCase() case '.html' || '.htm') {
        _leave(file, 'it is never sent; make it a page, or delete it');
        continue;
      }
      if (foreignFile(file) case final found?) {
        _leave(file, '${found.message}; ${found.suggestion}');
        _explain(file);
      }
    }
  }
}
