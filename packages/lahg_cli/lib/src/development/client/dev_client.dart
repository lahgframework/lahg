/// The browser's side of `lahg dev`: reloads the page when it changes and
/// shows what is wrong with the application.
///
/// Compiled to JavaScript by `lahg dev` and served by its server only.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';

import 'package:web/web.dart';

const String _socketUrl = '/_lahg/dev/socket';

void main() {
  final script = document.querySelector('script[data-boot]');
  if (script != null) _Client(script).connect();
}

class _Client {
  _Client(Element script)
    : _boot = script.getAttribute('data-boot')!,
      _pages = switch (script.getAttribute('data-pages')) {
        final pages? => (jsonDecode(pages) as List).cast<String>().toSet(),
        null => const {},
      };

  /// The server this page came from.
  final String _boot;

  /// Page files this document was rendered from; empty when not known.
  final Set<String> _pages;

  final _Overlay _overlay = _Overlay();

  /// Whether this page is out of date and only waits for the application to
  /// work again.
  bool _stale = false;
  int _attempts = 0;

  /// Whether this document is itself an error report.
  bool get _isReport => document.getElementById('lahg-problems') != null;

  void connect() {
    final scheme = window.location.protocol == 'https:' ? 'wss' : 'ws';
    final socket = WebSocket('$scheme://${window.location.host}$_socketUrl');
    socket.onopen = ((Event _) => _attempts = 0).toJS;
    socket.onmessage = ((MessageEvent event) {
      final data = event.data;
      if (data.isA<JSString>()) {
        _receive(jsonDecode((data as JSString).toDart) as Map<String, Object?>);
      }
    }).toJS;
    // Also follows a failed attempt: the server restarts, or is being fixed.
    socket.onclose = ((Event _) {
      final wait = 200 * (1 << _attempts);
      if (_attempts < 4) _attempts++;
      Timer(Duration(milliseconds: wait), connect);
    }).toJS;
  }

  void _receive(Map<String, Object?> message) {
    switch (message['type']) {
      case 'hello':
        if (message['boot'] != _boot) _stale = true;
        _show(message['problems'] as List?);
      case 'problems':
        _show(message['problems'] as List?);
      case 'reload':
        if (_concerns(message['pages'])) window.location.reload();
      case 'css':
        if (_isReport) return window.location.reload();
        if (_concerns(message['pages'])) _restyle();
    }
  }

  bool _concerns(Object? pages) =>
      _isReport ||
      pages is! List ||
      _pages.isEmpty ||
      pages.any(_pages.contains);

  void _show(List<Object?>? problems) {
    if (problems != null && problems.isNotEmpty) {
      _overlay.show(problems.cast<Map<String, Object?>>());
    } else if (_stale) {
      window.location.reload();
    } else {
      _overlay.hide();
    }
  }

  /// Takes the styles of the current version of this page, and nothing else:
  /// what was typed or opened stays.
  Future<void> _restyle() async {
    final Document fresh;
    try {
      final response = await window.fetch(window.location.href.toJS).toDart;
      if (!response.ok) return;
      fresh = DOMParser().parseFromString(
        (await response.text().toDart).toDart.toJS,
        'text/html',
      );
    } catch (_) {
      return; // the server is restarting; the page reloads then
    }
    final current = document.head!.querySelectorAll('style');
    final next = fresh.head!.querySelectorAll('style');
    if (current.length != next.length) return window.location.reload();
    for (var i = 0; i < current.length; i++) {
      current.item(i)!.textContent = next.item(i)!.textContent;
    }
    final links = document.querySelectorAll('link[rel="stylesheet"]');
    for (var i = 0; i < links.length; i++) {
      final link = links.item(i)! as HTMLLinkElement;
      final url = URL(link.href);
      if (url.origin != window.location.origin) continue;
      url.searchParams.set(
        'lahg-dev',
        '${DateTime.now().millisecondsSinceEpoch}',
      );
      link.href = url.href;
    }
  }
}

/// The list of problems shown over the page.
///
/// It lives in a shadow root, out of reach of the page's styles, and is built
/// from text nodes only: source code is never parsed as markup. Styles are
/// set through the CSSOM, which a Content-Security-Policy permits.
class _Overlay {
  HTMLElement? _host;
  JSFunction? _onKey;

  void hide() {
    _host?.remove();
    _host = null;
    if (_onKey != null) document.removeEventListener('keydown', _onKey);
    _onKey = null;
  }

  void show(List<Map<String, Object?>> problems) {
    hide();
    final host = _host =
        document.createElement('lahg-dev-overlay') as HTMLElement;
    final root = host.attachShadow(ShadowRootInit(mode: 'open'));
    final panel = _add(
      root,
      'div',
      'position:fixed;inset:0;z-index:2147483647;overflow:auto;padding:2rem;'
          'box-sizing:border-box;background:rgba(16,18,23,.94);color:#e6e8ee;'
          'font:15px/1.5 system-ui,sans-serif;text-align:left;direction:ltr',
    );
    panel
      ..setAttribute('role', 'alertdialog')
      ..setAttribute('aria-label', 'Problems found by lahg dev');
    final list = _add(panel, 'div', 'max-width:60rem;margin:0 auto');
    final close = _add(
      list,
      'button',
      'float:right;padding:.25rem .75rem;border:1px solid #5b6372;'
          'border-radius:4px;background:none;color:inherit;font:inherit;'
          'cursor:pointer',
      'Close (Esc)',
    );
    close.setAttribute('type', 'button');
    close.onclick = ((Event _) => hide()).toJS;
    _add(
      list,
      'h1',
      'margin:0 0 1.5rem;font-size:1.1rem',
      problems.length == 1 ? '1 problem' : '${problems.length} problems',
    );
    for (final problem in problems) {
      _problem(list, problem);
    }
    final onKey = _onKey = ((KeyboardEvent event) {
      if (event.key == 'Escape') hide();
    }).toJS;
    document.addEventListener('keydown', onKey);
    document.documentElement!.append(host);
  }

  void _problem(HTMLElement list, Map<String, Object?> problem) {
    final section = _add(
      list,
      'section',
      'margin:0 0 1rem;padding:1rem 1.25rem;background:#1f232b;'
          'border-left:4px solid #ff6b6b;border-radius:4px',
    );
    final code = problem['code'];
    _add(
      section,
      'h2',
      'margin:0;font-size:1rem;color:#ff8f8f',
      '${_label(problem['kind'])}${code == null ? '' : ' · $code'}',
    );
    _add(
      section,
      'p',
      'margin:.5rem 0;white-space:pre-wrap;overflow-wrap:anywhere;'
          'font-family:ui-monospace,monospace',
      '${problem['message']}',
    );
    final line = problem['line'];
    if (problem['file'] case final file?) {
      final column = problem['column'];
      _add(
        section,
        'p',
        'margin:.5rem 0;color:#8ab4f8;font-family:ui-monospace,monospace',
        '$file${line == null ? '' : ':$line${column == null ? '' : ':$column'}'}',
      );
    }
    if (problem['excerpt'] case final List<Object?> excerpt) {
      final source = _add(
        section,
        'pre',
        'margin:.5rem 0;padding:.75rem;overflow-x:auto;background:#16181d;'
            'border-radius:4px;font:13px/1.5 ui-monospace,monospace',
      );
      for (final row in excerpt.cast<List<Object?>>()) {
        _add(
          source,
          'div',
          row[0] == line ? 'background:#4a2328' : '',
          '${'${row[0]}'.padLeft(4)} | ${row[1]}',
        );
      }
    }
    if (problem['suggestion'] case final suggestion?) {
      _add(section, 'p', 'margin:.5rem 0 0;color:#b8c0cc', '$suggestion');
    }
  }

  static String _label(Object? kind) => switch (kind) {
    'lexer' => 'Lexer error',
    'parser' => 'Parser error',
    'module' => 'Module error',
    'compile' => 'Compile error',
    'configuration' => 'Configuration error',
    'warning' => 'Warning',
    _ => 'Runtime error',
  };

  static HTMLElement _add(Node parent, String tag, String css, [String? text]) {
    final element = document.createElement(tag) as HTMLElement;
    element.style.cssText = css;
    if (text != null) element.textContent = text;
    parent.appendChild(element);
    return element;
  }
}
