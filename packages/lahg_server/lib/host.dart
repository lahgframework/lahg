/// Running a lahg application under a host: what `lahg dev` and `lahg start`
/// use to drive an app without the app knowing about them.
///
/// Applications do not import this library. See [LahgHost].
library;

export 'src/bundle.dart';
export 'src/host.dart';
