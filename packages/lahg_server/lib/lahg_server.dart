/// lahg_server - renders lahg pages and serves them over HTTP with
/// automatic file-based routing.
///
/// A `.lah` file is a plain JSX module that acts as the page entry point:
/// it contains no HTML skeleton, and `lahg_compiler` wraps its default
/// export in a generated document. Existing `*.html` skeletons with
/// `module="*.jsx"` placeholders keep working exactly as before. Every page
/// file under the root becomes a route automatically — no manual
/// registration in your server code:
///
/// ```dart
/// import 'package:lahg_server/lahg_server.dart';
///
/// Future<void> main() async {
///   await LahgServer(root: 'app', port: 1234).start();
/// }
/// ```
///
/// When `x.html` and `x.lah` describe the same route, `.lah` wins. Source
/// files (`.html`, `.lah`, `.jsx`) are never served as static assets.
///
/// This library re-exports [lahg_compiler] (the `.lah` translator: JSX
/// engine, CSS-in-JS and the [PageCompiler] assembler), so a single import
/// gives you the whole server-side API: `Lahg`, `LahgServer`,
/// `PageCompiler`, `LahgRuntime`, `HtmlDocument`, `CssRegistry`, ...
library;

export 'package:lahg_compiler/lahg_compiler.dart';
export 'package:lahg_core/lahg_core.dart' hide closestName;
export 'package:lahg_validation/lahg_validation.dart';

export 'src/access.dart';
export 'src/auth.dart';
export 'src/build_assets.dart';
export 'src/cache_policy.dart';
export 'src/context.dart' show LahgContext, LahgRequestContext;
export 'src/delivery.dart' show isCompressible;
export 'src/errors.dart' show ApiException, NotFoundException;
export 'src/health.dart';
export 'src/lahg.dart';
export 'src/log.dart';
export 'src/middleware.dart' hide runMiddleware;
export 'src/request.dart';
export 'src/routing/route.dart';
export 'src/rpc.dart';
export 'src/security.dart';
export 'src/server.dart';
export 'src/server_function.dart';
export 'src/server_plugin.dart';
export 'src/service.dart';
export 'src/session.dart' hide sessionUserTag;
export 'src/static_files.dart' show contentTypeFor, isWebAsset;
