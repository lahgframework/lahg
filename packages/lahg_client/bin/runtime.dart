/// The lahg client runtime — hypermedia for lahg pages.
///
/// Every line is Dart. `dart compile js` turns this file into `build/lahg.js`,
/// which `lahg_server` serves as [runtimeUrl] and injects into every page that
/// carries a `data-lahg-*` marker. Pages without a marker never load it, and
/// pages that load it but lose it still work: every interaction degrades to a
/// plain Post/Redirect/Get navigation.
///
/// The contract it implements (the server writes these attributes, this file
/// obeys them):
///
/// | attribute | meaning |
/// |---|---|
/// | `data-lahg-get/post/put/patch/delete` | request URL + method |
/// | `data-lahg-target` | CSS selector of the node to swap |
/// | `data-lahg-swap` | `outerHTML` (default), `innerHTML`, `beforeend` |
/// | `data-lahg-on` | triggering event (default: form→submit, field→change, else click) |
/// | `data-lahg-confirm` | `window.confirm` message shown before sending |
/// | `data-lahg-loading` | `false` disables the busy state for this element |
library;

import 'dart:js_interop';

import 'package:web/web.dart';

/// URL `lahg_server` serves this runtime from.
const String runtimeUrl = '/_lahg/runtime.js';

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

void main() {
  document.addEventListener('click', _onClick.toJS);
  document.addEventListener('submit', _onSubmit.toJS);
  document.addEventListener('change', _onChange.toJS);
}

void _onClick(Event event) => _route(event, 'click');

void _onSubmit(Event event) => _route(event, 'submit');

void _onChange(Event event) => _route(event, 'change');

/// Delegated entry point: find the nearest element with an action attribute
/// and check that this event is the one it waits for.
void _route(Event event, String type) {
  final raw = event.target;
  if (raw == null) return;
  final node = raw as Node;
  if (node.nodeType != 1) return; // ELEMENT_NODE
  final target = node as Element;

  final element = target.closest(_selector);
  if (element == null) return;

  final on = element.getAttribute('${_prefix}on') ?? _defaultEvent(element);
  if (on != type) return;

  // Submitting a form or following a link is the browser's default action;
  // once we handle it ourselves it must not happen a second time.
  if (type == 'submit' || type == 'click') event.preventDefault();

  final confirm = element.getAttribute('${_prefix}confirm');
  if (confirm != null && !window.confirm(confirm)) return;

  _enqueue(() => _act(element));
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

  _busy(element, true);
  try {
    final init = RequestInit(method: method);
    init.headers = _headers();
    if (body != null && body.isNotEmpty && method != 'GET') {
      init.body = body.toJS;
    }

    final response = await window.fetch(url.toJS, init).toDart;
    final html = (await response.text().toDart).toDart;
    if (!response.ok) {
      console.error('lahg: $method $url → ${response.status}'.toJS);
      return;
    }
    if (html.isEmpty) return; // 204 / empty body: nothing to swap
    _swap(element, html);
  } catch (error) {
    console.error('lahg: $method $url failed: $error'.toJS);
  } finally {
    _busy(element, false);
  }
}

/// Headers of every runtime request.
JSObject _headers() => <String, String>{runtimeHeader: '1'}.jsify() as JSObject;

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

String _pair(String name, String value) =>
    '${Uri.encodeQueryComponent(name)}=${Uri.encodeQueryComponent(value)}';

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
    case 'beforeend':
      current.insertAdjacentHTML('beforeend', next.innerHTML);
    default:
      current.outerHTML = next.outerHTML;
  }
}

/// Busy state while a request is in flight: a `lahg-loading` class plus a
/// `disabled` attribute, so a double click cannot fire a second request.
void _busy(Element element, bool on) {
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
void _enqueue(Future<void> Function() job) {
  _pending = _pending.then((_) => job()).catchError((Object error) {
    console.error('lahg: $error'.toJS);
  });
}
