/// Signing in and out.
///
/// * An [AuthProvider] checks credentials and says who they belong to:
///   [PasswordProvider] for accounts in a database, [CheckedBy] for
///   everything else.
/// * [Auth] turns that into a signed-in session, and back.
/// * [requireSignIn] sends visitors who are not signed in to the login page.
/// * [AuthPlugin] sets all of it up, with the routes a login form posts to.
///
/// Who is signed in is `context.principal`; what they may do is decided by
/// `Access` rules, on routes and server functions. Both are part of
/// `lahg_server`, as are password hashing and sessions. This package stores
/// nothing.
///
/// For the server only. A browser program that reaches this package does not
/// compile.
library;

export 'package:lahg_server/lahg_server.dart'
    show
        Access,
        ApiException,
        AuthSchema,
        AuthService,
        Principal,
        authenticate,
        authorize;

export 'src/auth.dart';
export 'src/guard.dart';
export 'src/plugin.dart';
export 'src/provider.dart';
