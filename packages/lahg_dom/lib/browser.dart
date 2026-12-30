/// Does in the browser what `package:lahg_dom/lahg_dom.dart` describes. Only
/// the client runtime needs it.
library;

import 'dart:js_interop';

import 'package:web/web.dart';

import 'lahg_dom.dart';

/// What the focus can go to when no selector says it.
const String _focusable =
    'a[href],button,input:not([type=hidden]),select,textarea,summary,'
    '[tabindex]:not([tabindex="-1"]),[contenteditable=true]';

/// Does [method], one of [elementMethods], with [element]. [find] gives the
/// element that an argument stands for.
///
/// Throws an [ArgumentError] when an argument makes no sense.
void runElementMethod(
  Element element,
  String method,
  List<Object?> arguments, {
  required Element? Function(Object? argument) find,
}) {
  final html = element as HTMLElement;
  final first = arguments.firstOrNull;
  switch (method) {
    case 'focus':
      html.focus();
    case 'blur':
      html.blur();
    case 'click':
      html.click();
    case 'select':
      _select(element);
    case 'focusFirst':
      _moveFocus(element, first, (items, _) => items.first);
    case 'focusLast':
      _moveFocus(element, first, (items, _) => items.last);
    case 'focusNext':
      _moveFocus(element, first, (items, at) => items[(at + 1) % items.length]);
    case 'focusPrevious':
      _moveFocus(
        element,
        first,
        (items, at) => at <= 0 ? items.last : items[at - 1],
      );
    case 'scrollIntoView':
      final options = first is Map ? first : const {};
      element.scrollIntoView(
        ScrollIntoViewOptions(
          block: '${options['block'] ?? 'nearest'}',
          inline: 'nearest',
          behavior: _behavior(options),
        ),
      );
    case 'scrollTo':
      element.scrollTo(_scroll(first));
    case 'scrollBy':
      element.scrollBy(_scroll(first));
    case 'showPopover':
      _tellWhetherOpen(element);
      if (!isShownPopover(element)) html.showPopover();
    case 'hidePopover':
      if (isShownPopover(element)) html.hidePopover();
    case 'togglePopover':
      _tellWhetherOpen(element);
      html.togglePopover();
    case 'placeBy':
      final anchor = find(first);
      if (anchor == null) {
        throw ArgumentError('placeBy() has no element to be next to');
      }
      final side = '${arguments.elementAtOrNull(1) ?? 'bottom'}';
      if (!placementSides.contains(side)) {
        throw ArgumentError(
          'placeBy() has no side "$side": use ${placementSides.join(', ')}',
        );
      }
      _placeBy(html, anchor, side);
    case 'submit':
      (element as HTMLFormElement).requestSubmit();
    case 'reset':
      (element as HTMLFormElement).reset();
    case 'play':
      // Browsers refuse it before the visitor did something, which is theirs
      // to decide.
      (element as HTMLMediaElement).play().toDart.ignore();
    case 'pause':
      (element as HTMLMediaElement).pause();
    default:
      throw ArgumentError('an element has no "$method"');
  }
}

/// The value of [element], or of none, that [elementValues] calls [name].
Object? readElementValue(Element? element, String name) {
  if (name == 'exists') return element?.isConnected ?? false;
  if (element == null) return null;
  final box = element.getBoundingClientRect();
  return switch (name) {
    'width' => box.width,
    'height' => box.height,
    'top' => box.top,
    'left' => box.left,
    'right' => box.right,
    'bottom' => box.bottom,
    'scrollTop' => element.scrollTop,
    'scrollLeft' => element.scrollLeft,
    'scrollWidth' => element.scrollWidth,
    'scrollHeight' => element.scrollHeight,
    'value' => switch (element.localName) {
      'input' => (element as HTMLInputElement).value,
      'textarea' => (element as HTMLTextAreaElement).value,
      'select' => (element as HTMLSelectElement).value,
      _ => element.getAttribute('value'),
    },
    'checked' =>
      element.localName == 'input' && (element as HTMLInputElement).checked,
    'text' => element.textContent ?? '',
    'isFocused' => element.contains(document.activeElement),
    'isOpen' => isShownPopover(element) || element.hasAttribute('open'),
    _ => throw ArgumentError('an element has no "$name"'),
  };
}

/// Whether [element] is a popover that is shown.
bool isShownPopover(Element element) {
  if (!element.hasAttribute('popover')) return false;
  try {
    return element.matches(':popover-open');
  } catch (_) {
    return false; // a browser without popovers
  }
}

/// Does [method], one of [windowMethods], with the window. The result is what
/// the visitor answers to a [windowQuestion], and `null` for the others.
Object? runWindowMethod(String method, List<Object?> arguments) {
  final first = arguments.firstOrNull;
  switch (method) {
    case 'scrollTo':
      window.scrollTo(_scroll(first));
    case 'scrollBy':
      window.scrollBy(_scroll(first));
    case 'setTitle':
      document.title = '${first ?? ''}';
    case 'copy':
      _copy('${first ?? ''}');
    case 'print':
      window.print();
    case windowQuestion:
      return window.confirm('${first ?? ''}');
    default:
      throw ArgumentError('cycle.window has no "$method"');
  }
  return null;
}

/// The value that [windowValues] calls [name], as it is now.
Object? readWindowValue(String name) => switch (name) {
  'width' => window.innerWidth,
  'height' => window.innerHeight,
  'scrollX' => window.scrollX.round(),
  'scrollY' => window.scrollY.round(),
  'isOnline' => window.navigator.onLine,
  'isVisible' => document.visibilityState != 'hidden',
  'prefersDark' => _dark.matches,
  'prefersReducedMotion' => _still.matches,
  _ => throw ArgumentError('cycle.window has no "$name"'),
};

final MediaQueryList _dark = window.matchMedia('(prefers-color-scheme: dark)');
final MediaQueryList _still = window.matchMedia(
  '(prefers-reduced-motion: reduce)',
);

/// Calls [onChange] whenever one of the window's values [names] may have
/// changed, at most once per frame. The result ends that.
void Function() watchWindow(Set<String> names, void Function() onChange) {
  var frame = 0;
  final listener = ((Event _) {
    if (frame != 0) return;
    // No frame comes while the page is hidden, and that is news as well.
    if (document.visibilityState == 'hidden') return onChange();
    frame = window.requestAnimationFrame(
      ((num _) {
        frame = 0;
        onChange();
      }).toJS,
    );
  }).toJS;
  final sources = <(EventTarget, String)>{
    for (final name in names)
      ...switch (name) {
        'width' || 'height' => [(window, 'resize')],
        'scrollX' || 'scrollY' => [(window, 'scroll')],
        'isOnline' => [(window, 'online'), (window, 'offline')],
        'isVisible' => [(document, 'visibilitychange')],
        'prefersDark' => [(_dark, 'change')],
        'prefersReducedMotion' => [(_still, 'change')],
        _ => const <(EventTarget, String)>[],
      },
  };
  final options = AddEventListenerOptions(passive: true);
  for (final (target, type) in sources) {
    target.addEventListener(type, listener, options);
  }
  return () {
    for (final (target, type) in sources) {
      target.removeEventListener(type, listener);
    }
    if (frame != 0) window.cancelAnimationFrame(frame);
  };
}

/// What [eventValues] calls the values of [event], as far as it has them.
Map<String, Object?> eventDetails(Event event) {
  final details = event as _Details;
  return {
    'key': ?details.key,
    'repeat': ?details.repeat,
    'ctrlKey': ?details.ctrlKey,
    'shiftKey': ?details.shiftKey,
    'altKey': ?details.altKey,
    'metaKey': ?details.metaKey,
    'button': ?details.button,
    'clientX': ?details.clientX,
    'clientY': ?details.clientY,
    'pointerType': ?details.pointerType,
    'deltaX': ?details.deltaX,
    'deltaY': ?details.deltaY,
    'data': ?_dataOf(event),
    'newState': ?details.newState,
    'oldState': ?details.oldState,
  };
}

/// The text that [event] brings.
String? _dataOf(Event event) {
  try {
    return switch (event.type) {
      'drop' => (event as DragEvent).dataTransfer?.getData('text/plain'),
      'paste' => (event as ClipboardEvent).clipboardData?.getData('text/plain'),
      'input' || 'beforeinput' => (event as _Details).data,
      _ => null,
    };
  } catch (_) {
    return null; // an event that somebody made up
  }
}

/// Gives the drag that [event] starts what [element] says with
/// `data-lahg-drag`. Some browsers only drag what carries something.
void startDrag(Event event, Element element) {
  if (!event.isA<DragEvent>()) return;
  final data = (event as DragEvent).dataTransfer;
  if (data == null) return;
  final text = element.getAttribute('data-lahg-drag');
  if (text != null || data.items.length == 0) {
    data.setData('text/plain', text ?? '');
  }
}

/// The parts of the many kinds of events; each has some of them.
extension type _Details._(JSObject _) implements JSObject {
  external String? get key;
  external bool? get isComposing;
  external bool? get repeat;
  external bool? get ctrlKey;
  external bool? get shiftKey;
  external bool? get altKey;
  external bool? get metaKey;
  external num? get button;
  external num? get clientX;
  external num? get clientY;
  external String? get pointerType;
  external num? get deltaX;
  external num? get deltaY;
  external String? get data;
  external String? get newState;
  external String? get oldState;
}

/// Whether [event] is the press of one of [combos]. What is pressed to compose
/// a character is not.
bool isPressOf(Event event, Iterable<KeyCombo> combos) {
  final details = event as _Details;
  final key = details.key;
  if (key == null || (details.isComposing ?? false)) return false;
  final isMac = window.navigator.platform.startsWith(RegExp('Mac|iP'));
  return combos.any(
    (combo) => combo.matches(
      key,
      ctrl: details.ctrlKey ?? false,
      shift: details.shiftKey ?? false,
      alt: details.altKey ?? false,
      meta: details.metaKey ?? false,
      isMac: isMac,
    ),
  );
}

void _select(Element element) {
  switch (element.localName) {
    case 'input':
      (element as HTMLInputElement).select();
    case 'textarea':
      (element as HTMLTextAreaElement).select();
    default:
      window.getSelection()?.selectAllChildren(element);
  }
}

String _behavior(Map<Object?, Object?> options) =>
    options['smooth'] == true && !_still.matches ? 'smooth' : 'auto';

ScrollToOptions _scroll(Object? to) {
  if (to is! Map) {
    throw ArgumentError('scrolling takes an object, such as { top: 0 }');
  }
  final options = ScrollToOptions(behavior: _behavior(to));
  if (to['top'] case final num top) options.top = top;
  if (to['left'] case final num left) options.left = left;
  return options;
}

Future<void> _copy(String text) async {
  try {
    await window.navigator.clipboard.writeText(text).toDart;
  } catch (error) {
    console.warn('lahg: the browser did not copy: $error'.toJS);
  }
}

/// Moves the focus to what [choose] takes of the elements in [element] that
/// match [selector], given which of them has it, `-1` for none.
void _moveFocus(
  Element element,
  Object? selector,
  Element Function(List<Element> items, int at) choose,
) {
  final found = element.querySelectorAll(
    selector == null ? _focusable : '$selector',
  );
  final items = [
    for (var i = 0; i < found.length; i++)
      if (found.item(i)! as Element case final item
          when item.getClientRects().length > 0 && !item.matches(':disabled'))
        item,
  ];
  if (items.isEmpty) return;
  final active = document.activeElement;
  final at = items.indexWhere((item) => item.contains(active));
  (choose(items, at) as HTMLElement).focus();
}

/// Popovers whose [_tellWhetherOpen] is taken care of.
final Expando<bool> _isTold = Expando();

/// Keeps `aria-expanded` of what controls [popover] in step with it, for
/// elements that have it: those with the `id` of the popover in their
/// `aria-controls`. A button with `popovertarget` needs none of that.
void _tellWhetherOpen(Element popover) {
  if (popover.id.isEmpty || (_isTold[popover] ?? false)) return;
  _isTold[popover] = true;
  popover.addEventListener(
    'beforetoggle',
    ((Event event) {
      if (event.target != popover) return;
      final isOpen = (event as _Details).newState == 'open';
      final controls = document.querySelectorAll(
        '[aria-expanded][aria-controls]',
      );
      for (var i = 0; i < controls.length; i++) {
        final control = controls.item(i)! as Element;
        if (control
            .getAttribute('aria-controls')!
            .split(' ')
            .contains(popover.id)) {
          control.setAttribute('aria-expanded', '$isOpen');
        }
      }
    }).toJS,
  );
}

/// The elements that were put next to another one, and where.
final Map<HTMLElement, ({Element anchor, String side})> _placed = {};
JSFunction? _follower;

void _placeBy(HTMLElement element, Element anchor, String side) {
  _placed
    ..removeWhere((element, _) => !element.isConnected)
    ..[element] = (anchor: anchor, side: side);
  _place(element, anchor, side);
  if (_follower != null) return;
  final follower = _follower = ((Event _) => _placeAll()).toJS;
  window.addEventListener('resize', follower);
  // What scrolls may be any element around the anchor.
  document.addEventListener(
    'scroll',
    follower,
    AddEventListenerOptions(passive: true, capture: true),
  );
}

void _placeAll() {
  _placed.removeWhere((element, at) {
    if (!element.isConnected ||
        !at.anchor.isConnected ||
        element.getClientRects().length == 0) {
      return true;
    }
    _place(element, at.anchor, at.side);
    return false;
  });
  final follower = _follower;
  if (_placed.isNotEmpty || follower == null) return;
  _follower = null;
  window.removeEventListener('resize', follower);
  document.removeEventListener('scroll', follower, true.toJS);
}

void _place(HTMLElement element, Element anchor, String side) {
  final by = anchor.getBoundingClientRect();
  final style = element.style;
  style
    ..setProperty('--lahg-anchor-width', '${by.width}px')
    ..position = 'fixed'
    ..margin = '0'
    ..right = 'auto'
    ..bottom = 'auto';
  // Not shown yet, as before a popover opens: it has no size until it is.
  final isHidden = element.getClientRects().length == 0;
  final display = style.display;
  if (isHidden) {
    style
      ..visibility = 'hidden'
      ..display = 'block';
  }
  final own = element.getBoundingClientRect();
  if (isHidden) {
    style
      ..visibility = ''
      ..display = display;
  }
  final place = placeBox(
    anchor: (left: by.left, top: by.top, width: by.width, height: by.height),
    size: (width: own.width, height: own.height),
    window: (
      width: document.documentElement!.clientWidth.toDouble(),
      height: window.innerHeight.toDouble(),
    ),
    side: side,
  );
  style
    ..left = '${place.left}px'
    ..top = '${place.top}px';
  element.setAttribute('data-lahg-side', place.side);
}
