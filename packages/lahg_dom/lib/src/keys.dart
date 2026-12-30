/// A key with the ones to hold with it, as `cycle.on` takes them:
///
/// ```dart
/// KeyCombo.parse('Escape');
/// KeyCombo.parse('Ctrl+Shift+P');
/// KeyCombo.parse('Mod+K'); // Cmd on a Mac, Ctrl elsewhere
/// ```
class KeyCombo {
  const KeyCombo._(
    this.key, {
    required this.ctrl,
    required this.shift,
    required this.alt,
    required this.meta,
    required this.mod,
  });

  /// Throws a [FormatException] that says what is wrong with [written].
  factory KeyCombo.parse(String written) {
    // The plus itself is a key, too.
    final parts = written == '+'
        ? ['+']
        : written.endsWith('++')
        ? [...written.substring(0, written.length - 2).split('+'), '+']
        : written.split('+');
    final held = {
      for (final part in parts.take(parts.length - 1))
        part.trim().toLowerCase(),
    };
    for (final name in held) {
      if (const {'ctrl', 'shift', 'alt', 'meta', 'mod'}.contains(name)) {
        continue;
      }
      throw FormatException(
        '"$written" holds "$name": use Ctrl, Shift, Alt, Meta or Mod',
      );
    }
    final last = parts.last == ' ' ? 'Space' : parts.last.trim();
    final key = last.length == 1
        ? last.toLowerCase()
        : namedKeys
              .where((name) => name.toLowerCase() == last.toLowerCase())
              .firstOrNull;
    if (key == null) {
      throw FormatException(
        '"$written" is no key: use a character or a name such as Escape, '
        'Enter, ArrowDown or Space',
      );
    }
    return KeyCombo._(
      key,
      ctrl: held.contains('ctrl'),
      shift: held.contains('shift'),
      alt: held.contains('alt'),
      meta: held.contains('meta'),
      mod: held.contains('mod'),
    );
  }

  /// The keys that are called by a name.
  static const Set<String> namedKeys = {
    'Escape',
    'Enter',
    'Tab',
    'Space',
    'Backspace',
    'Delete',
    'Insert',
    'Home',
    'End',
    'PageUp',
    'PageDown',
    'ArrowUp',
    'ArrowDown',
    'ArrowLeft',
    'ArrowRight',
    'F1',
    'F2',
    'F3',
    'F4',
    'F5',
    'F6',
    'F7',
    'F8',
    'F9',
    'F10',
    'F11',
    'F12',
  };

  final String key;
  final bool ctrl;
  final bool shift;
  final bool alt;
  final bool meta;

  /// Whether Cmd has to be held on a Mac, and Ctrl elsewhere.
  final bool mod;

  /// Whether this is what was pressed: [key] as the browser calls it, with the
  /// others that were held.
  bool matches(
    String key, {
    bool ctrl = false,
    bool shift = false,
    bool alt = false,
    bool meta = false,
    bool isMac = false,
  }) {
    final pressed = key == ' ' ? 'Space' : key;
    if (this.key.length == 1
        ? pressed.toLowerCase() != this.key
        : pressed != this.key) {
      return false;
    }
    final wantsCtrl = this.ctrl || mod && !isMac;
    final wantsMeta = this.meta || mod && isMac;
    if (_isSign(this.key)) {
      // How a sign is typed depends on the keyboard: with Shift, or with
      // AltGr, which is Ctrl and Alt on Windows.
      if (ctrl && alt && !wantsCtrl && !this.alt) return meta == wantsMeta;
      return ctrl == wantsCtrl &&
          alt == this.alt &&
          meta == wantsMeta &&
          (shift || !this.shift);
    }
    return ctrl == wantsCtrl &&
        alt == this.alt &&
        meta == wantsMeta &&
        shift == this.shift;
  }

  static bool _isSign(String key) =>
      key.length == 1 && key.toLowerCase() == key.toUpperCase();
}
