/// What an application has that a module only names in a text: server
/// functions, and the addresses of pages.
library;

import 'package:lahg_core/lahg_core.dart' show closestName;

import 'comment.dart';
import 'dart_code.dart';
import 'place.dart';

/// What a text in a module names.
enum NameKind {
  /// A server function, as in `cycle.query('tasks.list')`.
  function,

  /// A service, as in `service('tasks')`.
  service,

  /// A page, as in `cycle.navigator.to('/tasks/:id', …)`.
  page,

  /// A page that is linked to, whose address has to be whole.
  link,

  /// Where a form is sent to.
  target,
}

/// What [place] names, the texts in quotes of [text]; `null` for a text that
/// is only a text.
NameKind? namedAt(String text, Place place) {
  if (place.kind == PlaceKind.value) {
    return switch (place.attribute) {
      'href' when place.tag != 'link' => NameKind.link,
      'action' || 'formAction' => NameKind.target,
      _ => null,
    };
  }
  if (place.kind != PlaceKind.string || place.start == 0) return null;
  final before = text.substring(0, place.start - 1);
  if (_functions.any(before.contains)) return NameKind.function;
  if (_service.hasMatch(before)) return NameKind.service;
  return _pages.any(before.contains) ? NameKind.page : null;
}

final _functions = [
  RegExp(r'(?:\bcycle\s*\.\s*(?:query|action)|(?<![\w.$])rpc)\s*\(\s*$'),
  RegExp(r'\breload\s*:\s*(?:\[[^\]]*)?$'),
];
final _service = RegExp(r'(?<![\w$])service\s*\(\s*$');
final _pages = [
  RegExp(r'\bcycle\s*\.\s*navigator\s*\.\s*(?:to|replace)\s*\(\s*$'),
  RegExp(r'\bcycle\s*\.\s*action\s*\([^()]*\bopen\s*:\s*$'),
];

/// The server functions and addresses of one application.
class Application {
  Application(this.names, this._files);

  /// What its Dart code says.
  final DartNames names;

  /// The pages that are files, by their address.
  final Map<String, String> _files;

  late final Map<String, ServerFunctionName> functions = {
    for (final function in names.functions) function.name: function,
  };

  /// The services and the first parts of names, `tasks` for `tasks.list`.
  Set<String> get services => {
    for (final name in functions.keys)
      if (name.contains('.')) name.substring(0, name.lastIndexOf('.')),
  };

  /// Every address that can be opened, in order.
  List<String> get pages => {..._files.keys, ...names.pages}.toList()..sort();

  /// Every address that a form can be sent to, in order.
  List<String> get targets => names.targets.toList()..sort();

  /// The file of the page at [address], if it is one.
  String? fileOf(String address) => _files[_pathOf(address)];

  /// The function that [name] was probably meant to be; `null` when there is
  /// one of that name, when none is close, and when there may be others.
  String? intendedFunction(String name) {
    if (functions.containsKey(name) || names.hasOtherFunctions) return null;
    if (names.openServices.any((group) => name.startsWith('$group.'))) {
      return null;
    }
    return closestName(name, functions.keys);
  }

  /// The address that [address] was probably meant to be; `null` when
  /// something answers there, or could, and when none is close.
  String? intendedPage(String address) {
    final path = _pathOf(address);
    // A file of the site has an ending.
    if (path == '/' || path.split('/').last.contains('.')) return null;
    final all = {...pages, ...targets};
    if (all.any((known) => _answers(known, path))) return null;
    if (names.openGroups.any(
      (group) => group == '/' || path == group || path.startsWith('$group/'),
    )) {
      return null;
    }
    return closestName(path, all.where((known) => known != '/'));
  }

  static String _pathOf(String address) {
    final end = address.indexOf(RegExp('[?#]'));
    final path = end < 0 ? address : address.substring(0, end);
    return path.length > 1 && path.endsWith('/')
        ? path.substring(0, path.length - 1)
        : path;
  }

  static bool _answers(String pattern, String path) {
    final known = pattern.toLowerCase().split('/');
    final asked = path.toLowerCase().split('/');
    for (var i = 0; i < known.length; i++) {
      if (known[i].startsWith('*')) return true;
      if (i >= asked.length) return false;
      if (!known[i].startsWith(':') && known[i] != asked[i]) return false;
    }
    return known.length == asked.length;
  }
}

/// What [function] takes, in a few words; `null` when that is not known.
String? inputOf(ServerFunctionName function) => switch (function.takes) {
  null => null,
  [] => 'takes nothing',
  final names => 'takes ${names.join(', ')}',
};

/// Explains [function] in Markdown; [file] is its file, as one would write it.
String explainFunction(ServerFunctionName function, String file) => [
  'The server function `${function.name}`'
      '${switch (function.takes) {
        null => '',
        [] => ', which takes nothing',
        final names => ', which takes ${names.map((n) => '`$n`').join(', ')}',
      }}.',
  if (function.comment.isNotEmpty) markdownOf(function.comment),
  '*$file*',
].join('\n\n');
