/// The modules of an application and how they import each other.
library;

import 'dart:io';

import 'package:lahg_compiler/lahg_compiler.dart';
import 'package:lahg_core/lahg_core.dart' show closestName;

import 'application.dart';
import 'dart_code.dart';
import 'foreign.dart';
import 'imports.dart';
import 'mistakes.dart';
import 'module.dart';
import 'needs.dart';

/// Names the renderer provides without an import.
const Set<String> builtinNames = {
  'css',
  'Await',
  'Math',
  'NaN',
  'Infinity',
  'undefined',
  'asset',
  'createContext',
  'rpc',
  'service',
  ...hookNames,
};

/// The hooks a component may call.
const Set<String> hookNames = {
  'useState',
  'useReducer',
  'useRef',
  'useEffect',
  'useLayoutEffect',
  'useInsertionEffect',
  'useMemo',
  'useCallback',
  'useId',
  'useContext',
  'useDebugValue',
  'useDeferredValue',
  'useTransition',
};

/// A source file as it was last read.
class SourceModule {
  SourceModule._(
    this.path,
    this.text, {
    this.names,
    this.errors = const [],
    this.hasDefault = false,
    this.missingCommas = const [],
    this.exports = const [],
    this.exportedNames = const {},
  });

  final String path;
  final String text;

  /// Its names, or `null` when it does not parse.
  final ModuleNames? names;

  /// What stands after something without a comma in between.
  final List<SourceSpan> missingCommas;

  /// The names in its `export { … }`, declared or not.
  final List<(String, SourceSpan?)> exports;

  /// The names it exports, without the default.
  final Set<String> exportedNames;

  /// Why it does not parse: the first error, and one for each further
  /// declaration that has any.
  final List<Diagnostic> errors;

  /// The first of the [errors].
  Diagnostic? get error => errors.firstOrNull;

  /// Whether it has an `export default`.
  final bool hasDefault;
}

/// Reads and checks the `.lah` files of one application.
///
/// Files are parsed once per content. Text handed to [edit] stands in for
/// what is on disk, as an editor needs.
class LahgProject {
  LahgProject(Directory root)
    : root = LahgRuntime.normalizePath(root.absolute.path),
      _runtime = LahgRuntime(root: root.absolute) {
    _runtime.textOf = (path) => _edited[path];
  }

  final String root;

  /// Resolves import specifiers, and tries pages without their data. It has
  /// no access to the Dart code of the application.
  final LahgRuntime _runtime;

  final Map<String, (String, SourceMapping?)> _edited = {};
  final Map<String, (DateTime, int, SourceModule)> _read = {};
  final Map<String, SourceModule> _parsed = {};

  /// Uses [text] for the file at [path] until [discard] is called.
  ///
  /// With a [mapping], problems are reported where the text came from.
  void edit(String path, String text, {SourceMapping? mapping}) {
    final file = LahgRuntime.normalizePath(path);
    _edited[file] = (text, mapping);
    _runtime.invalidate([file]);
  }

  /// Goes back to the file on disk.
  void discard(String path) {
    final file = LahgRuntime.normalizePath(path);
    _parsed.remove(file);
    if (_edited.remove(file) != null) _runtime.invalidate([file]);
  }

  /// The module at [path], or `null` when there is no such file.
  SourceModule? module(String path) {
    final file = LahgRuntime.normalizePath(path);
    if (_edited[file] case (final text, final mapping)?) {
      final known = _parsed[file];
      return known != null && known.text == text
          ? known
          : _parsed[file] = _parse(file, text, mapping);
    }
    try {
      final stat = File(file).statSync();
      if (stat.type != FileSystemEntityType.file) {
        _read.remove(file);
        return null;
      }
      if (_read[file] case (final stamp, final size, final known)
          when stamp == stat.modified && size == stat.size) {
        return known;
      }
      final module = _parse(file, File(file).readAsStringSync());
      // It goes by the time alone, which two quick changes can share.
      if (_read.containsKey(file)) _runtime.invalidate([file]);
      _read[file] = (stat.modified, stat.size, module);
      return module;
    } on FileSystemException {
      return null;
    }
  }

  /// The text of the file at [path], a module or stylesheet; `null` when there
  /// is no such file.
  String? textOf(String path) {
    final file = LahgRuntime.normalizePath(path);
    if (_edited[file] case (final text, _)?) return text;
    try {
      return File(file).readAsStringSync();
    } on FileSystemException {
      return null;
    }
  }

  static SourceModule _parse(
    String path,
    String text, [
    SourceMapping? mapping,
  ]) {
    final parser = Parser(text, file: path, mapping: mapping);
    try {
      final statements = parser.parseProgram();
      final names = ModuleNames(statements, exports: parser.exportedLocals);
      return SourceModule._(
        path,
        text,
        names: names,
        hasDefault: parser.hasDefaultExport,
        missingCommas: parser.missingCommas,
        exports: parser.exportedLocals,
        exportedNames: parser.exportedNames,
      );
    } on Exception catch (error) {
      final diagnostic = diagnosticOf(error, file: path);
      if (diagnostic == null) rethrow;
      final others = Parser(text, file: path, mapping: mapping).findErrors();
      return SourceModule._(
        path,
        text,
        errors: [
          diagnostic,
          for (final other in others.skip(1)) ?diagnosticOf(other, file: path),
        ],
      );
    }
  }

  /// The path [specifier] names in the module [from].
  ///
  /// Throws a [LahgException] for a `package:` that is not installed.
  String resolve(String from, String specifier) =>
      _runtime.resolveSpecifier(from, specifier);

  /// Files the module at [path] imports directly, stylesheets included.
  Set<String> importsOf(String path) {
    final module = this.module(path);
    if (module == null) return const {};
    final specifiers =
        module.names?.imports.map((i) => i.source) ?? const <String>[];
    return {
      for (final specifier in specifiers)
        if (_tryResolve(path, specifier) case final target?) target,
    };
  }

  String? _tryResolve(String from, String specifier) {
    try {
      return resolve(LahgRuntime.normalizePath(from), specifier);
    } on LahgException {
      return null;
    }
  }

  /// Everything the page or module at [path] is made of, itself included.
  Set<String> closureOf(String path) {
    final seen = <String>{};
    void visit(String file) {
      if (seen.add(file) && !file.toLowerCase().endsWith('.css')) {
        importsOf(file).forEach(visit);
      }
    }

    visit(LahgRuntime.normalizePath(path));
    return seen;
  }

  /// The files below [folder] whose names end with [extension], without those
  /// of hidden folders and of what was built.
  List<String> filesIn(String folder, String extension) {
    final found = <String>[];
    void visit(Directory folder) {
      for (final entry in folder.listSync(followLinks: false)) {
        final name = entry.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
        if (name.startsWith('.') || _otherFolders.contains(name)) continue;
        if (entry is Directory) visit(entry);
        if (entry is File && name.toLowerCase().endsWith(extension)) {
          found.add(LahgRuntime.normalizePath(entry.path));
        }
      }
    }

    try {
      visit(Directory(folder));
    } on FileSystemException {
      // Gone, or not ours to read: what was found is enough.
    }
    return found..sort();
  }

  static const _otherFolders = {'build', 'node_modules'};

  final Map<String, (DateTime, int, DartNames)> _dart = {};
  final _declared = Expando<List<DeclaredRoute>>();

  /// The server functions and pages of the application, as its files on disk
  /// have them: nothing is run to find out.
  ///
  /// Functions of `lahg_*` packages are not among them, and neither is what
  /// gets its name while the server runs.
  Application get application {
    final names = DartNames();
    final libraries = [
      root,
      for (final MapEntry(key: name, value: lib) in packages.entries)
        // What has nothing to do with a server needs no reading.
        if (!name.startsWith('lahg_') &&
            (textOf('${File(lib).parent.path}/pubspec.yaml') ?? '').contains(
              'lahg_server',
            ))
          lib,
    ];
    for (final library in libraries) {
      for (final file in filesIn(library, '.dart')) {
        if (file.startsWith('$root/test/')) continue;
        if (_namesIn(file) case final found?) names.addAll(found);
      }
    }
    return Application(names, _pages());
  }

  DartNames? _namesIn(String file) {
    try {
      final stat = File(file).statSync();
      if (_dart[file] case (final stamp, final size, final known)
          when stamp == stat.modified && size == stat.size) {
        return known;
      }
      final names = DartNames.of(file, File(file).readAsStringSync());
      _dart[file] = (stat.modified, stat.size, names);
      return names;
    } on FileSystemException {
      return null; // gone in the meantime, or no text
    }
  }

  /// The files in `views`, by the address they are opened with.
  Map<String, String> _pages() {
    final views = '$root/views/';
    final found = <String, String>{};
    for (final file in filesIn('$root/views', '.lah')) {
      final name = file.substring(views.length, file.length - '.lah'.length);
      final isPrivate = name
          .split('/')
          .any((part) => part.startsWith('_') || part == 'data');
      if (isPrivate || name == '404' || name == '500') continue;
      final routes = switch (module(file)) {
        null => const <DeclaredRoute>[],
        final page => _declared[page] ??= _routesOf(page),
      };
      for (final route in routes) {
        found[route.pattern] = route.file == null
            ? file
            : '$root/${route.file}';
      }
      if (routes.isNotEmpty) continue;
      final address = name == 'index'
          ? ''
          : name.endsWith('/index')
          ? name.substring(0, name.length - '/index'.length)
          : name;
      found['/$address'] = file;
    }
    return found;
  }

  static List<DeclaredRoute> _routesOf(SourceModule page) {
    try {
      return ModuleMetadata.parse(page.text, file: page.path).routes;
    } on Exception {
      return const []; // which is reported in that file
    }
  }

  /// The packages the application depends on, with the folder that their
  /// `package:` imports begin at. It is not one of them itself.
  Map<String, String> get packages {
    final Map<String, String> all;
    try {
      all = _runtime.packageConfig?.libDirs ?? const {};
    } on Exception {
      return const {}; // broken, which an import of a package says
    }
    final needed = dependenciesOf(root);
    final found = <String, String>{};
    all.forEach((name, folder) {
      if (needed != null && !needed.contains(name)) return;
      final lib = LahgRuntime.normalizePath(folder);
      if (lib != '$root/lib') found[name] = lib;
    });
    return found;
  }

  /// Problems of the file at [path], in source order; those of the modules it
  /// imports are theirs.
  ///
  /// Errors are what would keep it from being served; warnings are code that
  /// fails if it runs, or does nothing. A [page] also needs a default export.
  ///
  /// Without errors, its default export is also tried (see
  /// [LahgRuntime.tryPage]). What that finds in other modules, given what this
  /// one passes to them, comes last: [Diagnostic.file] tells.
  List<Diagnostic> check(String path, {bool page = false}) {
    final file = LahgRuntime.normalizePath(path);
    if (foreignFile(file) case final found?) return [found];
    final module = this.module(file);
    if (module == null) {
      return [
        _error(file, null, LahgErrorCodes.importNotFound, 'file not found'),
      ];
    }
    if (module.errors.isNotEmpty) return module.errors;
    final names = module.names!;

    final found = <Diagnostic>[...foreignScripts(file, names)];
    var routes = const <DeclaredRoute>[];
    try {
      routes = ModuleMetadata.parse(module.text, file: file).routes;
    } on LahgException catch (error) {
      found.add(diagnosticOf(error, file: file)!);
    }
    for (final import in names.imports) {
      found.addAll(_checkImport(file, import));
    }
    if (page && !module.hasDefault && routes.every((r) => r.file == null)) {
      found.add(
        _error(
          file,
          null,
          LahgErrorCodes.missingDefaultExport,
          'a page needs a default export',
          suggestion: 'add "export default <Component>;"',
        ),
      );
    }
    for (final attribute in names.lost) {
      final instead = ModuleNames.lostAttributes[attribute.name]!;
      found.add(
        _warning(
          file,
          attribute.span,
          LahgErrorCodes.unknownAttribute,
          '${attribute.name} does nothing: no browser knows it',
          suggestion:
              'write $instead={…}; what is not state is only the first value, '
              'and the visitor may change it',
        ),
      );
    }
    for (final (element, component) in names.elements) {
      final isComponent = ModuleNames.isComponent(element.name);
      final props = isComponent ? propsOf(this, file, component) : null;
      final given = givenTo(element);
      for (final attribute in element.attributes) {
        if (attribute is! JsxNameAttribute) continue;
        final name = attribute.name;
        final meant = isComponent
            ? props == null
                  ? null
                  : intendedProp(props, name, given ?? const {})
            : intendedAttribute(element.name, name);
        if (meant == null) continue;
        found.add(
          _warning(
            file,
            attribute.span ?? element.nameSpan ?? element.span,
            LahgErrorCodes.unknownAttribute,
            isComponent
                ? '<${element.name}> takes no "$name"'
                : 'no browser knows the attribute "$name"',
            suggestion: 'did you mean "$meant"?',
          ),
        );
      }
      if (given == null) continue;
      final needs = isComponent
          ? props?.needs ?? const []
          : needsOf(element.name);
      for (final need in needs) {
        if (need.metBy(given)) continue;
        found.add(
          _warning(
            file,
            element.nameSpan ?? element.span,
            LahgErrorCodes.missingAttribute,
            '<${element.name}> needs $need',
            suggestion: element.name == 'img' && need.names.first == 'alt'
                ? 'say what the picture shows, or write alt="" when it says '
                      'nothing new'
                : null,
          ),
        );
      }
    }
    if (names.functions.isNotEmpty || names.addresses.isNotEmpty) {
      final application = this.application;
      for (final (name, span) in names.functions) {
        if (application.intendedFunction(name) case final meant?) {
          found.add(
            _warning(
              file,
              span,
              LahgErrorCodes.unknownFunction,
              'there is no server function "$name"',
              suggestion: 'did you mean "$meant"?',
            ),
          );
        }
      }
      for (final (address, span) in names.addresses) {
        if (application.intendedPage(address) case final meant?) {
          found.add(
            _warning(
              file,
              span,
              LahgErrorCodes.unknownPage,
              'there is no page "$address"',
              suggestion: 'did you mean "$meant"?',
            ),
          );
        }
      }
    }
    for (final (name, span) in module.exports) {
      if (names.module.declarations.containsKey(name)) continue;
      found.add(
        _error(
          file,
          span,
          LahgErrorCodes.exportNotFound,
          'there is no "$name" to export',
          suggestion: 'declare it in this file, or import it',
        ),
      );
    }
    final exported = {
      for (final (_, span) in module.exports) ?span?.start.offset,
    };
    for (final reference in names.references) {
      if (reference.declaration != null ||
          exported.contains(reference.span.start.offset) ||
          builtinNames.contains(reference.name)) {
        continue;
      }
      found.add(
        _warning(
          file,
          reference.span,
          LahgErrorCodes.undefinedVariable,
          'undefined name "${reference.name}"',
          suggestion:
              _insteadOfGlobal[reference.name] ??
              'declare it, import it, or receive it as a prop',
        ),
      );
    }
    found.addAll(_silent(file, module));
    for (final declaration in names.module.declarations.values) {
      if (declaration.kind == DeclarationKind.import && !declaration.used) {
        found.add(
          _warning(
            file,
            declaration.span,
            LahgErrorCodes.unusedImport,
            'unused import "${declaration.name}"',
            suggestion: 'remove it',
          ),
        );
      }
    }
    if (module.hasDefault && !found.any((d) => d.isError)) {
      // What was found in the code is not said again.
      final known = {for (final d in found) (d.file, d.code, d.line, d.column)};
      found.addAll(
        _runtime
            .tryPage(file)
            .where((d) => !known.contains((d.file, d.code, d.line, d.column))),
      );
    }
    int place(Diagnostic diagnostic) =>
        diagnostic.file == file ? diagnostic.span?.start.offset ?? 0 : 1 << 52;
    return found..sort((a, b) => place(a).compareTo(place(b)));
  }

  /// What browsers have and LAH does not, with what does the same.
  static const _insteadOfGlobal = {
    'event': 'take it as the parameter of the handler: (event) => …',
    'window': 'use cycle.window',
    'document': 'use cycle.element() for an element, cycle.on for an event',
    'setTimeout': 'use cycle.after',
    'setInterval': 'use cycle.every',
    'location': 'use cycle.navigator',
    'history': 'use cycle.navigator',
    'localStorage': 'use cycle.state with keep: true',
    'fetch': 'use cycle.query or cycle.action',
    'React': 'call the hook without "React."',
  };

  /// Code that runs, and does something else than it seems to.
  Iterable<Diagnostic> _silent(String file, SourceModule module) sync* {
    final names = module.names!;
    for (final (name, span) in names.early) {
      yield _warning(
        file,
        span,
        LahgErrorCodes.undefinedVariable,
        '"$name" is used before it is declared',
        suggestion: 'move the declaration up',
      );
    }
    for (final (declaration, span) in names.assignedConstants) {
      final name = declaration.name;
      yield _warning(
        file,
        span,
        LahgErrorCodes.constantAssigned,
        '"$name" is a const, and is assigned to again',
        suggestion: switch (declaration.value) {
          CallExpression(
            callee: MemberExpression(
              object: IdentifierExpression(name: 'cycle'),
              property: LiteralExpression(value: 'state'),
            ),
          ) =>
            'change the state with $name.value',
          CallExpression(callee: IdentifierExpression(name: 'useState')) =>
            'change the state with the function next to it',
          _ => 'declare it with let',
        },
      );
    }
    for (final (name, span) in names.duplicates) {
      yield _warning(
        file,
        span,
        LahgErrorCodes.duplicateName,
        '"$name" is declared already, and this one replaces it',
        suggestion: 'give one of them another name',
      );
    }
    for (final span in module.missingCommas) {
      yield _warning(
        file,
        span,
        LahgErrorCodes.missingComma,
        'there is no comma before this',
        suggestion: 'write one between the two items',
      );
    }
    for (final span in names.unusedMarkup) {
      yield _warning(
        file,
        span,
        LahgErrorCodes.unusedResult,
        'this markup is not shown',
        suggestion: 'write "return" before it',
      );
    }
    for (final (name, span) in names.unknownCases) {
      final meant = closestName(name, ModuleNames.statuses);
      yield _warning(
        file,
        span,
        LahgErrorCodes.incompleteView,
        'view() has no case "$name", and never shows this',
        suggestion: meant == null
            ? 'there are ${ModuleNames.statuses.join(', ')}'
            : 'did you mean "$meant"?',
      );
    }
    for (final span in names.withoutError) {
      yield _warning(
        file,
        span,
        LahgErrorCodes.incompleteView,
        'this view() shows nothing after a failure',
        suggestion:
            'add error: (problem) => <p role="alert">{problem.message}</p>',
      );
    }
    for (final (name, span) in names.unusedLists) {
      yield _warning(
        file,
        span,
        LahgErrorCodes.unusedResult,
        '"$name" makes a new list, and nothing uses it',
        suggestion: 'the old one stays as it is: give the new one a name',
      );
    }
    for (final (name, span) in names.unknownMath) {
      yield _warning(
        file,
        span,
        LahgErrorCodes.notAFunction,
        'Math has no "$name"',
        suggestion: insteadOfMath(name),
      );
    }
    for (final (name, span) in names.unknownMethods) {
      yield _warning(
        file,
        span,
        LahgErrorCodes.notAFunction,
        'there is no method "$name"',
        suggestion: insteadOf(name),
      );
    }
  }

  Iterable<Diagnostic> _checkImport(String file, ImportStatement import) sync* {
    final String target;
    try {
      target = resolve(file, import.source);
    } on LahgException catch (error) {
      yield _error(
        file,
        import.sourceSpan,
        LahgErrorCodes.importNotFound,
        error.message,
        suggestion: 'add the package to pubspec.yaml and run "dart pub get"',
      );
      return;
    }
    if (target.toLowerCase().endsWith('.css')) {
      if (!File(target).existsSync()) {
        yield _error(
          file,
          import.sourceSpan,
          LahgErrorCodes.importNotFound,
          'stylesheet not found: ${import.source}',
        );
      }
      return;
    }
    // One that is gone is "not found", as `lahg migrate` renames them.
    final imported = module(target);
    if (foreignFile(target) case final found? when imported != null) {
      yield _error(
        file,
        import.sourceSpan,
        found.code,
        found.message,
        suggestion: found.suggestion,
      );
      return;
    }
    if (imported == null) {
      yield _error(
        file,
        import.sourceSpan,
        LahgErrorCodes.importNotFound,
        'module not found: ${import.source}',
        suggestion: 'check the path; it is relative to this file',
      );
      return;
    }
    final names = imported.names;
    if (names == null) return; // does not parse: reported there
    if (import.defaultName != null && !imported.hasDefault) {
      yield _error(
        file,
        import.defaultNameSpan,
        LahgErrorCodes.missingDefaultExport,
        '${import.source} has no default export',
      );
    }
    for (final MapEntry(key: local, value: exported) in import.named.entries) {
      if (exported == 'default') {
        if (imported.hasDefault) continue;
        yield _error(
          file,
          import.namedSpans[local],
          LahgErrorCodes.missingDefaultExport,
          '${import.source} has no default export',
        );
        continue;
      }
      if (names.module.declarations.containsKey(exported)) continue;
      yield _error(
        file,
        import.namedSpans[local],
        LahgErrorCodes.exportNotFound,
        '${import.source} has no export "$exported"',
      );
    }
  }

  static Diagnostic _error(
    String file,
    SourceSpan? span,
    String code,
    String message, {
    String? suggestion,
  }) => _diagnostic(
    DiagnosticSeverity.error,
    file,
    span,
    code,
    message,
    suggestion,
  );

  static Diagnostic _warning(
    String file,
    SourceSpan? span,
    String code,
    String message, {
    String? suggestion,
  }) => _diagnostic(
    DiagnosticSeverity.warning,
    file,
    span,
    code,
    message,
    suggestion,
  );

  static Diagnostic _diagnostic(
    DiagnosticSeverity severity,
    String file,
    SourceSpan? span,
    String code,
    String message,
    String? suggestion,
  ) => Diagnostic(
    code: code,
    message: message,
    severity: severity,
    file: file,
    line: span?.start.line,
    column: span?.start.column,
    span: span,
    suggestion: suggestion,
  );
}
