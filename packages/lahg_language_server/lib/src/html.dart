/// What the editor proposes for HTML elements. This is a choice, not all there
/// is: something that is missing here is no mistake.
library;

const List<String> htmlTags = [
  'a', 'article', 'aside', 'audio', 'b', 'blockquote', 'br', 'button', //
  'canvas', 'caption', 'code', 'dd', 'details', 'dialog', 'div', 'dl', 'dt',
  'em', 'fieldset', 'figcaption', 'figure', 'footer', 'form', 'h1', 'h2',
  'h3', 'h4', 'h5', 'h6', 'header', 'hr', 'i', 'iframe', 'img', 'input',
  'label', 'legend', 'li', 'link', 'main', 'meta', 'nav', 'ol', 'optgroup',
  'option', 'p', 'picture', 'pre', 'progress', 'section', 'select', 'small',
  'source', 'span', 'strong', 'sub', 'summary', 'sup', 'svg', 'table',
  'tbody', 'td', 'template', 'textarea', 'tfoot', 'th', 'thead', 'time',
  'title', 'tr', 'u', 'ul', 'video',
];

/// What every element may have.
const List<String> commonAttributes = [
  'className', 'id', 'title', 'role', 'lang', 'dir', 'tabIndex', 'ref', //
  'aria-label', 'aria-labelledby', 'aria-describedby', 'aria-hidden',
  'aria-live', 'aria-current', 'aria-expanded', 'aria-controls',
];

/// What an element may have besides [commonAttributes] and [htmlFlags].
const Map<String, List<String>> attributesOf = {
  'a': ['href', 'target', 'rel'],
  'audio': ['src', 'preload'],
  'button': ['type', 'name', 'value', 'formAction', 'formMethod'],
  'form': ['action', 'method', 'encType', 'autoComplete'],
  'iframe': ['src', 'width', 'height', 'loading'],
  'img': ['src', 'alt', 'width', 'height', 'loading', 'srcSet', 'sizes'],
  'input': [
    'type', 'name', 'value', 'placeholder', 'min', 'max', 'step', //
    'minLength', 'maxLength', 'pattern', 'autoComplete', 'inputMode',
  ],
  'label': ['htmlFor'],
  'link': ['rel', 'href', 'type', 'media'],
  'meta': ['name', 'content', 'charSet', 'property'],
  'optgroup': ['label'],
  'option': ['value'],
  'progress': ['value', 'max'],
  'select': ['name', 'value'],
  'source': ['src', 'srcSet', 'type', 'media'],
  'td': ['colSpan', 'rowSpan'],
  'textarea': ['name', 'value', 'placeholder', 'rows', 'cols'],
  'th': ['colSpan', 'rowSpan', 'scope'],
  'time': ['dateTime'],
  'video': ['src', 'poster', 'preload', 'width', 'height'],
};

/// What an element may have without a value.
const Map<String, List<String>> htmlFlags = {
  'audio': ['controls', 'loop', 'muted'],
  'button': ['disabled'],
  'input': ['checked', 'disabled', 'readOnly', 'required', 'multiple'],
  'option': ['disabled', 'selected'],
  'select': ['disabled', 'required', 'multiple'],
  'textarea': ['disabled', 'readOnly', 'required'],
  'video': ['controls', 'loop', 'muted', 'playsInline'],
};

/// The attributes that are written along with a tag: an element is of little
/// use without them, or cannot be told from others by who does not see it.
const Map<String, List<String>> usualAttributes = {
  'a': ['href'],
  'audio': ['src'],
  'button': ['type'],
  'iframe': ['src', 'title'],
  'img': ['src', 'alt'],
  'input': ['type', 'name', 'aria-label'],
  'label': ['htmlFor'],
  'link': ['rel', 'href'],
  'meta': ['name', 'content'],
  'optgroup': ['label'],
  'option': ['value'],
  'progress': ['value', 'max', 'aria-label'],
  'select': ['name', 'aria-label'],
  'source': ['src', 'type'],
  'textarea': ['name', 'aria-label'],
  'th': ['scope'],
  'time': ['dateTime'],
  'video': ['src'],
};

/// Elements, besides the void ones, that are written without content.
const Set<String> emptyElements = {
  'audio', 'iframe', 'progress', 'textarea', 'video', //
};

/// Attributes whose value is no text, so not in quotes.
const Set<String> codeAttributes = {'key', 'ref', 'style'};

const _yesOrNo = ['true', 'false'];

/// What [attribute] of the element [tag] may be, the usual one first; empty
/// when it may be anything.
List<String> valuesOf(String tag, String attribute) =>
    _valuesOf['$tag.$attribute'] ?? _valuesOf[attribute] ?? const [];

const _valuesOf = {
  'button.type': ['button', 'submit', 'reset'],
  'input.type': [
    'text', 'email', 'password', 'number', 'search', 'tel', 'url', //
    'checkbox', 'radio', 'date', 'time', 'datetime-local', 'month', 'week',
    'color', 'file', 'range', 'hidden', 'submit', 'reset',
  ],
  'input.inputMode': [
    'text', 'numeric', 'decimal', 'email', 'search', 'tel', 'url', 'none', //
  ],
  'input.autoComplete': [
    'on', 'off', 'name', 'email', 'username', 'current-password', //
    'new-password', 'one-time-code', 'tel', 'street-address', 'postal-code',
    'country-name', 'organization', 'bday', 'cc-number', 'cc-exp', 'cc-csc',
  ],
  'form.autoComplete': ['on', 'off'],
  'form.method': ['post', 'get', 'dialog'],
  'form.encType': [
    'multipart/form-data',
    'application/x-www-form-urlencoded',
    'text/plain',
  ],
  'button.formMethod': ['post', 'get', 'dialog'],
  'a.target': ['_blank', '_self', '_parent', '_top'],
  'a.rel': ['noopener', 'noreferrer', 'nofollow', 'next', 'prev', 'external'],
  'link.rel': [
    'icon', 'stylesheet', 'canonical', 'alternate', 'preload', //
    'preconnect', 'manifest', 'next', 'prev',
  ],
  'meta.name': [
    'description', 'viewport', 'robots', 'theme-color', 'author', //
    'color-scheme',
  ],
  'th.scope': ['col', 'row', 'colgroup', 'rowgroup'],
  'audio.preload': ['none', 'metadata', 'auto'],
  'video.preload': ['none', 'metadata', 'auto'],
  'loading': ['lazy', 'eager'],
  'dir': ['ltr', 'rtl', 'auto'],
  'draggable': _yesOrNo,
  'popover': ['auto', 'manual'],
  'role': [
    'alert', 'button', 'dialog', 'group', 'img', 'listbox', 'menu', //
    'menuitem', 'option', 'presentation', 'region', 'search', 'status', 'tab',
    'tablist', 'tabpanel', 'toolbar',
  ],
  'aria-live': ['polite', 'assertive', 'off'],
  'aria-current': ['page', 'step', 'location', 'date', 'time', 'true'],
  'aria-haspopup': ['menu', 'listbox', 'dialog', 'true'],
  'aria-hidden': _yesOrNo,
  'aria-expanded': _yesOrNo,
  'aria-selected': _yesOrNo,
  'aria-pressed': ['true', 'false', 'mixed'],
  'aria-checked': ['true', 'false', 'mixed'],
  'aria-disabled': _yesOrNo,
  'aria-busy': _yesOrNo,
  'aria-invalid': _yesOrNo,
  'aria-required': _yesOrNo,
};

const List<String> htmlEvents = [
  'onClick', 'onChange', 'onInput', 'onSubmit', 'onKeyDown', 'onKeyUp', //
  'onFocus', 'onBlur', 'onFocusIn', 'onFocusOut', 'onMouseEnter',
  'onMouseLeave', 'onPointerDown', 'onPointerMove', 'onPointerUp',
  'onDoubleClick', 'onContextMenu', 'onWheel', 'onScroll', 'onPaste',
  'onDragStart', 'onDragOver', 'onDrop', 'onDragEnd', 'onToggle',
  'onBeforeToggle', 'onLoad', 'onError', 'onEnterView',
  'onLeaveView',
];
