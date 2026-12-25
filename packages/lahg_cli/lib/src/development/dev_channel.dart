/// The development endpoints: the client script and the WebSocket browsers
/// hear about changes on.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:lahg_server/lahg_server.dart';

import '../diagnostics/problem.dart';
import 'overlay_page.dart';

/// Serves the development endpoints of one server and remembers what is wrong
/// with the application right now.
///
/// Exists only in processes started by `lahg dev`: nothing a built
/// application contains refers to it.
class DevChannel {
  DevChannel({required this.client, String? boot, this.hosts = const {}})
    : boot = boot ?? DateTime.now().microsecondsSinceEpoch.toRadixString(36);

  static const String clientUrl = '/_lahg/dev/client.js';
  static const String socketUrl = '/_lahg/dev/socket';

  /// Path of the compiled client script.
  final String client;

  /// Identifies this server. A browser that comes back to another one reloads.
  final String boot;

  /// Host names, besides those of this machine, the server is reached by.
  final Set<String> hosts;

  final Set<WebSocket> _sockets = {};
  List<Problem> _problems = const [];

  List<Problem> get problems => _problems;

  int get connections => _sockets.length;

  /// Answers [request] when it is for a development endpoint.
  Future<bool> handle(HttpRequest request) async {
    final path = request.uri.path;
    if (path != clientUrl && path != socketUrl) return false;
    final response = request.response;
    if (!_isTrusted(request)) {
      response.statusCode = HttpStatus.forbidden;
      await response.close();
      return true;
    }
    if (path == clientUrl) {
      if (request.method != 'GET') {
        response.statusCode = HttpStatus.methodNotAllowed;
      } else {
        final file = File(client);
        if (file.existsSync()) {
          response.headers
            ..contentType = ContentType('text', 'javascript', charset: 'utf-8')
            ..set(HttpHeaders.cacheControlHeader, 'no-store')
            ..set('X-Content-Type-Options', 'nosniff');
          response.add(file.readAsBytesSync());
        } else {
          response.statusCode = HttpStatus.notFound;
        }
      }
      await response.close();
      return true;
    }
    if (!WebSocketTransformer.isUpgradeRequest(request)) {
      response.statusCode = HttpStatus.upgradeRequired;
      await response.close();
      return true;
    }
    final socket = await WebSocketTransformer.upgrade(request);
    socket.pingInterval = const Duration(seconds: 20);
    _sockets.add(socket);
    // Nothing a browser says matters; listening is what notices it leave.
    socket.listen(
      (_) {},
      onDone: () => _sockets.remove(socket),
      onError: (_) => _sockets.remove(socket),
    );
    socket.add(jsonEncode({'type': 'hello', 'boot': boot, ..._state}));
    return true;
  }

  /// Whether [request] was sent by a page of this very server.
  ///
  /// The channel carries source code. Any site can make a browser connect to
  /// a local port, but not hide where it did so from; and a host name that
  /// was pointed at this machine to get around that is not one of ours.
  bool _isTrusted(HttpRequest request) {
    final host = request.headers.value(HttpHeaders.hostHeader);
    if (host == null) return false;
    final name = Uri.tryParse('http://$host')?.host.toLowerCase();
    if (name == null || name.isEmpty) return false;
    final local =
        name == 'localhost' ||
        name.endsWith('.localhost') ||
        InternetAddress.tryParse(name) != null;
    if (!local && !hosts.contains(name)) return false;
    final origin = request.headers.value('origin');
    if (origin == null) return request.uri.path == clientUrl;
    return Uri.tryParse(origin)?.authority == host;
  }

  Map<String, Object?> get _state => {
    'problems': [for (final problem in _problems) problem.toJson()],
  };

  /// Shows [problems] over every open page; none closes the overlay.
  void report(List<Problem> problems) {
    _problems = List.unmodifiable(problems);
    _broadcast({'type': 'problems', ..._state});
  }

  /// Asks browsers to reload: those showing one of [pages], or all of them
  /// when it is `null`.
  void reload([List<String>? pages]) =>
      _broadcast({'type': 'reload', 'pages': ?pages});

  /// Asks browsers to take over new styles without reloading.
  void restyle([List<String>? pages]) =>
      _broadcast({'type': 'css', 'pages': ?pages});

  void _broadcast(Map<String, Object?> message) {
    final text = jsonEncode(message);
    for (final socket in _sockets.toList()) {
      socket.add(text);
    }
  }

  /// [document] with the development client, told it shows [pages].
  String inject(String document, Iterable<String> pages) {
    final tag =
        '<script defer src="$clientUrl" data-boot="$boot"'
        '${pages.isEmpty ? '' : ' data-pages="${escapeHtml(jsonEncode(pages.toList()))}"'}'
        '></script>\n';
    final head = document.toLowerCase().indexOf('</head>');
    return head < 0 ? '$tag$document' : document.replaceRange(head, head, tag);
  }

  /// A page that shows [problems] and nothing else.
  HtmlResult errorPage(List<Problem> problems) => HtmlResult(
    overlayPage(problems),
    status: HttpStatus.internalServerError,
    headers: const {HttpHeaders.cacheControlHeader: 'no-store'},
  );

  Future<void> close() async {
    final sockets = _sockets.toList();
    _sockets.clear();
    await Future.wait([
      for (final socket in sockets)
        socket
            .close(WebSocketStatus.goingAway)
            .timeout(const Duration(seconds: 1), onTimeout: () => null),
    ]);
  }
}
