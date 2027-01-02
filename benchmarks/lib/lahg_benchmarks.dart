/// Benchmarks of the lahg framework; run them with `bin/benchmark.dart`.
library;

export 'src/build_suite.dart' show buildSuite;
export 'src/chrome.dart' show Chrome, findChrome;
export 'src/compiler_suite.dart' show compilerSuite;
export 'src/fixtures.dart';
export 'src/http_suite.dart'
    show FixtureServer, httpSuite, load, productionSuite, serveFixture;
export 'src/hydration_suite.dart' show hydrationSuite, runtimeSize;
export 'src/measure.dart';
export 'src/memory_suite.dart' show memorySuite;
export 'src/report.dart';
export 'src/ssr_suite.dart' show pagesApp, ssrPages, ssrSuite;
export 'src/streaming_suite.dart' show streamingSuite;
export 'src/weight_suite.dart' show stylesheetsOf, visitWeight, weightSuite;
