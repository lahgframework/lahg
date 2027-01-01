/// The part of the client runtime every interactive page needs: event
/// delegation, requests, swaps.
library;

import 'dart:async';
import 'dart:convert' show jsonDecode;
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:lahg_core/language.dart' show encodePart;
import 'package:lahg_dom/browser.dart' show startDrag;
import 'package:lahg_dom/lahg_dom.dart';
import 'package:web/web.dart';

import '../service_stub.dart' show rpcError;
import 'visitor.dart';

/// What the page layer asks of the island layer.
abstract interface class IslandLayer {
  /// [event] of [type] reached [target] and no hypermedia action took it.
  void onEvent(Element target, String type, Event event);

  /// A swap replaced part of the page.
  void rebind();

  /// The content of island [id] was replaced by a response, whose state is in
  /// the island's marker now.
  void forget(String id);
}

IslandLayer? _layer;
IslandLayer get _islands => _layer!;

/// Starts listening. Events and swaps that concern islands go to [islands].
/// Listening happens once, however often this is called.
void startPage(IslandLayer islands) {
  final started = _layer != null;
  _layer = islands;
  if (started) return;
  checkUser();
  document.addEventListener('click', _onClick.toJS);
  document.addEventListener('submit', _onSubmit.toJS);
  document.addEventListener('change', _onChange.toJS);
  document.addEventListener('input', _onInput.toJS);
  // These do not bubble, but every event passes the document on its way down.
  document.addEventListener('blur', _onBlur.toJS, true.toJS);
  document.addEventListener('close', _onClose.toJS, true.toJS);
  document.addEventListener('dragstart', _onDragStart.toJS, true.toJS);
  window.addEventListener('pageshow', _onPageShow.toJS);
  listenToHandlers();
  _scrollToItems();
}

/// The events that are listened to besides those every page needs.
final Set<String> _heard = {...commonEvents};

/// Listens to the events that elements of the page say they handle with
/// `data-lahg-events`.
void listenToHandlers() {
  final elements = document.querySelectorAll('[${_prefix}events]');
  for (var i = 0; i < elements.length; i++) {
    listenTo(elements.item(i)! as Element);
  }
}

/// Listens to the events that [element] says it handles.
void listenTo(Element element) {
  final names = element.getAttribute('${_prefix}events');
  if (names == null) return;
  for (final type in names.split(' ')) {
    if (viewEvents.contains(type)) _watchView(element);
    if (!domEvents.containsKey(type) || !_heard.add(type)) continue;
    document.addEventListener(
      type,
      ((Event event) => _route(event, type)).toJS,
      AddEventListenerOptions(
        // Passes the document on its way down, whether or not it comes back.
        capture: domEvents[type] != DomReach.bubbles,
        passive: passiveEvents.contains(type),
      ),
    );
  }
}

/// Whether an element was in view when it was last looked at. Only those that
/// are watched have a value.
final Expando<bool> _inView = Expando();

/// Tells watched elements when they come into view and when they leave it.
final IntersectionObserver _view = IntersectionObserver(
  ((JSArray<IntersectionObserverEntry> entries, JSAny? _) {
    for (final entry in entries.toDart) {
      final element = entry.target;
      if (entry.isIntersecting == _inView[element]) continue;
      _inView[element] = entry.isIntersecting;
      element.dispatchEvent(
        Event(entry.isIntersecting ? 'enterview' : 'leaveview'),
      );
    }
  }).toJS,
);

/// Dispatches the [viewEvents] of [element] from now on. One that is in view
/// already hears so soon after.
void _watchView(Element element) {
  if (_inView[element] != null) return;
  _inView[element] = false;
  _view.observe(element);
}

/// Whether an island binding of [element] is about events of [type]. In a
/// plain text, `data-lahg-on` is the trigger of a request instead.
bool handlesEvent(Element element, String type) {
  for (final name in const ['on', 'rpc', 'go', 'run']) {
    final source = element.getAttribute('$_prefix$name');
    if (source == null || !source.contains('"$type":')) continue;
    try {
      // What a call is given may have the name of an event, too.
      if (jsonDecode(source) case final Map<Object?, Object?> events
          when events.containsKey(type)) {
        return true;
      }
    } on FormatException {
      return true; // reported when it is read
    }
  }
  return false;
}

/// The element that handles an event of [type] at [target]: the nearest one
/// from there outwards, or [target] itself for events of one element.
Element? handlerOf(Element target, String type) {
  if (domEvents[type] == DomReach.own) {
    return handlesEvent(target, type) ? target : null;
  }
  for (Element? node = target; node != null; node = node.parentElement) {
    if (handlesEvent(node, type)) return node;
  }
  return null;
}

/// Header carried by every request issued from here, so the server can tell
/// a runtime request from a plain navigation.
const String runtimeHeader = 'X-Lahg';

/// `data-lahg-<method>` attributes, in resolution order.
const List<String> _actions = <String>[
  'data-lahg-get',
  'data-lahg-post',
  'data-lahg-put',
  'data-lahg-patch',
  'data-lahg-delete',
];

const String _prefix = 'data-lahg-';

/// Elements carrying any action attribute.
const String _selector =
    '[data-lahg-get],[data-lahg-post],[data-lahg-put],[data-lahg-patch],[data-lahg-delete]';

/// Input types a browser never submits (and `file`, whose contents a fetch
/// body cannot carry).
const Set<String> _unsubmitted = <String>{
  'submit',
  'button',
  'reset',
  'image',
  'file',
};

/// Elements that accept a `disabled` attribute while a request is in flight.
const Set<String> _disableable = <String>{
  'button',
  'input',
  'select',
  'textarea',
  'fieldset',
};

/// Serial queue — one request at a time, so two rapid clicks can never
/// interleave their swaps and leave the DOM showing the older response last.
Future<void> _pending = Future<void>.value();

/// The time in milliseconds. `DateTime` would bring dates and calendars along.
@JS('Date.now')
external double currentTime();

/// Header (and `<meta name="lahg-csrf">`) carrying the CSRF token of the
/// visitor's session; absent for visitors without one.
const String _csrfHeader = 'X-Lahg-CSRF';

String? _csrfToken = document
    .querySelector('meta[name="lahg-csrf"]')
    ?.getAttribute('content');

/// Every request of the runtime goes through here: it sends the CSRF token
/// and takes over a new one the server hands out after signing in or out.
///
/// The token stays on this site: another origin neither gets it nor can
/// replace it.
Future<Response> sendRequest(
  String url,
  String method, {
  Map<String, String> headers = const <String, String>{},
  String? body,
}) async {
  final local = URL(url, document.baseURI).origin == window.location.origin;

  Future<Response> send() async {
    final sent = JSObject();
    <String, String>{
      runtimeHeader: '1',
      ...headers,
      if (local) _csrfHeader: ?_csrfToken,
    }.forEach((name, value) => sent[name] = value.toJS);
    final init = RequestInit(method: method)..headers = sent;
    if (body != null) init.body = body.toJS;
    final response = await window.fetch(url.toJS, init).toDart;
    if (local) {
      _csrfToken = response.headers.get(_csrfHeader) ?? _csrfToken;
      if (response.headers.get(userHeader) case final user?) changeUser(user);
    }
    return response;
  }

  final response = await send();
  // A page left open for long: the token expired, and the refusal, which
  // came before anything ran, carries a new one.
  if (local &&
      response.status == 403 &&
      response.headers.has(_csrfHeader) &&
      rpcError((await response.clone().text().toDart).toDart)?['code'] ==
          'csrf_expired') {
    return send();
  }
  return response;
}

void _onClick(Event event) {
  _copy(event);
  _route(event, 'click');
}

void _onSubmit(Event event) => _route(event, 'submit');

void _onChange(Event event) {
  _isUsed[event.target! as JSObject] = true;
  _route(event, 'change');
}

void _onInput(Event event) {
  _isUsed[event.target! as JSObject] = true;
  _route(event, 'input');
}

/// Fields that the visitor has used since the page was loaded.
final Expando<bool> _isUsed = Expando();

/// A field that opens a page, such as a filter with
/// `onChange={(e) => cycle.navigator.setQuery({ filter: e.target.value })}`,
/// says what the page shows. When a visitor comes back, browsers keep what was
/// chosen before leaving, which belongs to the page they came back from.
///
/// One that follows the state is left to the state.
void _onPageShow(PageTransitionEvent event) {
  final fields = document.querySelectorAll(
    'select[data-lahg-go],input[data-lahg-go],'
    'select[data-lahg-run*=\'"go":\'],input[data-lahg-run*=\'"go":\']',
  );
  for (var i = 0; i < fields.length; i++) {
    final field = fields.item(i)! as Element;
    final events =
        '${field.getAttribute('${_prefix}go')}'
        '${field.getAttribute('${_prefix}run')}';
    if (!events.contains('"change":') && !events.contains('"input":')) continue;
    if (field.hasAttribute('${_prefix}value') ||
        (field.getAttribute('${_prefix}attrs')?.contains('"checked"') ??
            false) ||
        !event.persisted && (_isUsed[field] ?? false)) {
      continue;
    }
    if (field.localName == 'select') {
      _resetSelect(field as HTMLSelectElement);
    } else {
      field as HTMLInputElement;
      field
        ..value = field.defaultValue
        ..checked = field.defaultChecked;
    }
  }
}

/// Chooses what the markup of [select] has chosen, or as a browser does the
/// first option.
void _resetSelect(HTMLSelectElement select) {
  final options = select.options;
  var isChosen = false;
  for (var i = 0; i < options.length; i++) {
    final option = options.item(i)! as HTMLOptionElement;
    option.selected = option.defaultSelected;
    isChosen = isChosen || option.defaultSelected;
  }
  if (!isChosen && !select.multiple && options.length > 0) {
    select.selectedIndex = 0;
  }
}

void _onBlur(Event event) => _route(event, 'blur');

/// A `<dialog>` was closed: with Escape, by a form inside it or by the page.
void _onClose(Event event) => _route(event, 'close');

/// What is dragged carries what it says with `data-lahg-drag="text"`, which
/// the drop reads as `e.data`.
void _onDragStart(Event event) {
  final target = event.target;
  if (target == null || !target.isA<Element>()) return;
  final element = (target as Element).closest('[draggable=true]');
  if (element != null) startDrag(event, element);
}

/// Elements that [_scrollToItems] has seen. From then on the visitor scrolls.
final Expando<bool> _scrolled = Expando();

/// `data-lahg-scroll-to="[aria-current]"` on an element that scrolls: shows
/// the first match in it, in the middle if possible, when the page loads or a
/// swap brings the element. The page itself stays where it is.
void _scrollToItems() {
  final lists = document.querySelectorAll('[${_prefix}scroll-to]');
  for (var i = 0; i < lists.length; i++) {
    final list = lists.item(i)! as Element;
    if (_scrolled[list] ?? false) continue;
    _scrolled[list] = true;

    final selector = list.getAttribute('${_prefix}scroll-to')!;
    final Element? item;
    try {
      item = list.querySelector(selector);
    } catch (_) {
      console.warn('lahg: "$selector" is not a CSS selector'.toJS);
      continue;
    }
    // Nothing is selected, or it is not shown.
    if (item == null || item.getClientRects().length == 0) continue;

    final from = list.getBoundingClientRect();
    final to = item.getBoundingClientRect();
    list.scrollBy(
      ScrollToOptions(
        left: to.left + to.width / 2 - from.left - from.width / 2,
        top: to.top + to.height / 2 - from.top - from.height / 2,
        behavior: 'instant',
      ),
    );
  }
}

/// What takes away the message in an element, see [_copy].
final Expando<Timer> _messages = Expando();

/// A click on `data-lahg-copy="pre"` copies the text of the nearest `pre`: the
/// first one in the closest element around the button that has one. The
/// `role="status"` next to the button says for two seconds how it went.
///
/// Browsers copy on `https:` and `localhost` only. Where they refuse, the text
/// is selected, so that the visitor can copy it.
Future<void> _copy(Event event) async {
  final target = event.target as Node?;
  if (target == null || target.nodeType != 1) return; // ELEMENT_NODE
  final button = (target as Element).closest('[${_prefix}copy]');
  if (button == null) return;

  final selector = button.getAttribute('${_prefix}copy')!;
  Element? source;
  for (
    Element? near = button;
    near != null && source == null;
    near = near.parentElement
  ) {
    source = near.querySelector(selector);
  }
  if (source == null) {
    console.warn('lahg: nothing to copy matches "$selector"'.toJS);
    return;
  }

  var outcome = 'copied';
  try {
    // The end of the line after a command would run it in a terminal.
    final text = _valueOf(source) ?? (source.textContent ?? '').trimRight();
    await window.navigator.clipboard.writeText(text).toDart;
  } catch (_) {
    outcome = 'uncopied';
    if (source.isA<HTMLInputElement>()) {
      (source as HTMLInputElement).select();
    } else if (source.isA<HTMLTextAreaElement>()) {
      (source as HTMLTextAreaElement).select();
    } else {
      window.getSelection()?.selectAllChildren(source);
    }
  }

  final status = button.parentElement?.querySelector(
    ':scope > [role="status"]',
  );
  if (status == null) return;
  status.textContent = button.getAttribute('$_prefix$outcome') ?? '';
  _messages[status]?.cancel();
  _messages[status] = Timer(
    const Duration(seconds: 2),
    () => status.textContent = '',
  );
}

/// Delegated entry point: an explicit hypermedia action answers first (it
/// always wins over an island binding on the same element), then the island
/// bindings of the nearest handler — an `rpc()` call there before a local
/// update of the same event.
void _route(Event event, String type) {
  final raw = event.target;
  if (raw == null) return;
  final node = raw as Node;
  if (node.nodeType != 1) return; // ELEMENT_NODE
  final target = node as Element;

  // Layer 1: hypermedia — `data-lahg-get/post/...` plus its trigger event.
  final actionElement = target.closest(_selector);
  if (actionElement != null) {
    final on = _hypermediaEvent(actionElement);
    if (on == type) {
      // Submitting a form or following a link is the browser's default
      // action; once we handle it ourselves it must not happen twice.
      if (type == 'submit' || type == 'click') event.preventDefault();

      final confirm = actionElement.getAttribute('${_prefix}confirm');
      if (confirm != null && !window.confirm(confirm)) return;

      enqueue(() => _act(actionElement));
      return;
    }
  }

  // Layer 2: island state updates.
  _islands.onEvent(target, type, event);
}

/// The event an element reacts to when `data-lahg-on` is a plain string.
/// A JSON object is the island form of the same attribute and never acts
/// as a trigger name here.
String _hypermediaEvent(Element element) {
  final on = element.getAttribute('${_prefix}on');
  if (on != null && !on.trimLeft().startsWith('{')) return on;
  return _defaultEvent(element);
}

/// Event an element reacts to when `data-lahg-on` is absent.
String _defaultEvent(Element element) {
  switch (element.tagName.toLowerCase()) {
    case 'form':
      return 'submit';
    case 'select':
    case 'textarea':
      return 'change';
    case 'input':
      final type = (element.getAttribute('type') ?? 'text').toLowerCase();
      // Buttons fire on click; value fields fire when they lose focus.
      return _unsubmitted.contains(type) ? 'click' : 'change';
    default:
      return 'click';
  }
}

/// The action of [element]: `data-lahg-post="/x"` → `POST /x`.
({String method, String url})? _actionOf(Element element) {
  for (final attribute in _actions) {
    final url = element.getAttribute(attribute);
    if (url != null && url.isNotEmpty) {
      return (
        method: attribute.substring(_prefix.length).toUpperCase(),
        url: url,
      );
    }
  }
  return null;
}

/// Runs one interaction: serialise, request, swap.
Future<void> _act(Element element) async {
  final action = _actionOf(element);
  if (action == null) return;
  final method = action.method;
  var url = action.url;
  final body = _bodyOf(element);

  // A GET carries its payload in the query string — a body would be dropped.
  if (method == 'GET' && body != null && body.isNotEmpty) {
    url = url.contains('?') ? '$url&$body' : '$url?$body';
  }

  setBusy(element, true);
  try {
    final response = await sendRequest(
      url,
      method,
      body: body != null && body.isNotEmpty && method != 'GET' ? body : null,
    );
    final contentType = response.headers.get('content-type') ?? '';
    final text = (await response.text().toDart).toDart;
    if (!response.ok) {
      console.error('lahg: $method $url → ${response.status}'.toJS);
      return;
    }
    if (contentType.contains('application/json')) {
      // A JSON answer carries state for an island (or an error envelope),
      // never markup — feeding it to the HTML parser would paint raw JSON
      // into the page. Handlers that want a swap must answer HTML.
      console.warn('lahg: $method $url answered JSON; nothing to swap'.toJS);
      return;
    }
    if (text.isEmpty) return; // 204 / empty body: nothing to swap
    _swap(element, text);
  } catch (error) {
    console.error('lahg: $method $url failed: $error'.toJS);
  } finally {
    setBusy(element, false);
  }
}

/// Request body: the containing form (urlencoded), or the element itself.
String? _bodyOf(Element element) {
  final form = element.tagName.toLowerCase() == 'form'
      ? element as HTMLFormElement
      : _closestForm(element);
  if (form != null) return _serialize(form);

  final name = element.getAttribute('name');
  if (name == null || name.isEmpty) return null;
  final value = _valueOf(element);
  if (value == null) return null;
  return _pair(name, value);
}

HTMLFormElement? _closestForm(Element element) {
  final form = element.closest('form');
  return form == null ? null : form as HTMLFormElement;
}

/// A single named control outside a form — `checked` boxes submit their
/// value (or `on`), unchecked ones submit nothing, exactly like a browser.
String? _valueOf(Element element) {
  switch (element.tagName.toLowerCase()) {
    case 'input':
      final input = element as HTMLInputElement;
      final type = (input.getAttribute('type') ?? 'text').toLowerCase();
      if (_unsubmitted.contains(type)) return null;
      if (type == 'checkbox' || type == 'radio') {
        if (!input.checked) return null;
        return input.value.isEmpty ? 'on' : input.value;
      }
      return input.value;
    case 'select':
      return (element as HTMLSelectElement).value;
    case 'textarea':
      return (element as HTMLTextAreaElement).value;
    default:
      return null;
  }
}

/// Serialises a form the way a browser would: named, enabled, successful
/// controls only; unchecked boxes omitted; multi-selects expanded.
String _serialize(HTMLFormElement form) {
  final parts = <String>[];
  final controls = form.elements;
  for (var i = 0; i < controls.length; i++) {
    final control = controls.item(i);
    if (control == null) continue;

    final name = control.getAttribute('name');
    if (name == null || name.isEmpty) continue;
    if (control.hasAttribute('disabled')) continue;

    switch (control.tagName.toLowerCase()) {
      case 'input':
        final input = control as HTMLInputElement;
        final type = (input.getAttribute('type') ?? 'text').toLowerCase();
        if (_unsubmitted.contains(type)) continue;
        if (type == 'checkbox' || type == 'radio') {
          if (input.checked) {
            parts.add(_pair(name, input.value.isEmpty ? 'on' : input.value));
          }
          continue;
        }
        parts.add(_pair(name, input.value));
      case 'select':
        final select = control as HTMLSelectElement;
        if (select.multiple) {
          final options = select.options;
          for (var j = 0; j < options.length; j++) {
            final option = options.item(j);
            if (option == null) continue;
            final flagged = option as HTMLOptionElement;
            if (flagged.selected && !flagged.hasAttribute('disabled')) {
              parts.add(_pair(name, flagged.value));
            }
          }
        } else {
          parts.add(_pair(name, select.value));
        }
      case 'textarea':
        parts.add(_pair(name, (control as HTMLTextAreaElement).value));
      default:
        continue; // <button> and friends are never submitted
    }
  }
  return parts.join('&');
}

String _pair(String name, String value) => '${_part(name)}=${_part(value)}';

/// As forms are sent, with `+` for a space.
String _part(String text) => encodePart(text).replaceAll('%20', '+');

/// Replaces [element]'s target node with the same node taken from the
/// response document — the whole point of the runtime: the page updates
/// without navigating, so scroll position and focus survive.
void _swap(Element element, String html) {
  final selector = element.getAttribute('${_prefix}target');
  if (selector == null || selector.isEmpty) {
    console.warn('lahg: data-lahg-target is required to swap'.toJS);
    return;
  }

  final parsed = DOMParser().parseFromString(html.toJS, 'text/html');
  final next = parsed.querySelector(selector);
  if (next == null) {
    console.warn('lahg: target "$selector" missing from response'.toJS);
    return;
  }
  final current = document.querySelector(selector);
  if (current == null) {
    console.warn('lahg: target "$selector" is missing'.toJS);
    return;
  }

  switch (element.getAttribute('${_prefix}swap') ?? 'outerHTML') {
    case 'innerHTML':
      current.innerHTML = next.innerHTML;
      // Swapping the inside of an island root: the new content was rendered
      // from the response's state, so that state replaces the live one.
      final state = next.getAttribute('${_prefix}state');
      if (state != null && current.hasAttribute('${_prefix}island')) {
        current.setAttribute('${_prefix}state', state);
        _islands.forget(current.getAttribute('${_prefix}island') ?? '');
      }
    case 'beforeend':
      current.insertAdjacentHTML('beforeend', next.innerHTML);
    default:
      current.outerHTML = next.outerHTML;
  }

  // The response carries its own islands: parse their state and apply their
  // bindings so the swapped-in markup is live immediately.
  listenToHandlers();
  _islands.rebind();
  _scrollToItems();
}

/// Busy state while a request is in flight: a `lahg-loading` class plus a
/// `disabled` attribute, so a double click cannot fire a second request.
void setBusy(Element element, bool on) {
  final flag = element.getAttribute('${_prefix}loading');
  if (flag == 'false' || flag == '0') return;

  if (on) {
    var state = '1';
    if (_disableable.contains(element.tagName.toLowerCase()) &&
        !element.hasAttribute('disabled')) {
      element.setAttribute('disabled', '');
      state = 'disabled';
    }
    element.setAttribute('${_prefix}busy', state);
    element.classList.add('lahg-loading');
  } else {
    final state = element.getAttribute('${_prefix}busy');
    if (state == null) return;
    if (state == 'disabled') element.removeAttribute('disabled');
    element.removeAttribute('${_prefix}busy');
    element.classList.remove('lahg-loading');
  }
}

/// Appends [job] to the serial queue; failures are logged, never thrown —
/// a broken interaction must not stop the next one from running.
void enqueue(Future<void> Function() job) {
  _pending = _pending.then((_) => job()).catchError((Object error) {
    console.error('lahg: $error'.toJS);
  });
}
