/// The static files of a production build: smaller, and with addresses that
/// change with their content.
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:lahg_compiler/lahg_compiler.dart'
    show AssetManifest, minifyCss, rewriteCssUrls;
import 'package:lahg_server/lahg_server.dart'
    show BuildAsset, BuildAssets, contentTypeFor, isCompressible;
import 'package:path/path.dart' as p;

/// Prepares files that were copied to the build output in [stage].
class StaticAssets {
  StaticAssets(this.stage, {required this.minify, required this.hash});

  final Directory stage;

  /// Whether stylesheets are minified.
  final bool minify;

  /// Whether files get an address that names their content.
  final bool hash;

  /// URL path to file, relative to [stage].
  final Map<String, String> _public = {};

  final Map<String, BuildAsset> _done = {};

  /// Problems with references between the files.
  final List<String> warnings = [];

  /// Size of all stylesheets before and after they were minified.
  int cssBefore = 0;
  int cssAfter = 0;
  final Set<String> _minified = {};

  /// The start of a file's SHA-256 that its address has: 40 bits, compared
  /// only between versions of one file.
  static String digest(List<int> bytes) =>
      '${sha256.convert(bytes)}'.substring(0, 10);

  /// Adds the [file] browsers ask for as [url].
  void addPublic(String url, String file) => _public[url] = file;

  /// The files added so far: address to absolute path.
  Map<String, String> get publicFiles => {
    for (final MapEntry(:key, :value) in _public.entries)
      key: p.join(stage.path, value).replaceAll(r'\', '/'),
  };

  /// Takes [files], addresses and absolute paths, in place of [publicFiles].
  set publicFiles(Map<String, String> files) {
    _public.clear();
    for (final MapEntry(:key, :value) in files.entries) {
      _public[key] = p.relative(value, from: stage.path).replaceAll(r'\', '/');
    }
  }

  bool contains(String url) => _public.containsKey(url);

  /// Adds a file whose address [url] was decided already. [path] is the one
  /// it has without a build.
  void addFinished(String path, {required String url, required String file}) {
    final bytes = File(p.join(stage.path, file)).readAsBytesSync();
    _done[path] = BuildAsset(
      url: url,
      file: file,
      bytes: bytes.length,
      gzipBytes: _isText(path) ? gzip.encode(bytes).length : bytes.length,
      sha256: '${sha256.convert(bytes)}',
    );
  }

  static bool _isText(String path) => isCompressible(contentTypeFor(path));

  /// Stylesheets that modules import: path in the application to file.
  final Map<String, String> _imported = {};

  /// Smaller stylesheets stay in the pages.
  static const int minStylesheetBytes = 4096;

  /// Adds the stylesheet [file], which modules import as [path] of the
  /// application, and minifies it.
  void addImported(String path, String file) {
    _imported[path] = file;
    _stylesheet(file);
  }

  /// What a stylesheet must not have to mean the same as a file of its own:
  /// rules about its start, and addresses relative to the page.
  static final RegExp _needsPage = RegExp(
    r'@(?:charset|import|namespace)|image-set\(|'
    r'''url\((?!\s*["']?(?:/|[a-z][a-z0-9+.-]*:))''',
    caseSensitive: false,
  );

  /// Writes the imported stylesheets that pages can load as files, with the
  /// content that they would have in a page.
  void _writeStylesheets() {
    // Without a digest, browsers would have to ask for them with every page.
    if (!hash) return;
    final manifest = BuildAssets({..._done}).manifest;
    for (final MapEntry(key: path, value: from) in _imported.entries) {
      final css = manifest
          .rewriteCss(File(p.join(stage.path, from)).readAsStringSync())
          .trim();
      final bytes = utf8.encode(css);
      final name = p.url.basename(path);
      if (bytes.length < minStylesheetBytes ||
          !_plain.hasMatch(name) ||
          _needsPage.hasMatch(css)) {
        continue;
      }
      final url = AssetManifest.hashedPath('/_lahg/$name', digest(bytes));
      final file = 'styles/${p.url.basename(url)}';
      File(p.join(stage.path, file))
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(bytes);
      addFinished('${BuildAssets.stylesPath}$path', url: url, file: file);
    }
  }

  String _stylesheet(String file) {
    final target = File(p.join(stage.path, file));
    final css = target.readAsStringSync();
    if (!_minified.add(file)) return css;
    final result = minify ? minifyCss(css) : css;
    cssBefore += target.lengthSync();
    if (result != css) target.writeAsStringSync(result);
    cssAfter += target.lengthSync();
    return result;
  }

  /// Finishes all files. Stylesheets come after what they refer to, whose
  /// address is part of their content.
  BuildAssets finish() {
    for (final url in _public.keys.toList()..sort()) {
      _finish(url, {});
    }
    _writeStylesheets();
    return BuildAssets(_done, directory: stage.path);
  }

  /// The final address of [url]; [url] itself for a file that is still being
  /// finished, as two stylesheets that import each other are.
  String _finish(String url, Set<String> open) {
    if (_done[url] case final known?) return known.url;
    if (!open.add(url)) return url;
    final file = _public[url]!;
    if (url.toLowerCase().endsWith('.css')) {
      final css = _stylesheet(file);
      final rewritten = rewriteCssUrls(css, (target) {
        final path = _resolve(url, target);
        if (path == null) return null;
        if (!_public.containsKey(path)) {
          final plain = Uri.decodeFull(path);
          if (!_public.containsKey(plain)) {
            warnings.add('$url refers to $path, which is not there');
          }
          return null;
        }
        final hashed = _finish(path, open);
        if (hashed == path) return null;
        // Only the file name differs, so a relative address stays relative.
        final end = target.indexOf(RegExp('[?#]'));
        final written = end < 0 ? target : target.substring(0, end);
        return '${written.substring(0, written.lastIndexOf('/') + 1)}'
            '${p.url.basename(hashed)}'
            '${end < 0 ? '' : target.substring(end)}';
      });
      if (rewritten != css) {
        File(p.join(stage.path, file)).writeAsStringSync(rewritten);
      }
    }
    open.remove(url);
    addFinished(url, url: _address(url, file), file: file);
    return _done[url]!.url;
  }

  String _address(String url, String file) {
    // An address with characters that can be written in two ways is not
    // recognized reliably, so it is left alone.
    if (!hash || !_plain.hasMatch(url)) return url;
    final digest =
        '${sha256.convert(File(p.join(stage.path, file)).readAsBytesSync())}';
    for (final length in const [10, 20, 40]) {
      final hashed = AssetManifest.hashedPath(url, digest.substring(0, length));
      if (!_public.containsKey(hashed)) return hashed;
    }
    return url;
  }

  static final RegExp _plain = RegExp(r'^[A-Za-z0-9/._~-]+$');

  /// The path of the file of this site that [target], in the stylesheet
  /// [from], means.
  static String? _resolve(String from, String target) {
    if (target.isEmpty || target.startsWith('#') || target.startsWith('//')) {
      return null;
    }
    final Uri uri;
    try {
      uri = Uri.parse(target);
    } on FormatException {
      return null;
    }
    if (uri.hasScheme || uri.path.isEmpty) return null;
    return Uri.parse(from).resolveUri(Uri(path: uri.path)).path;
  }

  /// Compares what [assets] says with the files of the build in [output] and
  /// returns what does not fit.
  static List<String> verify(BuildAssets assets, Directory output) => [
    for (final MapEntry(key: path, value: asset) in assets.files.entries)
      ...() sync* {
        final file = File(p.join(output.path, asset.file));
        if (!file.existsSync()) {
          yield '${asset.file} is missing';
          return;
        }
        final bytes = file.readAsBytesSync();
        if ('${sha256.convert(bytes)}' != asset.sha256 ||
            bytes.length != asset.bytes) {
          yield '${asset.file} is not the file that was built';
        }
        if (path.startsWith('/_lahg/') && path.endsWith('.js')) {
          final text = utf8.decode(bytes);
          for (final part in _parts.allMatches(text)) {
            final url = '/_lahg/${part[1]}';
            if (!assets.files.values.any((other) => other.url == url)) {
              yield '${asset.file} loads $url, which is not part of the build';
            }
          }
        }
      }(),
  ];

  /// How the runtime names the script it loads later.
  static final RegExp _parts = RegExp(r'"(islands(?:\.\w+)?\.js)"');
}
