/// A method that a handler may call on an element or the window.
class DomMethod {
  const DomMethod(
    this.summary, {
    this.needed = 0,
    this.optional = 0,
    this.options = const {},
    this.example = '',
  });

  /// What it does, in a few words.
  final String summary;

  /// How many arguments it has to be given.
  final int needed;

  /// How many more it may be given.
  final int optional;

  /// The names an object given as its argument may have; empty when it takes
  /// no object.
  final Set<String> options;

  /// The arguments of a call, as in `'[role=tab]'`.
  final String example;

  /// What is wrong with a call with [count] arguments, or `null`.
  String? problemWith(int count) {
    if (count >= needed && count <= needed + optional) return null;
    if (needed + optional == 0) return 'takes nothing';
    return optional == 0
        ? 'takes $needed argument${needed == 1 ? '' : 's'}, such as ($example)'
        : 'takes $needed to ${needed + optional} arguments, such as ($example)';
  }

  /// What is wrong with an object that has [names], or `null`.
  String? problemWithOptions(Iterable<String> names) {
    for (final name in names) {
      if (options.contains(name)) continue;
      return options.isEmpty
          ? 'takes no object'
          : 'has no option "$name": it takes ${options.join(', ')}';
    }
    return null;
  }
}

/// The method of an element that finds another one inside of it. It gives an
/// element, so it is not among [elementMethods].
const String findMethod = 'find';

/// What a handler can do with an element.
const Map<String, DomMethod> elementMethods = {
  'focus': DomMethod('moves the focus to it'),
  'blur': DomMethod('takes the focus away from it'),
  'select': DomMethod('selects the text in it'),
  'click': DomMethod('clicks it'),
  'focusFirst': DomMethod(
    'moves the focus to the first element in it',
    optional: 1,
    example: "'[role=menuitem]'",
  ),
  'focusLast': DomMethod(
    'moves the focus to the last element in it',
    optional: 1,
    example: "'[role=menuitem]'",
  ),
  'focusNext': DomMethod(
    'moves the focus to the next element in it, and from the last to the first',
    optional: 1,
    example: "'[role=menuitem]'",
  ),
  'focusPrevious': DomMethod(
    'moves the focus to the element before in it, and from the first to the '
    'last',
    optional: 1,
    example: "'[role=menuitem]'",
  ),
  'scrollIntoView': DomMethod(
    'scrolls until it is seen',
    optional: 1,
    options: {'block', 'smooth'},
    example: "{ block: 'nearest', smooth: true }",
  ),
  'scrollTo': DomMethod(
    'scrolls what is in it',
    needed: 1,
    options: {'top', 'left', 'smooth'},
    example: '{ top: 0, smooth: true }',
  ),
  'scrollBy': DomMethod(
    'scrolls what is in it, from where it is',
    needed: 1,
    options: {'top', 'left', 'smooth'},
    example: '{ left: 200 }',
  ),
  'showPopover': DomMethod('shows it, when it has the attribute popover'),
  'hidePopover': DomMethod('hides it, when it has the attribute popover'),
  'togglePopover': DomMethod(
    'shows or hides it, when it has the attribute popover',
  ),
  'placeBy': DomMethod(
    'puts it next to another element, where there is room, and keeps it there '
    'while the page scrolls',
    needed: 1,
    optional: 1,
    example: "button, 'bottom-start'",
  ),
  'submit': DomMethod('sends the form, as its button would'),
  'reset': DomMethod('gives the fields of the form their first values'),
  'play': DomMethod('plays the sound or video'),
  'pause': DomMethod('pauses the sound or video'),
};

/// What a handler can read of an element, with what it is.
///
/// These are only known in the browser, and only at that moment: nothing
/// follows them.
const Map<String, String> elementValues = {
  'width': 'how wide it is shown, in pixels',
  'height': 'how high it is shown, in pixels',
  'top': 'its upper edge, from the top of the window',
  'left': 'its left edge, from the left of the window',
  'right': 'its right edge, from the left of the window',
  'bottom': 'its lower edge, from the top of the window',
  'scrollTop': 'how far its content is scrolled down',
  'scrollLeft': 'how far its content is scrolled to the side',
  'scrollWidth': 'how wide its content is',
  'scrollHeight': 'how high its content is',
  'value': 'what is in the field',
  'checked': 'whether the box is checked',
  'text': 'the text in it',
  'exists': 'whether it is in the page',
  'isFocused': 'whether it, or something in it, has the focus',
  'isOpen': 'whether the popover, dialog or details is open',
};

/// The [elementValues] that `e.target` of an event does not have already.
bool isMeasured(String value) =>
    elementValues.containsKey(value) && value != 'value' && value != 'checked';

/// What `cycle.window` tells, with what the server takes for it. The browser
/// puts in what is true as soon as the page is there, and follows it.
const Map<String, ({Object first, String summary})> windowValues = {
  'width': (first: 1280, summary: 'how wide the window is, in pixels'),
  'height': (first: 800, summary: 'how high the window is, in pixels'),
  'scrollX': (first: 0, summary: 'how far the page is scrolled to the side'),
  'scrollY': (first: 0, summary: 'how far the page is scrolled down'),
  'isOnline': (first: true, summary: 'whether there is a network'),
  'isVisible': (first: true, summary: 'whether the page is in view'),
  'prefersDark': (first: false, summary: 'whether dark colours are preferred'),
  'prefersReducedMotion': (
    first: false,
    summary: 'whether less movement is preferred',
  ),
};

/// What a handler can do with `cycle.window`.
const Map<String, DomMethod> windowMethods = {
  'scrollTo': DomMethod(
    'scrolls the page',
    needed: 1,
    options: {'top', 'left', 'smooth'},
    example: '{ top: 0, smooth: true }',
  ),
  'scrollBy': DomMethod(
    'scrolls the page, from where it is',
    needed: 1,
    options: {'top', 'left', 'smooth'},
    example: '{ top: 400 }',
  ),
  'setTitle': DomMethod(
    'changes the title of the page',
    needed: 1,
    example: "'3 new messages'",
  ),
  'copy': DomMethod(
    'puts a text into the clipboard',
    needed: 1,
    example: 'link.value',
  ),
  'print': DomMethod('prints the page'),
  windowQuestion: DomMethod(
    'asks the visitor, and says whether they agree',
    needed: 1,
    example: "'Delete the draft?'",
  ),
};

/// The one of [windowMethods] that has an answer, which the handler waits for.
const String windowQuestion = 'confirm';

/// Which elements get to know of an event.
enum DomReach {
  /// The nearest element with a handler, from where it happened outwards.
  bubbles,

  /// The same, though the browser itself tells only the element.
  captured,

  /// Only the element it happened to.
  own,

  /// The window. Only `cycle.on` hears it.
  window,
}

/// The events that a component can handle, by the name the browser has for
/// them: `onKeyDown` is `keydown`.
const Map<String, DomReach> domEvents = {
  'click': .bubbles,
  'dblclick': .bubbles,
  'auxclick': .bubbles,
  'contextmenu': .bubbles,
  'mousedown': .bubbles,
  'mouseup': .bubbles,
  'mousemove': .bubbles,
  'mouseover': .bubbles,
  'mouseout': .bubbles,
  'mouseenter': .own,
  'mouseleave': .own,
  'pointerdown': .bubbles,
  'pointerup': .bubbles,
  'pointermove': .bubbles,
  'pointerover': .bubbles,
  'pointerout': .bubbles,
  'pointercancel': .bubbles,
  'pointerenter': .own,
  'pointerleave': .own,
  'touchstart': .bubbles,
  'touchmove': .bubbles,
  'touchend': .bubbles,
  'touchcancel': .bubbles,
  'wheel': .bubbles,
  'keydown': .bubbles,
  'keyup': .bubbles,
  'input': .bubbles,
  'beforeinput': .bubbles,
  'change': .bubbles,
  'submit': .bubbles,
  'reset': .bubbles,
  'invalid': .captured,
  'focus': .captured,
  'blur': .captured,
  'focusin': .bubbles,
  'focusout': .bubbles,
  'copy': .bubbles,
  'cut': .bubbles,
  'paste': .bubbles,
  'selectionchange': .bubbles,
  'dragstart': .bubbles,
  'drag': .bubbles,
  'dragenter': .bubbles,
  'dragover': .bubbles,
  'dragleave': .bubbles,
  'drop': .bubbles,
  'dragend': .bubbles,
  'close': .captured,
  'cancel': .captured,
  'toggle': .own,
  'beforetoggle': .own,
  'scroll': .own,
  'scrollend': .own,
  'load': .own,
  'error': .own,
  'animationstart': .bubbles,
  'animationend': .bubbles,
  'transitionend': .bubbles,
  'play': .own,
  'pause': .own,
  'ended': .own,
  'timeupdate': .own,
  'volumechange': .own,
  'loadedmetadata': .own,
  'visibilitychange': .bubbles,
  'fullscreenchange': .bubbles,
  'enterview': .own,
  'leaveview': .own,
  'resize': .window,
  'online': .window,
  'offline': .window,
  'hashchange': .window,
  'pageshow': .window,
  'pagehide': .window,
  'beforeprint': .window,
  'afterprint': .window,
};

/// The events every page listens to; for others an element says so with
/// `data-lahg-events`.
const Set<String> commonEvents = {
  'click',
  'submit',
  'change',
  'input',
  'blur',
  'close',
};

/// The events that LAHG adds to those of the browser: a part of the element
/// comes into view, and none of it is in view any more.
const Set<String> viewEvents = {'enterview', 'leaveview'};

/// Events that the browser does not wait for, so `preventDefault()` comes too
/// late for them.
const Set<String> passiveEvents = {'touchstart', 'touchmove', 'wheel'};

/// What `e` has in a handler besides `type`, `target` and `currentTarget`,
/// for the events that have it.
const Map<String, String> eventValues = {
  'key': 'the key, such as "Enter" or "a"',
  'ctrlKey': 'whether Ctrl is held',
  'shiftKey': 'whether Shift is held',
  'altKey': 'whether Alt is held',
  'metaKey': 'whether Cmd or the Windows key is held',
  'repeat': 'whether the key is being held down',
  'button': 'which button of the mouse, 0 for the main one',
  'clientX': 'where, from the left of the window',
  'clientY': 'where, from the top of the window',
  'pointerType': '"mouse", "touch" or "pen"',
  'deltaX': 'how far the wheel turned to the side',
  'deltaY': 'how far the wheel turned down',
  'data': 'the text that is dropped, pasted or typed',
  'newState': '"open" or "closed", what a popover becomes',
  'oldState': '"open" or "closed", what a popover was',
};

/// [written] as the name of an event the browser has, or `null`: `KeyDown`
/// of `onKeyDown` is `keydown`.
String? eventNamed(String written) {
  final name = switch (written.toLowerCase()) {
    'doubleclick' => 'dblclick',
    final name => name,
  };
  return domEvents.containsKey(name) ? name : null;
}
