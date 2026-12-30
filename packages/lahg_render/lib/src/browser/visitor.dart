/// Whose browser this is, as far as it matters for what the browser keeps:
/// what one user left behind is not for the next one.
library;

import 'dart:js_interop';

import 'package:web/web.dart';

/// Before the name of a kept value in `sessionStorage`.
const String keptPrefix = 'lahg:keep:';

/// Where a value goes that a page was sent with: it is no draft any more, but
/// newer than what an earlier page has when the visitor goes back to it.
const String savedPrefix = 'lahg:saved:';

/// Who was signed in when the browser kept something. Not there when that was
/// nobody.
const String _userKey = 'lahg:user';

/// Header, and `<meta name="lahg-user">`, that tell one signed-in user from
/// another. A page for nobody has none; the header is `-` then.
const String userHeader = 'X-Lahg-User';

String _user =
    document.querySelector('meta[name="lahg-user"]')?.getAttribute('content') ??
    '';

/// Called when somebody signed in or out without leaving the page.
void Function()? onUserChange;

/// Deletes what the browser keeps of somebody who is not signed in any more.
void checkUser() {
  // A page from the history can be an old copy, from before signing in.
  if (!_isFromHistory()) _forgetOthers();
}

/// Takes over what the [userHeader] of an answer says.
void changeUser(String header) {
  final user = header == '-' ? '' : header;
  if (user == _user) return;
  _user = user;
  _forgetOthers();
  onUserChange?.call();
}

/// Remembers for whom the browser keeps something from now on.
void claimKept() {
  if (_user.isEmpty) return;
  try {
    final storage = window.sessionStorage;
    if (storage.getItem(_userKey) == null) storage.setItem(_userKey, _user);
  } catch (_) {
    // Then nothing is kept.
  }
}

/// Whether the user this page was for has signed out on a later page, asked
/// when the visitor comes back to it.
bool hasUserLeft() {
  if (_user.isEmpty) return false;
  try {
    final stored = window.sessionStorage.getItem(_userKey);
    if (stored == _user) return false;
    _user = stored ?? '';
    return true;
  } catch (_) {
    return false;
  }
}

void _forgetOthers() {
  try {
    final storage = window.sessionStorage;
    final stored = storage.getItem(_userKey);
    // What somebody wrote before signing in stays theirs.
    if (stored == null || stored == _user) return;
    final keys = [for (var i = 0; i < storage.length; i++) storage.key(i)!];
    for (final key in keys) {
      if (key == _userKey ||
          key.startsWith(keptPrefix) ||
          key.startsWith(savedPrefix)) {
        storage.removeItem(key);
      }
    }
  } catch (_) {
    // Nothing is kept that could be read.
  }
}

bool _isFromHistory() {
  try {
    final entry = window.performance
        .getEntriesByType('navigation')
        .toDart
        .firstOrNull;
    return (entry as PerformanceNavigationTiming?)?.type == 'back_forward';
  } catch (_) {
    return false;
  }
}
