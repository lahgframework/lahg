/// A text as part of an address, and back.
///
/// The browser has functions for that. Those of Dart bring everything for
/// UTF-8 along, which each page would load.
library;

export 'encoding_vm.dart' if (dart.library.js_interop) 'encoding_browser.dart';
