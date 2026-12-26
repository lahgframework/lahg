import 'package:lahg_server/lahg_server.dart';

/// Lets only requests through that pass [access].
///
/// Somebody opening a page without being signed in is sent to [loginPage],
/// with the address they wanted as `next`. Everything else — forms, server
/// functions, an API — is answered `401`, and `403` when somebody is signed
/// in but not allowed.
///
/// ```dart
/// app.group('/account', build, middleware: [requireSignIn()]);
/// ```
///
/// It must run after sessions. Guarding pages does not guard data: a server
/// function has an `access` of its own.
LahgMiddleware requireSignIn({
  Access access = Access.authenticated,
  String loginPage = '/login',
}) => (request, next) async {
  final context = request.context;
  if (context.principal == null && _opensPage(context)) {
    final here = context.uri.hasQuery
        ? '${context.uri.path}?${context.uri.query}'
        : context.uri.path;
    return context.send(
      RedirectResult(
        Uri(path: loginPage, queryParameters: {'next': here}).toString(),
      ),
    );
  }
  await access.check(context);
  await next();
};

bool _opensPage(LahgContext context) =>
    (context.method == 'GET' || context.method == 'HEAD') &&
    (context.headers.value('accept') ?? '').contains('text/html');

/// [address], from the `next` of a login form, if it is on this site;
/// [fallback] otherwise. Never redirect to such an address unchecked.
String safeNext(String? address, {String fallback = '/'}) =>
    address != null && isLocalRedirect(address) && address.startsWith('/')
    ? address
    : fallback;
