/// A real, headless Chrome driven over its DevTools protocol — no driver
/// binary and no package needed.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

/// Path of an installed Chrome or Chromium (`CHROME_EXECUTABLE` first), or
/// `null`.
String? findChrome() {
  final named = Platform.environment['CHROME_EXECUTABLE'];
  if (named != null) return named;
  final candidates = [
    if (Platform.isWindows)
      for (final base in ['ProgramFiles', 'ProgramFiles(x86)', 'LOCALAPPDATA'])
        '${Platform.environment[base]}\\Google\\Chrome\\Application\\chrome.exe',
    '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
    for (final name in ['google-chrome', 'chromium', 'chromium-browser'])
      '/usr/bin/$name',
  ];
  return candidates.where((path) => File(path).existsSync()).firstOrNull;
}

/// One tab.
class Chrome {
  Chrome._(this._process, this._profile, this._socket) {
    _socket.listen((message) {
      final reply = jsonDecode(message as String) as Map<String, Object?>;
      _pending.remove(reply['id'])?.complete(reply);
      if (reply['method'] == 'Runtime.exceptionThrown') {
        errors.add(jsonEncode(reply['params']));
      }
    });
  }

  final Process _process;
  final Directory _profile;
  final WebSocket _socket;
  final Map<Object?, Completer<Map<String, Object?>>> _pending = {};
  int _lastId = 0;

  /// Uncaught script errors.
  final List<String> errors = [];

  static Future<Chrome> launch(String executable) async {
    final profile = Directory.systemTemp.createTempSync('lahg_chrome_');
    final process = await Process.start(executable, [
      '--headless=new',
      '--remote-debugging-port=0',
      '--user-data-dir=${profile.path}',
      '--no-first-run',
      '--disable-gpu',
      if (Platform.environment['CI'] != null) '--no-sandbox',
      'about:blank',
    ]);
    unawaited(process.stdout.drain<void>());
    final endpoint = await process.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .map((line) => line.split('DevTools listening on ').last)
        .firstWhere((line) => line.startsWith('ws://'))
        .timeout(const Duration(seconds: 30));
    final client = HttpClient();
    final request = await client.openUrl(
      'PUT',
      Uri.parse(endpoint).replace(scheme: 'http', path: '/json/new'),
    );
    final response = await request.close();
    final tab = jsonDecode(await utf8.decodeStream(response)) as Map;
    client.close();
    final chrome = Chrome._(
      process,
      profile,
      await WebSocket.connect(tab['webSocketDebuggerUrl'] as String),
    );
    await chrome._send('Runtime.enable');
    await chrome._send('Page.enable');
    return chrome;
  }

  Future<Map<String, Object?>> _send(
    String method, [
    Map<String, Object?> params = const {},
  ]) async {
    final id = ++_lastId;
    final answer = _pending[id] = Completer();
    _socket.add(jsonEncode({'id': id, 'method': method, 'params': params}));
    final reply = await answer.future.timeout(const Duration(seconds: 20));
    if (reply['error'] != null) throw StateError('$method: ${reply['error']}');
    return reply['result']! as Map<String, Object?>;
  }

  /// The value of the JavaScript [expression], awaited if it is a promise.
  Future<Object?> eval(String expression) async {
    final reply = await _send('Runtime.evaluate', {
      'expression': expression,
      'awaitPromise': true,
      'returnByValue': true,
    });
    if (reply['exceptionDetails'] != null) {
      throw StateError('$expression: ${jsonEncode(reply['exceptionDetails'])}');
    }
    return (reply['result']! as Map)['value'];
  }

  Future<void> open(String url) async {
    await _send('Page.navigate', {'url': url});
    await until('location.href === ${jsonEncode(url)} && $_ready');
  }

  static const String _ready = "document.readyState === 'complete'";

  /// Waits until [condition] holds, or fails with what the page shows.
  Future<void> until(String condition) async {
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    while (DateTime.now().isBefore(deadline)) {
      try {
        if (await eval('!!($condition)') == true) return;
      } on StateError {
        // The page is just being replaced.
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    fail(
      'never happened: $condition\n${await eval('document.body.outerHTML')}',
    );
  }

  /// Runs [action], which leads to another page, and waits for that page.
  Future<void> navigates(Future<void> Function() action) async {
    await eval('window.__old = true');
    await action();
    await until('!window.__old && $_ready');
  }

  Future<void> click(String selector) =>
      eval('document.querySelector(${jsonEncode(selector)}).click()');

  /// Replaces the content of a field through real input events.
  Future<void> type(String selector, String text) async {
    await eval(
      '(() => { const e = document.querySelector(${jsonEncode(selector)});'
      ' e.focus(); e.select(); })()',
    );
    if (text.isEmpty) {
      await _send('Input.dispatchKeyEvent', {
        'type': 'keyDown',
        'key': 'Delete',
        'code': 'Delete',
        'windowsVirtualKeyCode': 46,
      });
    } else {
      await _send('Input.insertText', {'text': text});
    }
  }

  Future<String> text(String selector) async =>
      await eval('document.querySelector(${jsonEncode(selector)}).innerText')
          as String;

  /// Every cookie of the page, those hidden from scripts included.
  Future<List<Map<String, Object?>>> cookies() async =>
      ((await _send('Network.getCookies'))['cookies']! as List).cast();

  Future<void> close() async {
    await _send('Browser.close').then<void>((_) {}, onError: (_) {});
    await _socket.close();
    await _process.exitCode.timeout(
      const Duration(seconds: 10),
      onTimeout: () {
        _process.kill();
        return _process.exitCode;
      },
    );
    // Windows releases the profile a moment after the process is gone.
    for (var i = 0; i < 20; i++) {
      try {
        return _profile.deleteSync(recursive: true);
      } on FileSystemException {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    }
  }
}
