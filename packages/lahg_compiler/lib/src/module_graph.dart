/// Which module uses which file.
library;

/// The import graph of a set of modules, by absolute path.
///
/// Files a module depends on (other modules and stylesheets) are nodes too.
/// Cycles are allowed. Every answer is sorted, so it does not depend on the
/// order modules were loaded in.
class ModuleGraph {
  final Map<String, Set<String>> _imports = <String, Set<String>>{};
  final Map<String, Set<String>> _importers = <String, Set<String>>{};

  /// The modules whose imports are known.
  List<String> get modules => _imports.keys.toList()..sort();

  /// Whether the imports of [module] are known.
  bool contains(String module) => _imports.containsKey(module);

  /// Starts [module] over with no imports, for when it is read (again).
  void reset(String module) {
    remove(module);
    _imports[module] = <String>{};
  }

  /// Records that [module] imports [file].
  void add(String module, String file) {
    (_imports[module] ??= <String>{}).add(file);
    (_importers[file] ??= <String>{}).add(module);
  }

  /// Forgets what [module] imports. Modules that import it keep doing so.
  void remove(String module) {
    for (final file in _imports.remove(module) ?? const <String>{}) {
      final importers = _importers[file]!..remove(module);
      if (importers.isEmpty) _importers.remove(file);
    }
  }

  void clear() {
    _imports.clear();
    _importers.clear();
  }

  /// What [module] imports itself.
  List<String> importsOf(String module) => _sorted(_imports[module]);

  /// The modules that import [file] themselves.
  List<String> importersOf(String file) => _sorted(_importers[file]);

  /// [module] and everything it reaches through imports.
  List<String> closureOf(String module) => _sorted(_reach([module], _imports));

  /// [files] and every module that reaches one of them through imports: what
  /// has to be compiled again when they change.
  List<String> affectedBy(Iterable<String> files) =>
      _sorted(_reach(files, _importers));

  static Set<String> _reach(
    Iterable<String> from,
    Map<String, Set<String>> edges,
  ) {
    final seen = from.toSet();
    final pending = seen.toList();
    while (pending.isNotEmpty) {
      for (final next in edges[pending.removeLast()] ?? const <String>{}) {
        if (seen.add(next)) pending.add(next);
      }
    }
    return seen;
  }

  static List<String> _sorted(Set<String>? files) => [...?files]..sort();
}
