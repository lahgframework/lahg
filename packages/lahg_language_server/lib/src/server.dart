/// The language server: LSP requests answered from [LahgProject].
library;

import 'dart:async';
import 'dart:io';

import 'package:lahg_compiler/lahg_compiler.dart';

import 'completion.dart';
import 'explain.dart';
import 'format.dart';
import 'module.dart';
import 'project.dart';
import 'protocol.dart';

/// Serves one editor.
///
/// Supported: diagnostics, completion, hover, go to definition, document symbols and
/// formatting. The editor sends whole documents (`TextDocumentSyncKind.Full`).
class LanguageServer {
  LanguageServer(this._connection, {this.version = '2.5.0'});

  final RpcConnection _connection;
  final String version;

  final Map<String, LahgProject> _projects = {};
  final Map<String, _Document> _documents = {};
  bool _initialized = false;

  /// Whether the editor can take a text with places to fill in.
  bool _takesSnippets = false;
  bool _shutDown = false;

  /// Runs until the editor says `exit` or goes away; completes with the exit
  /// code the protocol asks for.
  Future<int> run() {
    final done = Completer<int>();
    void finish(int code) {
      if (!done.isCompleted) done.complete(code);
    }

    _connection
        .listen((method, params, {id}) {
          if (method == 'exit') {
            finish(_shutDown ? 0 : 1);
            return null;
          }
          return _handle(method, params, id);
        })
        .then(
          (_) => finish(_shutDown ? 0 : 1),
          onError: (Object error) {
            stderr.writeln('lahg language server: $error');
            finish(1);
          },
        );
    return done.future;
  }

  Object? _handle(String method, Object? params, Object? id) {
    if (method == 'initialize') {
      _initialized = true;
      _takesSnippets = switch (params) {
        {
          'capabilities': {
            'textDocument': {
              'completion': {'completionItem': {'snippetSupport': true}},
            },
          },
        } =>
          true,
        _ => false,
      };
      return {
        'capabilities': {
          'positionEncoding': 'utf-16',
          'textDocumentSync': {'openClose': true, 'change': 1, 'save': true},
          'completionProvider': {
            'triggerCharacters': ['<', '/', '"', "'", '.'],
          },
          'hoverProvider': true,
          'definitionProvider': true,
          'documentSymbolProvider': true,
          'documentFormattingProvider': true,
        },
        'serverInfo': {'name': 'lahg', 'version': version},
      };
    }
    if (!_initialized || _shutDown) {
      if (id == null) return null;
      throw const RpcError(RpcError.notInitialized, 'not initialized');
    }
    final arguments = params is Map<String, Object?> ? params : const {};
    try {
      switch (method) {
        case 'shutdown':
          _shutDown = true;
          return null;
        case 'textDocument/didOpen':
          final document = arguments['textDocument'] as Map;
          _changed(
            document['uri'] as String,
            document['text'] as String,
            document['version'],
          );
          return null;
        case 'textDocument/didChange':
          final document = arguments['textDocument'] as Map;
          final changes = arguments['contentChanges'] as List;
          if (changes.isEmpty) return null;
          _changed(
            document['uri'] as String,
            (changes.last as Map)['text'] as String,
            document['version'],
          );
          return null;
        case 'textDocument/didClose':
          final uri = _uriOf(arguments);
          final document = _documents.remove(uri);
          if (document == null) return null;
          document.project.discard(document.path);
          _publish(uri, const [], null);
          _checkAll();
          return null;
        case 'textDocument/didSave' || 'workspace/didChangeWatchedFiles':
          _checkAll();
          return null;
        case 'textDocument/completion':
          return _complete(arguments);
        case 'textDocument/hover':
          return _hover(arguments);
        case 'textDocument/definition':
          return _define(arguments);
        case 'textDocument/documentSymbol':
          return _symbols(arguments);
        case 'textDocument/formatting':
          return _format(arguments);
      }
    } on TypeError {
      throw RpcError(RpcError.invalidParams, 'invalid parameters for $method');
    }
    if (id == null) return null; // a notification may be ignored
    throw RpcError(RpcError.methodNotFound, 'unknown method $method');
  }

  static String _uriOf(Map<Object?, Object?> arguments) =>
      (arguments['textDocument'] as Map)['uri'] as String;

  // -------------------------------------------------------------------------
  // Documents
  // -------------------------------------------------------------------------

  void _changed(String uri, String text, Object? version) {
    if (!uri.startsWith('file:')) return; // nothing to resolve imports against
    final document = _documents.putIfAbsent(uri, () {
      final path = LahgRuntime.normalizePath(Uri.parse(uri).toFilePath());
      return _Document(path, _projectOf(path));
    });
    document
      ..text = text
      ..version = version;
    document.project.edit(document.path, text);
    document.names =
        document.project.module(document.path)?.names ?? document.names;
    _checkAll();
  }

  /// The project of the file at [path]: the nearest folder above it with a
  /// `pubspec.yaml`, which is where `package:` imports are resolved from.
  LahgProject _projectOf(String path) {
    var folder = File(path).absolute.parent;
    final own = folder;
    while (!File('${folder.path}/pubspec.yaml').existsSync()) {
      if (folder.parent.path == folder.path) {
        folder = own;
        break;
      }
      folder = folder.parent;
    }
    final root = LahgRuntime.normalizePath(folder.path);
    return _projects.putIfAbsent(root, () => LahgProject(folder));
  }

  /// Checks every open document: a change in one can break the ones that
  /// import it.
  void _checkAll() {
    _documents.forEach((uri, document) {
      _publish(uri, [
        for (final diagnostic in document.project.check(document.path))
          if (diagnostic.file == document.path) diagnostic,
      ], document.version);
    });
  }

  void _publish(String uri, List<Diagnostic> diagnostics, Object? version) {
    final document = _documents[uri];
    _connection.notify('textDocument/publishDiagnostics', {
      'uri': uri,
      'version': ?version,
      'diagnostics': [
        for (final diagnostic in diagnostics)
          {
            'range': _rangeOf(diagnostic, document?.text ?? ''),
            'severity': diagnostic.isError ? 1 : 2,
            'code': diagnostic.code,
            'source': 'lahg',
            'message': [diagnostic.message, ?diagnostic.suggestion].join('\n'),
            if (diagnostic.code == LahgErrorCodes.unusedImport) 'tags': [1],
          },
      ],
    });
  }

  static Map<String, Object?> _rangeOf(Diagnostic diagnostic, String text) {
    if (diagnostic.span case final span?) return _range(span);
    // Only a position is known: mark the word there, to the end of the line
    // at most.
    final line = (diagnostic.line ?? 1) - 1;
    final column = (diagnostic.column ?? 1) - 1;
    final lines = text.split('\n');
    final rest = line < lines.length && column <= lines[line].length
        ? lines[line].substring(column)
        : '';
    final word = RegExp(r'^\w+').stringMatch(rest)?.length;
    final length = word ?? (rest.trimRight().isEmpty ? 0 : 1);
    return {
      'start': {'line': line, 'character': column},
      'end': {'line': line, 'character': column + length},
    };
  }

  static Map<String, Object?> _range(SourceSpan span) => {
    'start': _position(span.start),
    'end': _position(span.end),
  };

  static Map<String, Object?> _positionAt(String text, int offset) {
    final before = text.substring(0, offset);
    return {
      'line': '\n'.allMatches(before).length,
      'character': offset - before.lastIndexOf('\n') - 1,
    };
  }

  static Map<String, Object?> _position(SourceLocation location) => {
    'line': location.line - 1,
    'character': location.column - 1,
  };

  // -------------------------------------------------------------------------
  // Requests
  // -------------------------------------------------------------------------

  (_Document, int)? _at(Map<Object?, Object?> arguments) {
    final document = _documents[_uriOf(arguments)];
    if (document == null) return null;
    final position = arguments['position'] as Map;
    final line = position['line'] as int;
    var offset = 0;
    for (var i = 0; i < line; i++) {
      final end = document.text.indexOf('\n', offset);
      if (end < 0) return (document, document.text.length);
      offset = end + 1;
    }
    offset += position['character'] as int;
    return (document, offset.clamp(0, document.text.length));
  }

  List<Object?> _complete(Map<Object?, Object?> arguments) {
    final at = _at(arguments);
    if (at == null) return const [];
    final (document, offset) = at;
    return [
      for (final suggestion in completionsAt(
        document.project,
        document.path,
        document.text,
        offset,
        names: document.names,
      ))
        {
          'label': suggestion.label,
          'kind': switch (suggestion.kind) {
            SuggestionKind.component => 7,
            SuggestionKind.tag => 10,
            SuggestionKind.attribute => 5,
            SuggestionKind.event => 23,
            SuggestionKind.function => 3,
            SuggestionKind.variable => 6,
            SuggestionKind.keyword => 14,
            SuggestionKind.file => 17,
            SuggestionKind.value => 12,
          },
          'detail': ?suggestion.detail,
          if (suggestion.explanation case final text?)
            'documentation': {'kind': 'markdown', 'value': text},
          // Editors sort by this, or else by the label.
          if (suggestion.import case final import?)
            'additionalTextEdits': [
              {
                'range': {
                  'start': _positionAt(document.text, import.offset),
                  'end': _positionAt(document.text, import.offset),
                },
                'newText': import.text,
              },
            ],
          if (suggestion.isFirst) 'sortText': '0${suggestion.label}',
          if (suggestion.start case final start?)
            'textEdit': {
              'range': {
                'start': _positionAt(document.text, start),
                // All of the old name goes, also what is behind the cursor.
                'end': _positionAt(
                  document.text,
                  RegExp(r'[\w./:*-]*')
                      .matchAsPrefix(document.text, offset)!
                      .end,
                ),
              },
              'newText': suggestion.insert,
            }
          else if (suggestion.snippet case final snippet?
              when _takesSnippets) ...{
            'insertText': snippet,
            'insertTextFormat': 2,
          } else if (suggestion.insert != suggestion.label)
            'insertText': suggestion.insert,
        },
    ];
  }

  Map<String, Object?>? _hover(Map<Object?, Object?> arguments) {
    final at = _at(arguments);
    if (at == null) return null;
    final (document, offset) = at;
    final found = explanationAt(
      document.project,
      document.path,
      document.text,
      offset,
      names: document.names,
    );
    if (found == null) return null;
    return {
      'contents': {'kind': 'markdown', 'value': found.text},
      'range': {
        'start': _positionAt(document.text, found.start),
        'end': _positionAt(document.text, found.end),
      },
    };
  }

  Map<String, Object?>? _define(Map<Object?, Object?> arguments) {
    final at = _at(arguments);
    if (at == null) return null;
    final (document, offset) = at;
    if (nameAt(document.project, document.text, offset) case final named?) {
      final function = named.function;
      if (function == null) return _location(named.page!, null);
      final text = document.project.textOf(function.file);
      if (text == null || text.length < function.offset) return null;
      final at = _positionAt(text, function.offset);
      return {
        'uri': File(function.file).uri.toString(),
        'range': {'start': at, 'end': at},
      };
    }
    // Positions of an older version would point at the wrong text.
    final names = document.project.module(document.path)?.names;
    if (names == null) return null;

    for (final import in names.imports) {
      final span = import.sourceSpan;
      if (span == null ||
          offset < span.start.offset ||
          offset > span.end.offset) {
        continue;
      }
      try {
        final target = document.project.resolve(document.path, import.source);
        return File(target).existsSync() ? _location(target, null) : null;
      } on LahgException {
        return null;
      }
    }
    final declaration =
        names.referenceAt(offset)?.declaration ?? names.declarationAt(offset);
    if (declaration == null) return null;
    final target = definitionOf(document.project, document.path, declaration);
    return _location(target.path, target.span);
  }

  static Map<String, Object?> _location(String path, SourceSpan? span) => {
    'uri': File(path).uri.toString(),
    'range': span == null
        ? {
            'start': {'line': 0, 'character': 0},
            'end': {'line': 0, 'character': 0},
          }
        : _range(span),
  };

  List<Object?> _symbols(Map<Object?, Object?> arguments) {
    final document = _documents[_uriOf(arguments)];
    final names = document?.project.module(document.path)?.names;
    if (names == null) return const [];
    Map<String, Object?> symbol(
      String name,
      int kind,
      SourceSpan span,
      SourceSpan at,
    ) => {
      'name': name,
      'kind': kind,
      'range': _range(span),
      'selectionRange': _range(at),
    };
    return [
      for (final statement in names.statements)
        ...switch (statement) {
          FunctionDeclaration(:final name, :final nameSpan?, :final span?) => [
            symbol(name, 12, span, nameSpan),
          ],
          VariableDeclaration(
            :final name?,
            :final nameSpan?,
            :final span?,
            :final initializer,
          ) =>
            [
              symbol(
                name,
                initializer is ArrowFunctionExpression ? 12 : 13,
                span,
                nameSpan,
              ),
            ],
          _ => const [],
        },
    ];
  }

  List<Object?>? _format(Map<Object?, Object?> arguments) {
    final document = _documents[_uriOf(arguments)];
    if (document == null) return null;
    final options = arguments['options'];
    final size = options is Map ? options['tabSize'] : null;
    final String formatted;
    try {
      formatted = formatSource(document.text, indent: size is int ? size : 2);
    } on Exception {
      return null; // does not parse; the diagnostics say where
    }
    if (formatted == document.text) return const [];
    final lines = document.text.split('\n');
    return [
      {
        'range': {
          'start': {'line': 0, 'character': 0},
          'end': {'line': lines.length - 1, 'character': lines.last.length},
        },
        'newText': formatted,
      },
    ];
  }
}

class _Document {
  _Document(this.path, this.project);

  final String path;
  final LahgProject project;
  String text = '';
  Object? version;

  /// Names of the last version that parsed.
  ModuleNames? names;
}
