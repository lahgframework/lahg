import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:lahg_language_server/language_server.dart';
import 'package:test/test.dart';

/// The editor's end of a connection.
class Editor {
  Editor() {
    final server = LanguageServer(
      RpcConnection(_toServer.stream, (bytes) => _received.add(bytes)),
    );
    exit = server.run();
    _received.stream.listen(_read);
  }

  final _toServer = StreamController<List<int>>();
  final _received = StreamController<List<int>>();
  late final Future<int> exit;
  final _bytes = <int>[];
  final _answers = <int, Completer<Map<String, Object?>>>{};
  final diagnostics = <String, List<Object?>>{};
  int _id = 0;

  void raw(List<int> bytes) => _toServer.add(bytes);

  Future<void> close() => _toServer.close();

  void _read(List<int> chunk) {
    _bytes.addAll(chunk);
    while (true) {
      final text = latin1.decode(_bytes);
      final match = RegExp('^Content-Length: (\\d+)\r\n\r\n').firstMatch(text);
      if (match == null) return;
      final end = match.end + int.parse(match.group(1)!);
      if (_bytes.length < end) return;
      final message = jsonDecode(
        utf8.decode(_bytes.sublist(match.end, end)),
      ) as Map<String, Object?>;
      _bytes.removeRange(0, end);
      if (message['method'] == 'textDocument/publishDiagnostics') {
        final params = message['params'] as Map;
        diagnostics[params['uri'] as String] = params['diagnostics'] as List;
      } else {
        _answers.remove(message['id'])?.complete(message);
      }
    }
  }

  static List<int> frame(Object? message) {
    final body = utf8.encode(jsonEncode(message));
    return [...ascii.encode('Content-Length: ${body.length}\r\n\r\n'), ...body];
  }

  void notify(String method, Object? params) =>
      raw(frame({'jsonrpc': '2.0', 'method': method, 'params': params}));

  Future<Map<String, Object?>> request(String method, [Object? params]) {
    final id = ++_id;
    final answer = _answers[id] = Completer();
    raw(
      frame({'jsonrpc': '2.0', 'id': id, 'method': method, 'params': params}),
    );
    return answer.future.timeout(const Duration(seconds: 10));
  }

  Future<Object?> ask(String method, [Object? params]) async {
    final answer = await request(method, params);
    expect(answer['error'], isNull);
    return answer['result'];
  }
}

void main() {
  late Directory root;
  late Editor editor;

  String uri(String path) => File('${root.path}/$path').absolute.uri.toString();

  void open(String path, String text) => editor.notify('textDocument/didOpen', {
    'textDocument': {
      'uri': uri(path),
      'languageId': 'lahg',
      'version': 1,
      'text': text,
    },
  });

  Map<String, Object?> at(String path, int line, int character) => {
    'textDocument': {'uri': uri(path)},
    'position': {'line': line, 'character': character},
  };

  setUp(() async {
    root = Directory.systemTemp.createTempSync('lahg_lsp');
    File('${root.path}/pubspec.yaml').writeAsStringSync('name: x');
    File('${root.path}/card.lah').writeAsStringSync(
      'function Card({ title }) { return <b>{title}</b>; }\nexport default Card;\n',
    );
    editor = Editor();
  });
  tearDown(() async {
    await editor.close();
    root.deleteSync(recursive: true);
  });

  Future<void> start({bool snippets = false}) async {
    final result = await editor.ask('initialize', {
      'capabilities': {
        'textDocument': {
          'completion': {
            'completionItem': {'snippetSupport': snippets},
          },
        },
      },
    }) as Map;
    final capabilities = result['capabilities'] as Map;
    expect(capabilities['definitionProvider'], isTrue);
    editor.notify('initialized', {});
  }

  test('reports problems as the text changes', () async {
    await start();
    open(
      'p.lah',
      "import Card from './card.lah';\nexport default () => <Card/>;\n",
    );
    // Notifications are handled in order, so an answer means they are done.
    await editor.ask('textDocument/documentSymbol', at('p.lah', 0, 0));
    expect(editor.diagnostics[uri('p.lah')], isEmpty);

    editor.notify('textDocument/didChange', {
      'textDocument': {'uri': uri('p.lah'), 'version': 2},
      'contentChanges': [
        {'text': "// é😀\nexport default () => <Card/>;\n"},
      ],
    });
    await editor.ask('textDocument/documentSymbol', at('p.lah', 0, 0));
    final problem = editor.diagnostics[uri('p.lah')]!.single as Map;
    expect(problem['code'], 'LAHG1009');
    expect(problem['severity'], 2);
    expect(problem['range'], {
      'start': {'line': 1, 'character': 22},
      'end': {'line': 1, 'character': 26},
    });

    editor.notify('textDocument/didClose', {
      'textDocument': {'uri': uri('p.lah')},
    });
    await editor.request('x');
    expect(editor.diagnostics[uri('p.lah')], isEmpty);
  });

  test(
    'an unsaved change in one file shows in the files that import it',
    () async {
      await start();
      open(
        'p.lah',
        "import Card from './card.lah';\nexport default () => <Card/>;\n",
      );
      open('card.lah', 'const Card = 1;\n');
      await editor.request('x');
      final problem = editor.diagnostics[uri('p.lah')]!.single as Map;
      expect(problem['code'], 'LAHG1011');
    },
  );

  test('writes places to fill in only for an editor that has them', () async {
    Future<Map<Object?, Object?>> first(String label) async =>
        (await editor.ask('textDocument/completion', at('p.lah', 0, 11))
                as List)
            .cast<Map<Object?, Object?>>()
            .firstWhere((item) => item['label'] == label);

    await start(snippets: true);
    open('p.lah', 'const a = <');
    final image = await first('img');
    expect(image['insertText'], r'img src="$1" alt="$2" />');
    expect(image['insertTextFormat'], 2);
    expect(await first('div'), isNot(contains('insertTextFormat')));
    open('p.lah', 'const a = <img src="" />');
    final alt =
        ((await editor.ask(
              'textDocument/completion',
              at('p.lah', 0, 22),
            ) as List).first
            as Map);
    expect(alt['sortText'], '0alt');

    await start();
    open('p.lah', 'const a = <');
    expect(await first('img'), isNot(contains('insertText')));
  });

  test('adds the import of a component that is picked', () async {
    await start();
    open('p.lah', "import './a.css';\n\nconst é = <");
    final items =
        await editor.ask('textDocument/completion', at('p.lah', 2, 11)) as List;
    final card = items.cast<Map>().firstWhere((i) => i['label'] == 'Card');
    expect(card['detail'], "import from './card.lah'");
    expect(card['additionalTextEdits'], [
      {
        'range': {
          'start': {'line': 0, 'character': 17},
          'end': {'line': 0, 'character': 17},
        },
        'newText': "\nimport Card from './card.lah';",
      },
    ]);
  });

  test('completes, goes to definitions and lists symbols', () async {
    await start();
    open(
      'p.lah',
      "import Card from './card.lah';\nfunction Page() {\n  return <Card/>;\n}\nexport default Page;\n",
    );
    final items =
        await editor.ask('textDocument/completion', at('p.lah', 2, 12)) as List;
    expect(
      items.map((i) => (i as Map)['label']),
      containsAll(['Card', 'Page', 'div']),
    );

    final target =
        await editor.ask('textDocument/definition', at('p.lah', 2, 12)) as Map;
    expect(target['uri'], uri('card.lah'));
    expect((target['range'] as Map)['start'], {'line': 0, 'character': 9});
    final file =
        await editor.ask('textDocument/definition', at('p.lah', 0, 20)) as Map;
    expect(file['uri'], uri('card.lah'));
    expect(
      await editor.ask('textDocument/definition', at('p.lah', 3, 1)),
      isNull,
    );

    final symbols = await editor.ask(
      'textDocument/documentSymbol',
      at('p.lah', 0, 0),
    ) as List;
    expect(symbols.map((s) => (s as Map)['name']), ['Page']);
  });

  test('explains, also in suggestions', () async {
    File('${root.path}/box.lah').writeAsStringSync(
      '// A box.\nfunction Box() { return <b />; }\nexport default Box;\n',
    );
    await start();
    open(
      'p.lah',
      "import Box from './box.lah';\nfunction Page() {\n  return <Box/>;\n}\nexport default Page;\n",
    );
    final hover =
        await editor.ask('textDocument/hover', at('p.lah', 2, 11)) as Map;
    expect((hover['contents'] as Map)['kind'], 'markdown');
    expect((hover['contents'] as Map)['value'], contains('A box.'));
    expect(hover['range'], {
      'start': {'line': 2, 'character': 10},
      'end': {'line': 2, 'character': 13},
    });
    expect(await editor.ask('textDocument/hover', at('p.lah', 3, 1)), isNull);

    final items =
        await editor.ask('textDocument/completion', at('p.lah', 2, 11)) as List;
    final box = items.cast<Map>().firstWhere((i) => i['label'] == 'Box');
    expect(box['documentation'], hover['contents']);
  });

  test('knows the server functions and pages', () async {
    File('${root.path}/app.dart')
        .writeAsStringSync("void f(app) {\n  app.rpc('tasks.list', g);\n}\n");
    Directory('${root.path}/views').createSync();
    File('${root.path}/views/about.lah').writeAsStringSync('');
    await start(snippets: true);
    open(
      'p.lah',
      "const a = cycle.query('tasks.lost');\nconst b = <a href=\"/about\">a</a>;\n",
    );
    final items =
        await editor.ask('textDocument/completion', at('p.lah', 0, 29)) as List;
    final list = items.single as Map;
    expect(list['label'], 'tasks.list');
    expect(list['textEdit'], {
      'range': {
        'start': {'line': 0, 'character': 23},
        'end': {'line': 0, 'character': 33},
      },
      'newText': 'tasks.list',
    });
    expect(
      editor.diagnostics[uri('p.lah')]!.map((d) => (d as Map)['message']),
      contains(
        'there is no server function "tasks.lost"\n'
        'did you mean "tasks.list"?',
      ),
    );

    final page =
        await editor.ask('textDocument/definition', at('p.lah', 1, 22)) as Map;
    expect(page['uri'], uri('views/about.lah'));
    open('q.lah', "const a = cycle.query('tasks.list');\n");
    final function =
        await editor.ask('textDocument/definition', at('q.lah', 0, 29)) as Map;
    expect(function['uri'], uri('app.dart'));
    expect((function['range'] as Map)['start'], {'line': 1, 'character': 10});
  });

  test('formats, and leaves alone what does not parse', () async {
    await start();
    Future<Object?> format() => editor.ask('textDocument/formatting', {
      'textDocument': {'uri': uri('p.lah')},
      'options': {'tabSize': 4, 'insertSpaces': true},
    });
    open('p.lah', 'a({\nb: 1,\n});');
    final edit = (await format() as List).single as Map;
    expect(edit['newText'], 'a({\n    b: 1,\n});\n');
    expect((edit['range'] as Map)['end'], {'line': 2, 'character': 3});
    open('p.lah', 'a({');
    expect(await format(), isNull);
  });

  test('survives bad messages', () async {
    Future<int?> code(Future<Map<String, Object?>> answer) async =>
        ((await answer)['error'] as Map?)?['code'] as int?;

    expect(await code(editor.request('textDocument/completion')), -32002);
    await start();
    expect(await code(editor.request('no/such')), -32601);
    expect(
      await code(
        editor.request('textDocument/completion', {'textDocument': 1}),
      ),
      -32602,
    );
    editor.raw(ascii.encode('Content-Length: 1\r\n\r\n{'));
    editor.notify('no/such', null);
    // Split anywhere, a message is still one message.
    final bytes = Editor.frame({
      'jsonrpc': '2.0',
      'id': 99,
      'method': 'shutdown',
    });
    final answer = editor._answers[99] = Completer();
    for (final byte in bytes) {
      editor.raw([byte]);
    }
    expect((await answer.future)['result'], isNull);
    editor.notify('exit', null);
    expect(await editor.exit, 0);
  });

  test('ends with its editor', () async {
    await start();
    await editor.close();
    expect(await editor.exit, 1);
  });
}
