import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';

/// Path of an installed Chrome or Chromium (`CHROME_EXECUTABLE` first), or
/// `null`.
///
/// ```dart
/// group('in the browser', () { ... },
///     skip: findBrowser() == null ? 'needs Chrome' : null);
/// ```
///
/// With `LAHG_REQUIRE_BROWSER=1` it throws instead of returning `null`: on a
/// machine that is to run every test, a missing browser is a failure.
String? findBrowser() {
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
  final found = candidates.where((path) => File(path).existsSync()).firstOrNull;
  if (found == null && Platform.environment['LAHG_REQUIRE_BROWSER'] == '1') {
    throw StateError(
      'There is no Chrome, and LAHG_REQUIRE_BROWSER is set. Looked for:\n'
      '${candidates.join('\n')}\n'
      'CHROME_EXECUTABLE names one that is elsewhere',
    );
  }
  return found;
}

/// Starts a [Browser] and closes it after the test, or after all tests when
/// called in `setUpAll`.
Future<Browser> openBrowser() async {
  final browser = await Browser.launch();
  addTearDown(browser.close);
  return browser;
}

/// One tab of a real, headless Chrome, driven over its DevTools protocol; no
/// driver program is needed.
///
/// Clicks and keys go through the browser's own input handling, so focus moves
/// and default actions happen as they do for people.
class Browser {
  Browser._(this._process, this._profile, this._socket) {
    _socket.listen((message) {
      final reply = jsonDecode(message as String) as Map<String, Object?>;
      _pending.remove(reply['id'])?.complete(reply);
      final params = reply['params'];
      switch (reply['method']) {
        case 'Runtime.exceptionThrown':
          errors.add(jsonEncode(params));
        case 'Input.dragIntercepted':
          _dragged?.complete((params! as Map)['data']);
        case 'Runtime.consoleAPICalled':
          final call = params! as Map;
          messages.add(
            '${call['type']}: ${[for (final arg in call['args'] as List) (arg as Map)['value'] ?? arg['description']].join(' ')}',
          );
      }
    });
  }

  final Process _process;
  final Directory _profile;
  final WebSocket _socket;
  final Map<Object?, Completer<Map<String, Object?>>> _pending = {};
  int _lastId = 0;

  /// What the drag that [drag] starts carries.
  Completer<Object?>? _dragged;

  /// Uncaught script errors.
  final List<String> errors = [];

  /// What was written to the console, as `warning: text`.
  final List<String> messages = [];

  /// Starts [executable], by default the one [findBrowser] finds. Call [close]
  /// in the end; [openBrowser] does.
  static Future<Browser> launch([String? executable]) async {
    executable ??=
        findBrowser() ??
        (throw StateError('no Chrome found: set CHROME_EXECUTABLE'));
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
    final browser = Browser._(
      process,
      profile,
      await WebSocket.connect(tab['webSocketDebuggerUrl'] as String),
    );
    await browser._send('Runtime.enable');
    await browser._send('Page.enable');
    return browser;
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

  /// Opens [url], and waits for that page, or the one it redirects to.
  Future<void> open(String url) => navigates(() async {
    final answer = await _send('Page.navigate', {'url': url});
    if (answer['errorText'] case final problem?) fail('$url: $problem');
  });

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

  /// Clicks the middle of the element [selector] finds, scrolling to it
  /// first. Fails when something else lies on top.
  ///
  /// While one page fades into the next (`@view-transition`), a picture lies
  /// over all of it: this waits until that is gone.
  Future<void> click(String selector) async {
    final at = await _middleOf(selector);
    await _mouse('mousePressed', at, isDown: true);
    await _mouse('mouseReleased', at, isDown: true);
  }

  /// Moves the mouse onto the middle of the element [selector] finds, as
  /// [click] does, without pressing.
  Future<void> hover(String selector) async =>
      _mouse('mouseMoved', await _middleOf(selector));

  /// Drags the element [from] finds onto the one [to] finds. Both have to be
  /// in view together. Fails when the browser does not drag it.
  Future<void> drag(String from, String to) async {
    await _middleOf(to);
    final start = await _middleOf(from);
    final end = await _middleOf(to);
    final dragged = _dragged = Completer();
    await _send('Input.setInterceptDrags', {'enabled': true});
    try {
      await _mouse('mouseMoved', start);
      await _mouse('mousePressed', start, isDown: true);
      for (final share in [0.3, 0.6, 1]) {
        await _mouse('mouseMoved', (
          x: start.x + (end.x - start.x) * share,
          y: start.y + (end.y - start.y) * share,
        ), isDown: true);
      }
      final data = await dragged.future.timeout(
        const Duration(seconds: 5),
        onTimeout: () => fail('"$from" cannot be dragged'),
      );
      for (final type in ['dragEnter', 'dragOver', 'drop']) {
        await _send('Input.dispatchDragEvent', {
          'type': type,
          'x': end.x,
          'y': end.y,
          'data': data,
        });
      }
    } finally {
      _dragged = null;
      await _mouse('mouseReleased', end, isDown: true);
      await _send('Input.setInterceptDrags', {'enabled': false});
    }
  }

  Future<void> _mouse(
    String type,
    ({num x, num y}) at, {
    bool isDown = false,
  }) => _send('Input.dispatchMouseEvent', {
    'type': type,
    'x': at.x,
    'y': at.y,
    if (isDown) ...{'button': 'left', 'buttons': 1, 'clickCount': 1},
  });

  /// Where the element [selector] finds is, once it is in view.
  Future<({num x, num y})> _middleOf(String selector) async {
    final at = await eval('''
      (async () => {
        const frame = () => new Promise((done) => {
          requestAnimationFrame(done);
          setTimeout(done, 100);
        });
        const isFading = () => document.getAnimations().some((a) =>
            a.effect?.pseudoElement?.startsWith('::view-transition'));
        await frame();
        for (const end = Date.now() + 5000; isFading() && Date.now() < end;) {
          await frame();
        }
        const e = document.querySelector(${jsonEncode(selector)});
        if (!e) return 'there is no such element';
        e.scrollIntoView({block: 'nearest', behavior: 'instant'});
        const box = e.getBoundingClientRect();
        const x = box.left + box.width / 2, y = box.top + box.height / 2;
        const top = document.elementFromPoint(x, y);
        if (!top || !(e.contains(top) || top.closest('label')?.control === e))
          return 'it is hidden, or covered by ' + (top ? top.outerHTML.slice(0, 200) : 'nothing');
        return [x, y];
      })()''');
    if (at is! List) fail('cannot click "$selector": $at');
    return (x: at[0] as num, y: at[1] as num);
  }

  /// Presses and releases a key where the focus is: `Enter`, `Escape`, `Tab`,
  /// ` `, an arrow key, or a letter.
  Future<void> press(String key, {bool shift = false}) async {
    final code = _keys[key] ?? key.toUpperCase().codeUnitAt(0);
    final text = key == 'Enter' ? '\r' : (key.length == 1 ? key : null);
    for (final type in ['keyDown', 'keyUp']) {
      await _send('Input.dispatchKeyEvent', {
        'type': type,
        'key': key,
        'code': key == ' ' ? 'Space' : key,
        'windowsVirtualKeyCode': code,
        'modifiers': shift ? 8 : 0,
        if (type == 'keyDown') 'text': ?text,
      });
    }
  }

  static const Map<String, int> _keys = {
    'Backspace': 8, 'Tab': 9, 'Enter': 13, 'Escape': 27, ' ': 32, //
    'End': 35, 'Home': 36, 'ArrowLeft': 37, 'ArrowUp': 38, //
    'ArrowRight': 39, 'ArrowDown': 40, 'Delete': 46,
  };

  /// Whether the element [selector] finds has the focus.
  Future<bool> hasFocus(String selector) async =>
      await eval(
        'document.activeElement === '
        'document.querySelector(${jsonEncode(selector)})',
      ) ==
      true;

  /// What became different when the page turned interactive: the body now,
  /// against what the server sent. Ask before doing anything on the page.
  ///
  /// Empty when hydration left the markup alone, as it should. Values people
  /// typed are not compared, nor what the runtime keeps for itself, such as the
  /// size of the window, which the server could only guess.
  Future<List<String>> hydrationChanges() async {
    final tree = await _send('Page.getResourceTree');
    final frame = (tree['frameTree']! as Map)['frame'] as Map;
    final sent = await _send('Page.getResourceContent', {
      'frameId': frame['id'],
      'url': frame['url'],
    });
    final source = sent['base64Encoded'] == true
        ? utf8.decode(base64Decode(sent['content']! as String))
        : sent['content']! as String;
    final changes = await eval('''
      (() => {
        const changes = [];
        const sent = new DOMParser()
            .parseFromString(${jsonEncode(source)}, 'text/html');
        const name = (n) => n.nodeType === 1
            ? n.cloneNode(false).outerHTML.replace(/<\\/[^>]*>\$/, '').slice(0, 160)
            : JSON.stringify(n.data.slice(0, 80));
        const nodes = (e) => [...e.childNodes].filter((n) => n.nodeType === 1
            || n.nodeType === 3 && n.data.trim());
        // The server does not know the window: what the state holds of it is
        // right from now on, which is no change.
        const value = (e, n) => {
          const text = e.getAttribute(n);
          if (n !== 'data-lahg-state' || text === null
              || !e.hasAttribute('data-lahg-window')) {
            return text;
          }
          const state = JSON.parse(text);
          for (const fact in JSON.parse(e.getAttribute('data-lahg-window'))) {
            delete state[fact];
          }
          return JSON.stringify(state);
        };
        const compare = (a, b) => {
          if (a.nodeName !== b.nodeName) {
            changes.push(name(a) + ' became ' + name(b));
          } else if (a.nodeType === 3) {
            if (a.data !== b.data) changes.push(name(a) + ' became ' + name(b));
          } else {
            const names = new Set(
                [...a.getAttributeNames(), ...b.getAttributeNames()]);
            names.delete('data-lahg-hydrate-status');
            names.delete('data-lahg-each-scope');
            for (const n of names) {
              if (value(a, n) !== value(b, n)) {
                changes.push(n + ' of ' + name(a) + ' became '
                    + JSON.stringify(b.getAttribute(n)));
              }
            }
            const before = nodes(a), after = nodes(b);
            for (let i = 0; i < Math.max(before.length, after.length); i++) {
              if (!before[i]) changes.push('added ' + name(after[i]));
              else if (!after[i]) changes.push('removed ' + name(before[i]));
              else compare(before[i], after[i]);
            }
          }
        };
        compare(sent.body, document.body);
        return changes;
      })()''');
    return (changes! as List).cast();
  }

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

  /// Makes the window [width] × [height] pixels large, from now on and for the
  /// next pages too. 390 × 844 is a phone.
  Future<void> resize(int width, int height) => _send(
    'Emulation.setDeviceMetricsOverride',
    {'width': width, 'height': height, 'deviceScaleFactor': 1, 'mobile': false},
  );

  /// Makes the page believe that the visitor prefers [dark] colours or
  /// [reducedMotion], or that it is on [paper], as when it is printed: from now
  /// on and for the next pages too. What is not named is as the computer has it.
  Future<void> prefer({bool? dark, bool? reducedMotion, bool paper = false}) =>
      _send('Emulation.setEmulatedMedia', {
        'media': paper ? 'print' : '',
        'features': [
          if (dark != null)
            {'name': 'prefers-color-scheme', 'value': dark ? 'dark' : 'light'},
          if (reducedMotion != null)
            {
              'name': 'prefers-reduced-motion',
              'value': reducedMotion ? 'reduce' : 'no-preference',
            },
        ],
      });

  /// A picture of the whole page, also of what is not in view, as a PNG.
  Future<Uint8List> screenshot() async {
    final reply = await _send('Page.captureScreenshot', {
      'format': 'png',
      'captureBeyondViewport': true,
      'clip': {
        ...(await eval('''
(() => {
  const page = document.documentElement;
  return {x: 0, y: 0, width: page.clientWidth, height: page.scrollHeight};
})()''') as Map<String, Object?>),
        'scale': 1,
      },
    });
    return base64Decode(reply['data']! as String);
  }

  /// How much of two pictures of [screenshot] is different: 0 when they are
  /// the same, 1 when they are of another size or nothing is the same.
  ///
  /// Take both on the same computer: fonts are drawn a little differently
  /// elsewhere.
  Future<double> difference(Uint8List before, Uint8List after) async {
    final share = await eval('''
(async () => {
  const read = async (text) => {
    const bytes = Uint8Array.from(atob(text), (c) => c.charCodeAt(0));
    const image = await createImageBitmap(new Blob([bytes], {type: 'image/png'}));
    const canvas = new OffscreenCanvas(image.width, image.height);
    const context = canvas.getContext('2d');
    context.drawImage(image, 0, 0);
    return context.getImageData(0, 0, image.width, image.height);
  };
  const a = await read('${base64Encode(before)}');
  const b = await read('${base64Encode(after)}');
  if (a.width !== b.width || a.height !== b.height) return 1;
  const x = new Uint32Array(a.data.buffer), y = new Uint32Array(b.data.buffer);
  let count = 0;
  for (let i = 0; i < x.length; i++) if (x[i] !== y[i]) count++;
  return count / x.length;
})()''');
    return (share! as num).toDouble();
  }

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
