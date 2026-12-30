/// The modules of an application that a production build needs.
library;

import 'dart:io';

import 'package:lahg_compiler/lahg_compiler.dart'
    show LahgException, LahgRuntime, shakeModules;
import 'package:lahg_language_server/analysis.dart';
import 'package:lahg_server/lahg_server.dart' show isWebAsset;
import 'package:path/path.dart' as p;

import '../project/project.dart';

/// Modules and stylesheets by normalized path, without what nothing uses.
class AppModules {
  const AppModules._({
    required this.sources,
    required this.removedFiles,
    required this.splitsRuntime,
    required this.warnings,
  });

  /// Text of each file, sorted by path.
  final Map<String, String> sources;
  final List<String> removedFiles;

  /// Whether some page is better off when the code for islands is a script of
  /// its own: it has no islands, or they wait for something. One that shows
  /// islands at once loads two scripts then, which together are larger.
  final bool splitsRuntime;

  /// Addresses in modules that lead nowhere.
  final List<String> warnings;

  /// [names] are used in a way the text of the modules does not show.
  factory AppModules.of(
    Project project,
    LahgProject analyzer, {
    Set<String> names = const {},
  }) {
    final modules = [
      for (final file in project.modules) LahgRuntime.normalizePath(file),
    ];
    final all = {for (final file in modules) ...analyzer.closureOf(file)};
    final sources = {
      for (final file in all.toList()..sort()) file: analyzer.textOf(file)!,
    };
    final dart = _DartCode.of(project);
    final pages = [
      for (final file in project.modules)
        if (project.isPage(file)) LahgRuntime.normalizePath(file),
    ];

    var kept = sources;
    var removed = const <String>[];
    if (project.config.treeShaking && !dart.namesModulesAtRunTime) {
      final html = [
        for (final file in modules)
          if (file.toLowerCase().endsWith('.html')) file,
      ];
      final shaken = shakeModules(
        {
          for (final MapEntry(:key, :value) in sources.entries)
            if (!html.contains(key)) key: value,
        },
        entries: {
          for (final page in pages)
            if (!html.contains(page)) page,
          for (final page in html) ...analyzer.importsOf(page),
          for (final file in modules)
            if (dart.words.contains(p.basenameWithoutExtension(file)) ||
                _declaresRoutes.hasMatch(sources[file]!))
              file,
          // A route of one page may name the file of another.
          for (final file in modules)
            for (final named in _filesNamedIn(sources[file]!))
              if (sources.containsKey('${_root(project)}/$named'))
                '${_root(project)}/$named',
        },
        resolve: (from, specifier) {
          try {
            return LahgRuntime.normalizePath(analyzer.resolve(from, specifier));
          } on LahgException {
            return null;
          }
        },
        isNamedElsewhere: (name) =>
            dart.words.contains(name) || names.contains(name),
      );
      kept = {
        for (final file in (<String>{
          ...shaken.sources.keys,
          ...html,
        }).toList()..sort())
          file: shaken.sources[file] ?? sources[file]!,
      };
      removed = shaken.removedFiles;
    }

    return AppModules._(
      sources: kept,
      removedFiles: removed,
      splitsRuntime:
          dart.hasActions ||
          pages.any((page) {
            final text = [
              for (final file in analyzer.closureOf(page)) sources[file] ?? '',
            ].join('\n');
            return _lazy.hasMatch(text) ||
                (_action.hasMatch(text) && !_island.hasMatch(text));
          }),
      warnings: [
        for (final MapEntry(key: file, value: text) in kept.entries)
          if (!file.toLowerCase().endsWith('.css'))
            ..._missingFiles(project, file, text, dart),
      ],
    );
  }

  static String _root(Project project) =>
      LahgRuntime.normalizePath(project.root);

  static final _action = RegExp(r'data-lahg-(?:get|post|put|patch|delete)\b');
  static final _island = RegExp(
    r'\b(?:useState|useReducer|cycle)\b|data-lahg-island',
  );
  static final _lazy = RegExp(r'data-lahg-hydrate\b');
  static final _declaresRoutes = RegExp(r'\bexport\s+const\s+routes?\b');

  static Iterable<String> _filesNamedIn(String source) =>
      RegExp(r'''['"]([^'"\n]+\.(?:lah|jsx))['"]''')
          .allMatches(source)
          .map((match) => match[1]!);

  /// Files of this site that [source] loads but the project does not have.
  /// Only addresses written out in full are looked at.
  static Iterable<String> _missingFiles(
    Project project,
    String file,
    String source,
    _DartCode dart,
  ) sync* {
    final public = Directory(project.public).existsSync();
    final folder = public ? project.public : project.root;
    for (final match in _loaded.allMatches(source)) {
      final url = match[1]!.split(RegExp('[?#]')).first;
      if (!isWebAsset(url) ||
          url.startsWith('/_lahg/') ||
          // A route may answer it.
          dart.text.contains(url) ||
          File(p.join(folder, Uri.decodeFull(url).substring(1))).existsSync()) {
        continue;
      }
      final line = '\n'.allMatches(source.substring(0, match.start)).length + 1;
      yield '${project.display(file)}:$line: $url is not there';
    }
  }

  static final _loaded = RegExp(
    r'''(?:\ssrc|\sposter|<link\b[^>]*\shref)\s*=\s*["'](/[^/"'{}%\s][^"'{}\s]*)["']''',
  );
}

/// The application's own Dart code, as far as it matters to its modules.
class _DartCode {
  _DartCode(this.text)
    : words = {for (final match in _word.allMatches(text)) match[0]!};

  factory _DartCode.of(Project project) => _DartCode(
    [
      for (final file in project.filesIn(project.directory))
        if (file.endsWith('.dart') && !p.isWithin(project.path('test'), file))
          File(file).readAsStringSync(),
    ].join('\n'),
  );

  final String text;
  final Set<String> words;

  /// Whether it renders modules that cannot be told from its text.
  bool get namesModulesAtRunTime => _dynamic.hasMatch(text);

  bool get hasActions => AppModules._action.hasMatch(text);

  static final _word = RegExp(r'[A-Za-z_$][\w$-]*');
  static final _dynamic = RegExp(
    // The renderer used directly, …
    r'\b(?:renderModule\w*|renderJsx\w*|loadModule|LahgRuntime|PageCompiler|LahgCompiler)\b'
    // … or a file name put together: '$name.lah', "${x}/y.jsx", '.lah'.
    r'''|['"][^'"\n]*\$[^'"\n]*\.(?:lah|jsx)\b|['"]\.(?:lah|jsx)['"]''',
  );
}
