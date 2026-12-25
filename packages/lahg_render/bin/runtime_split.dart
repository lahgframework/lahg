/// The client runtime for production, in two scripts: one for requests and
/// swaps, which every interactive page loads, and one for islands, which is
/// fetched by pages that have some (see [IslandLoader]).
///
/// It does what `bin/runtime.dart` does. `lahg build` compiles it unless
/// `codeSplitting` is off.
library;

import 'package:lahg_render/src/browser/island_loader.dart';
import 'package:lahg_render/src/browser/islands.dart' deferred as islands;

void main() => IslandLoader(
  load: islands.loadLibrary,
  attach: (wanted) {
    islands.bindIslands(wanted);
    return islands.islandLayer;
  },
).start();
