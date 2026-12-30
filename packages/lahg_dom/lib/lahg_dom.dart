/// What a component of LAHG may do with the page in the browser: the methods
/// and values of elements and of the window, the events and the keys.
///
/// This library is the contract, in plain Dart. The compiler checks components
/// against it, the language server completes from it, and the browser runtime
/// does what it says with `package:lahg_dom/browser.dart`.
library;

export 'src/contract.dart';
export 'src/keys.dart';
export 'src/placement.dart';
