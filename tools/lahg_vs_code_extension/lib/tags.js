// Which tag a ">" that was just typed opens. Without VS Code, for the tests.

/** Elements without content. */
const empty = new Set([
  'area', 'base', 'br', 'col', 'embed', 'hr', 'img', 'input', 'link', 'meta',
  'source', 'track', 'wbr',
]);

/** The end of the string or `{…}` that begins at `at`, or -1. */
function skip(text, at) {
  const open = text[at];
  if (open !== '{') {
    for (let i = at + 1; i < text.length; i++) {
      // Markup has no escapes, but an expression in it does.
      if (text[i] === '\\') i++;
      else if (text[i] === open) return i + 1;
    }
    return -1;
  }
  for (let i = at + 1; i < text.length; ) {
    if (text[i] === '}') return i + 1;
    if ('{"\'`'.includes(text[i])) {
      i = skip(text, i);
      if (i < 0) return -1;
    } else {
      i++;
    }
  }
  return -1;
}

/**
 * The name of the element that the last character of `text`, a ">", opens.
 * `''` for a fragment, `null` when there is nothing to close. When in doubt it
 * is `null`: a missing closing tag bothers less than a wrong one.
 */
function openedBy(text) {
  if (!text.endsWith('>')) return null;
  const end = text.length - 1;
  for (let start = text.lastIndexOf('<'); start >= 0; start = start > 0 ? text.lastIndexOf('<', start - 1) : -1) {
    const name = /^<([A-Za-z][\w.-]*)?/.exec(text.slice(start))[1] ?? '';
    let at = start + 1 + name.length;
    while (at >= 0 && at < end) {
      const char = text[at];
      if ('{"\''.includes(char)) at = skip(text, at);
      else if (char === '<' || char === '>') at = -1;
      else at++;
    }
    if (at !== end) continue; // Not where the tag begins.
    if (/^\/|\/$/.test(text.slice(start + 1, end)) || empty.has(name)) return null;
    return inCode(text.slice(0, start)) ? null : name;
  }
  return null;
}

/** Whether a "<" after `before` is a comparison, or part of a string. */
function inCode(before) {
  // Between tags anything may stand: "<p>It isn't <b>".
  if (/(?<!=)>[^<>{};=()]*$/.test(before)) return false;
  const line = before.slice(before.lastIndexOf('\n') + 1);
  if (["'", '"', '`'].some((quote) => line.split(quote).length % 2 === 0)) return true;
  return /[\w)\]]\s*$/.test(before) && !/(^|[^\w$.])return\s*$/.test(before);
}

module.exports = { openedBy };
