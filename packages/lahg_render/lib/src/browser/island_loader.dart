/// Fetching the island layer when the page turns out to need it.
library;

import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart';

import 'page.dart';

const String _island = 'data-lahg-island';
const String _hydrate = 'data-lahg-hydrate';

/// Stands in for the island layer until that is loaded.
///
/// A page without islands never loads it. One whose islands all wait
/// (`data-lahg-hydrate="visibility"`, `"interaction"`, `"idle"`) loads it when
/// the first of them is due; any other island needs it right away.
///
/// Events that reach an island in the meantime are kept and handled, in
/// order, once the layer is there. Loading is tried again after a failure,
/// and once more whenever something asks for it.
class IslandLoader implements IslandLayer {
  /// [load] fetches the code; [attach] binds the islands of the page — those
  /// given at once — and returns the loaded layer.
  IslandLoader({
    required this.load,
    required this.attach,
    this.retryDelays = const [
      Duration(milliseconds: 500),
      Duration(seconds: 2),
      Duration(seconds: 5),
    ],
  });

  final Future<void> Function() load;
  final IslandLayer Function(Set<Element> wanted) attach;

  /// How long to wait before each further attempt.
  final List<Duration> retryDelays;

  IslandLayer? _loaded;
  Future<void>? _loading;

  /// Islands that are due already.
  final Set<Element> _wanted = {};

  /// Islands that are waited for, and how to stop that.
  final Map<Element, void Function()> _watched = {};

  final List<({Element target, String type, Event event})> _kept = [];

  /// Starts the runtime.
  void start() {
    startPage(this);
    _look();
  }

  /// Decides for each island of the page when it needs the layer.
  void _look() {
    final roots = document.querySelectorAll('[$_island]');
    for (var i = 0; i < roots.length; i++) {
      final root = roots.item(i);
      if (root is! Element || _watched.containsKey(root)) continue;
      // A query of the island is asked at once, however late it is bound.
      // And one that shares state has to follow the others.
      final asks =
          (root.getAttribute('data-lahg-query')?.isNotEmpty ?? false) ||
          root.hasAttribute('data-lahg-share');
      switch (root.getAttribute(_hydrate)?.trim().toLowerCase()) {
        case 'idle' when !asks:
          _watchIdle(root);
        case 'visibility' when !asks:
          _watchVisibility(root);
        case 'interaction' when !asks:
          _watchInteraction(root);
        default:
          unawaited(_require());
          return;
      }
    }
  }

  void _due(Element root) {
    _wanted.add(root);
    unawaited(_require());
  }

  void _watchIdle(Element root) {
    final timer = Timer(Duration.zero, () => _due(root));
    _watched[root] = timer.cancel;
  }

  void _watchVisibility(Element root) {
    final observer = IntersectionObserver(
      ((JSArray<IntersectionObserverEntry> entries, JSAny? _) {
        if (entries.toDart.any((entry) => entry.isIntersecting)) _due(root);
      }).toJS,
    )..observe(root);
    _watched[root] = () => observer.disconnect();
  }

  void _watchInteraction(Element root) {
    final listener = ((Event _) => _due(root)).toJS;
    const types = ['pointerdown', 'focusin', 'keydown'];
    for (final type in types) {
      root.addEventListener(type, listener);
    }
    _watched[root] = () {
      for (final type in types) {
        root.removeEventListener(type, listener);
      }
    };
  }

  /// Loads the layer unless it is loaded or on its way.
  Future<void> _require() => _loading ??= _load();

  Future<void> _load() async {
    for (var attempt = 0; ; attempt++) {
      try {
        await load();
        break;
      } catch (error) {
        if (attempt == retryDelays.length) {
          console.error('lahg: islands could not be loaded: $error'.toJS);
          _kept.clear();
          _loading = null; // the next event tries again
          return;
        }
        await Future<void>.delayed(retryDelays[attempt]);
      }
    }
    for (final stop in _watched.values) {
      stop();
    }
    _watched.clear();
    final layer = _loaded = attach(_wanted);
    for (final (:target, :type, :event) in _kept) {
      if (target.isConnected) layer.onEvent(target, type, event);
    }
    _kept.clear();
  }

  @override
  void onEvent(Element target, String type, Event event) {
    if (_loaded case final layer?) return layer.onEvent(target, type, event);
    final handler = _handlerOf(target, type);
    final root = handler?.closest('[$_island]');
    if (handler == null || root == null) return;
    // As the layer will find: the island handles it, the browser must not.
    if (type == 'submit' || handler.closest('a[href]') != null) {
      event.preventDefault();
    }
    _kept.add((target: target, type: type, event: event));
    _due(root);
  }

  /// The nearest element from [target] up with an island binding, when that
  /// is about [type].
  static Element? _handlerOf(Element target, String type) {
    for (Element? node = target; node != null; node = node.parentElement) {
      final bindings = [
        for (final name in const [
          'data-lahg-on',
          'data-lahg-rpc',
          'data-lahg-go',
          'data-lahg-run',
        ])
          if (node.getAttribute(name)?.trimLeft() case final value?
              when value.startsWith('{'))
            value,
      ];
      if (bindings.isEmpty) continue;
      return bindings.any((value) => value.contains('"$type":')) ? node : null;
    }
    return null;
  }

  @override
  void rebind() {
    if (_loaded case final layer?) return layer.rebind();
    // The hydration payload describes the page as it was first; from here on
    // only the islands' own markers do.
    document.getElementById('__lahg_hydration__')?.remove();
    _watched.removeWhere((root, stop) {
      if (root.isConnected) return false;
      stop();
      return true;
    });
    _look();
  }

  @override
  void forget(String id) => _loaded?.forget(id);
}
