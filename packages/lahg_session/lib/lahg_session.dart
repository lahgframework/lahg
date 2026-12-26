/// Browser sessions as a plugin.
///
/// The sessions themselves are part of `lahg_server`: a random identifier in
/// a cookie scripts cannot read, everything else on the server, and
/// protection against CSRF. This package adds [SessionPlugin], which sets
/// them up from validated settings, [Sessions] to end them from outside, and
/// [SessionKey] for typed values.
///
/// For the server only. A browser program that reaches this package does not
/// compile.
library;

export 'package:lahg_server/lahg_server.dart'
    show
        CsrfProtection,
        DatabaseSessionStore,
        MemorySessionStore,
        Session,
        SessionManager,
        SessionRecord,
        SessionStore,
        csrfField,
        csrfHeader;

export 'src/key.dart';
export 'src/plugin.dart';
