/// Names that are almost others: attributes, props and methods.
library;

import 'package:lahg_core/lahg_core.dart' show closestName;

import 'html.dart';
import 'members.dart';
import 'module.dart';
import 'needs.dart';

/// The attribute that [name] on the HTML element [tag] was probably meant to
/// be; `null` when there is one of that name, and when none is close.
String? intendedAttribute(String tag, String name) {
  // Two letters are almost anything, and what is in an <svg> has its own.
  if (name.length < 3 || !_knownTags.contains(tag)) return null;
  final written = name.toLowerCase();
  if (_known.contains(written) || written.startsWith('data-')) return null;
  if (name.contains(':') ||
      name.contains('-') && !written.startsWith('aria-')) {
    return null;
  }
  if (RegExp('^on[A-Z]').hasMatch(name)) {
    return _events.contains(written) ? null : closestName(name, htmlEvents);
  }
  return closestName(name, [
    ...?attributesOf[tag],
    ...?htmlFlags[tag],
    ...commonAttributes,
    ..._everywhere,
    if (written.startsWith('aria-')) ..._aria,
  ]);
}

/// The prop of [component] that [name] was probably meant to be, where the tag
/// has [given]; `null` when it takes [name], and when none is close.
String? intendedProp(ComponentProps component, String name, Set<String> given) {
  if (component.isOpen || const {'key', 'ref', 'children'}.contains(name)) {
    return null;
  }
  final taken = {for (final prop in component.props) prop.name};
  return taken.contains(name)
      ? null
      : closestName(name, taken.difference(given));
}

/// Whether a text, a list or a number has a method [name].
bool hasMethod(String name) =>
    name == 'contains' ||
    plainMembers.any((members) => members.containsKey(name));

/// What to do instead of calling the method [name], which there is not.
String insteadOf(String name) {
  if (_instead[name] case final known?) return known;
  final meant = closestName(name, [
    for (final members in plainMembers) ...members.keys,
  ]);
  return meant == null
      ? 'prepare the value in Dart, and pass it as a prop'
      : 'did you mean "$meant"?';
}

/// Methods of JavaScript that LAH does not have, and that are hardly the name
/// of anything else.
bool isForeignMethod(String name) => _foreign.contains(name);

const _foreign = {
  'toSorted', 'flatMap', 'splice', 'unshift', 'reduceRight', //
  'findLast', 'findLastIndex', 'toReversed', 'localeCompare', 'matchAll',
  'toLocaleString', 'toLocaleDateString', 'toLocaleTimeString',
  'toLocaleLowerCase', 'toLocaleUpperCase', 'codePointAt',
};

const _instead = {
  'push': 'make a new list: [...list, item]',
  'unshift': 'make a new list: [item, ...list]',
  'pop': 'make a new list: list.slice(0, -1)',
  'shift': 'make a new list: list.slice(1)',
  'splice': 'use toSpliced, which makes a new list',
  'toReversed': 'use reverse, which makes a new list',
  'toSorted': 'use sort, which makes a new list',
  'flatMap': 'use map, and then flat',
};

/// What to do instead of `Math.[name]`, which there is not.
String insteadOfMath(String name) => switch (name) {
  'pow' => 'write a ** b',
  'sqrt' => 'write a ** 0.5',
  'trunc' => 'use Math.floor, or Math.ceil below zero',
  'random' => 'choose it in Dart, and pass it as a prop',
  _ => switch (closestName(name, mathMembers.keys)) {
    final meant? => 'did you mean "$meant"?',
    null => 'there are ${mathMembers.keys.join(', ')}',
  },
};

final Set<String> _knownTags = {...htmlTags, 'col', 'colgroup', 'meter', 'area'}
  ..remove('svg');

/// What every element may have, besides what is proposed.
const _everywhere = ['style', 'hidden', 'draggable', 'contentEditable'];

const _aria = [
  'aria-activedescendant', 'aria-atomic', 'aria-autocomplete', 'aria-busy', //
  'aria-checked', 'aria-colcount', 'aria-colindex', 'aria-colspan',
  'aria-details', 'aria-disabled', 'aria-errormessage', 'aria-flowto',
  'aria-haspopup', 'aria-invalid', 'aria-keyshortcuts', 'aria-level',
  'aria-modal', 'aria-multiline', 'aria-multiselectable', 'aria-orientation',
  'aria-owns', 'aria-placeholder', 'aria-posinset', 'aria-pressed',
  'aria-readonly', 'aria-relevant', 'aria-required', 'aria-roledescription',
  'aria-rowcount', 'aria-rowindex', 'aria-rowspan', 'aria-selected',
  'aria-setsize', 'aria-sort', 'aria-valuemax', 'aria-valuemin',
  'aria-valuenow', 'aria-valuetext', 'aria-braillelabel',
  'aria-brailleroledescription', 'aria-description',
];

/// The events of browsers, in small letters.
const _events = {
  'onabort', 'onafterprint', 'onanimationcancel', 'onanimationend', //
  'onanimationiteration', 'onanimationstart', 'onauxclick', 'onbeforeinput',
  'onbeforematch', 'onbeforeprint', 'onbeforetoggle', 'onbeforeunload',
  'onblur', 'oncancel', 'oncanplay', 'oncanplaythrough', 'onchange',
  'onclick', 'onclose', 'oncommand', 'oncompositionend',
  'oncompositionstart', 'oncompositionupdate', 'oncontextlost',
  'oncontextmenu', 'oncontextrestored', 'oncopy', 'oncuechange', 'oncut',
  'ondblclick', 'ondoubleclick', 'ondrag', 'ondragend', 'ondragenter',
  'ondragexit', 'ondragleave', 'ondragover', 'ondragstart', 'ondrop',
  'ondurationchange', 'onemptied', 'onended', 'onenterview', 'onerror',
  'onfocus', 'onfocusin', 'onfocusout', 'onformdata', 'onfullscreenchange',
  'onfullscreenerror', 'ongotpointercapture', 'onhashchange', 'oninput',
  'oninvalid', 'onkeydown', 'onkeypress', 'onkeyup', 'onlanguagechange',
  'onleaveview', 'onload', 'onloadeddata', 'onloadedmetadata',
  'onloadstart', 'onlostpointercapture', 'onmessage', 'onmousedown',
  'onmouseenter', 'onmouseleave', 'onmousemove', 'onmouseout',
  'onmouseover', 'onmouseup', 'onoffline', 'ononline', 'onpagehide',
  'onpageshow', 'onpaste', 'onpause', 'onplay', 'onplaying',
  'onpointercancel', 'onpointerdown', 'onpointerenter', 'onpointerleave',
  'onpointermove', 'onpointerout', 'onpointerover', 'onpointerrawupdate',
  'onpointerup', 'onpopstate', 'onprogress', 'onratechange', 'onreset',
  'onresize', 'onscroll', 'onscrollend', 'onsecuritypolicyviolation',
  'onseeked', 'onseeking', 'onselect', 'onselectionchange', 'onselectstart',
  'onslotchange', 'onstalled', 'onstorage', 'onsubmit', 'onsuspend',
  'ontimeupdate', 'ontoggle', 'ontouchcancel', 'ontouchend', 'ontouchmove',
  'ontouchstart', 'ontransitioncancel', 'ontransitionend',
  'ontransitionrun', 'ontransitionstart', 'onunload', 'onvolumechange',
  'onwaiting', 'onwheel',
};

/// Every attribute that means something on some element, in small letters:
/// none of them is a mistake.
final Set<String> _known = {
  for (final names in [
    commonAttributes,
    _everywhere,
    _aria,
    ...attributesOf.values,
    ...htmlFlags.values,
    htmlEvents,
  ])
    for (final name in names) name.toLowerCase(),
  for (final name in ModuleNames.lostAttributes.keys) name.toLowerCase(),
  // With the names of HTML itself, and those that are seldom written.
  'class', 'for', 'key', 'dangerouslysetinnerhtml', 'slot', 'part', 'is',
  'accesskey', 'autocapitalize', 'autocorrect', 'autofocus', 'enterkeyhint',
  'exportparts', 'inert', 'itemid', 'itemprop', 'itemref', 'itemscope',
  'itemtype', 'nonce', 'popover', 'spellcheck', 'translate',
  'writingsuggestions', 'virtualkeyboardpolicy',
  'abbr', 'accept', 'accept-charset', 'align', 'allow', 'allowfullscreen',
  'as', 'async', 'autoplay', 'bgcolor', 'blocking', 'border', 'capture',
  'cellpadding', 'cellspacing', 'char', 'cite', 'color', 'cols', 'command',
  'commandfor', 'controlslist', 'coords', 'crossorigin', 'data', 'datetime',
  'decoding', 'default', 'defer', 'dirname', 'disablepictureinpicture',
  'disableremoteplayback', 'download', 'fetchpriority', 'form',
  'formenctype', 'formnovalidate', 'formtarget', 'frameborder', 'headers',
  'height', 'high', 'href', 'hreflang', 'http-equiv', 'httpequiv', 'imagesizes',
  'imagesrcset', 'integrity', 'ismap', 'kind', 'list', 'low', 'marginheight',
  'marginwidth', 'method', 'name', 'novalidate', 'open', 'optimum', 'ping',
  'popovertarget', 'popovertargetaction', 'referrerpolicy', 'reversed',
  'sandbox', 'scrolling', 'shadowrootmode', 'shape', 'size', 'span', 'srcdoc',
  'srclang', 'start', 'summary', 'target', 'usemap', 'valign', 'wrap', //
};
