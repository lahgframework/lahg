/// Stylesheets that pages load as files of their own.
library;

import 'dart:io';

import 'package:lahg_compiler/lahg_compiler.dart' show styleElement;

import 'build_assets.dart';
import 'cache_policy.dart';
import 'context.dart';

/// Decides how the styles of a page reach the browser.
///
/// A stylesheet in the page itself is there with the first answer, a linked one
/// takes another round trip, but only once. So the first page somebody opens
/// contains its styles and has the browser fetch the files of `lahg build` when
/// it has nothing else to do. Pages reached from there link them.
///
/// Browsers say with `Sec-Fetch-Site` where a request comes from. Whoever does
/// not say gets pages that are complete in themselves.
class PageStyles {
  /// Reads the stylesheets among [assets].
  PageStyles(BuildAssets assets)
    : _files = {
        for (final MapEntry(key: path, value: asset) in assets.files.entries)
          if (path.startsWith(BuildAssets.stylesPath))
            path.substring(BuildAssets.stylesPath.length): (
              url: asset.url,
              css: File('${assets.directory}/${asset.file}').readAsStringSync(),
            ),
      };

  final Map<String, ({String url, String css})> _files;

  bool get isEmpty => _files.isEmpty;

  /// The heading of a stylesheet among the styles of a page.
  static final RegExp _heading = RegExp(r'^/\* (.+) \*/$', multiLine: true);

  /// Rules that mean something else at the start of a stylesheet.
  static final RegExp _first = RegExp(
    '@(?:import|namespace)',
    caseSensitive: false,
  );

  static final Expando<({String written, String linked})> _inHead = Expando(
    'lahg.pageStyles',
  );

  /// The elements that bring [css], the styles of the page being rendered.
  String write(String css) {
    final parts = <String>[];
    final urls = <String>[];
    var end = 0;
    void embed(String text) {
      if (text.trim() case final rest when rest.isNotEmpty) {
        parts.add(styleElement(rest));
      }
    }

    for (final heading in _heading.allMatches(css)) {
      if (heading.start < end) continue;
      final file = _files[heading[1]];
      // Exactly the file, or the page would look different.
      if (file == null || !css.startsWith(file.css, heading.end + 1)) continue;
      final after = heading.end + 1 + file.css.length;
      if (after < css.length && css[after] != '\n') continue;
      embed(css.substring(end, heading.start));
      parts.add('<link rel="stylesheet" href="${file.url}">');
      urls.add(file.url);
      end = after;
    }
    final embedded = styleElement(css);
    if (urls.isEmpty) return embedded;
    embed(css.substring(end));
    if (parts.any(
      (part) => part.startsWith('<style') && _first.hasMatch(part),
    )) {
      return embedded;
    }

    final request = LahgContext.current?.request;
    if (request == null) return embedded;
    final linked = parts.join('\n');
    final written = switch (_loadingFor(request)) {
      _Loading.embedded => embedded,
      _Loading.ahead => [
        embedded,
        for (final url in urls) '<link rel="prefetch" href="$url" as="style">',
      ].join('\n'),
      _Loading.linked => linked,
    };
    _inHead[request] ??= (written: written, linked: linked);
    return written;
  }

  /// What [page], the answer to [request], is in every form it can have; `null`
  /// when it has only one.
  static String? identityOf(HttpRequest request, String page) {
    final styles = _inHead[request];
    if (styles == null) return null;
    final at = page.indexOf(styles.written);
    return at < 0
        ? null
        : page.replaceRange(at, at + styles.written.length, styles.linked);
  }

  static _Loading _loadingFor(HttpRequest request) {
    final headers = request.headers;
    final from = headers.value('sec-fetch-site');
    if (from == null ||
        headers.value('sec-fetch-mode') != 'navigate' ||
        !_allowsFiles(request.response.headers)) {
      return _Loading.embedded;
    }
    // What a shared cache keeps is for first visits, too, and may be older than
    // the files.
    return from == 'same-origin' && !CachePolicy.isShared(request)
        ? _Loading.linked
        : _Loading.ahead;
  }

  /// Whether the Content-Security-Policy lets a page load styles of its site.
  static bool _allowsFiles(HttpHeaders headers) {
    for (final policy
        in headers['content-security-policy'] ?? const <String>[]) {
      final sources = <String, List<String>>{};
      for (final directive in policy.split(';')) {
        final [name, ...values] = directive.trim().split(RegExp(r'\s+'));
        sources.putIfAbsent(name.toLowerCase(), () => values);
      }
      final styles =
          sources['style-src-elem'] ??
          sources['style-src'] ??
          sources['default-src'];
      if (styles != null &&
          !styles.any((e) => e == '*' || e.toLowerCase() == "'self'")) {
        return false;
      }
    }
    return true;
  }

  /// The stylesheet of this build that stands for [path], an address of an
  /// earlier one: a page that was open, or came from another server, while the
  /// application was replaced. The path is the one in [BuildAssets.files].
  String? currentOf(String path) {
    final name = _address.firstMatch(path)?[1];
    if (name == null) return null;
    final found = [
      for (final MapEntry(:key, :value) in _files.entries)
        if (_address.firstMatch(value.url)?[1] == name) key,
    ];
    return found.length == 1
        ? '${BuildAssets.stylesPath}${found.single}'
        : null;
  }

  static final RegExp _address = RegExp(
    r'^/_lahg/([^/]+)\.[0-9a-f]{10,}\.css$',
  );
}

enum _Loading { embedded, ahead, linked }
