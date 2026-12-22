/// The lahg client runtime — its Dart source and the pipeline that turns it
/// into the browser script `lahg_server` serves.
///
/// `src/island.dart` holds the pure island engine (attribute contract and
/// expression evaluation); `bin/runtime.dart` is the DOM glue compiled to
/// `build/lahg.js`.
library;

export 'src/build.dart';
export 'src/island.dart';
