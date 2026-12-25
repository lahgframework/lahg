/// A headless Chrome driven over its DevTools protocol.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Path of an installed Chrome or Chromium (`CHROME_EXECUTABLE` first), or
/// `null`.
String? findChrome() {
  final named = Platform.environment['CHROME_EXECUTABLE'];
  if (named != null) return named;
  return [
    if (Platform.isWindows)
      for (final base in ['ProgramFiles', 'ProgramFiles(x86)', 'LOCALAPPDATA'])
        '${Platform.environment[base]}\\Google\\Chrome\\Application\\chrome.exe',
    '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
    for (final name in ['google-chrome', 'chromium', 'chromium-browser'])
      '/usr/bin/$name',
  ].where((path) => File(path).existsSync()).firstOrNull;
}

/// One tab.
class Chrome {
  Chrome._(this._process, this._profile, this._socket) {
    _socket.listen((message) {
      final reply = jsonDecode(message as String) as Map<String, Object?>;
      _pending.remove(reply['id'])?.complete(reply);
    });
  }

  final Process _process;
  final Directory _profile;
  final WebSocket _socket;
  final Map<Object?, Completer<Map<String, Object?>>> _pending = {};
  int _lastId = 0;

  static Future<Chrome> launch(String executable) async {
    final profile = Directory.systemTemp.createTempSync('lahg_bench_chrome_');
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
    return Chrome._(
      process,
      profile,
      await WebSocket.connect(tab['webSocketDebuggerUrl'] as String),
    );
  }

  Future<Map<String, Object?>> send(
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
    final reply = await send('Runtime.evaluate', {
      'expression': expression,
      'awaitPromise': true,
      'returnByValue': true,
    });
    if (reply['exceptionDetails'] != null) {
      throw StateError('$expression: ${jsonEncode(reply['exceptionDetails'])}');
    }
    return (reply['result']! as Map)['value'];
  }

  /// Waits until [condition] holds.
  Future<void> until(String condition) async {
    final deadline = DateTime.now().add(const Duration(seconds: 15));
    while (DateTime.now().isBefore(deadline)) {
      try {
        if (await eval('!!($condition)') == true) return;
      } on StateError {
        // The page is just being replaced.
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    throw StateError('never happened: $condition');
  }

  Future<void> close() async {
    await send('Browser.close').then<void>((_) {}, onError: (_) {});
    await _socket.close();
    await _process.exitCode.timeout(
      const Duration(seconds: 10),
      onTimeout: () {
        _process.kill();
        return _process.exitCode;
      },
    );
    for (var i = 0; i < 20; i++) {
      try {
        return _profile.deleteSync(recursive: true);
      } on FileSystemException {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    }
  }
}
