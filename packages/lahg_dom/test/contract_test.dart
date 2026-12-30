import 'package:lahg_dom/lahg_dom.dart';
import 'package:test/test.dart';

void main() {
  group('events', () {
    test('are called what the browser calls them', () {
      expect(eventNamed('KeyDown'), 'keydown');
      expect(eventNamed('DoubleClick'), 'dblclick');
      expect(eventNamed('DblClick'), 'dblclick');
      expect(eventNamed('Tap'), isNull);
    });

    test('every page listens to are known', () {
      expect(domEvents.keys, containsAll(commonEvents));
      expect(domEvents.keys, containsAll(passiveEvents));
    });
  });

  group('methods', () {
    test('say how many arguments they take', () {
      expect(elementMethods['focus']!.problemWith(0), isNull);
      expect(elementMethods['focus']!.problemWith(1), 'takes nothing');
      expect(elementMethods['placeBy']!.problemWith(1), isNull);
      expect(
        elementMethods['placeBy']!.problemWith(0),
        "takes 1 to 2 arguments, such as (button, 'bottom-start')",
      );
      expect(
        windowMethods['setTitle']!.problemWith(2),
        "takes 1 argument, such as ('3 new messages')",
      );
    });

    test('say which options they take', () {
      final scroll = elementMethods['scrollTo']!;
      expect(scroll.problemWithOptions(['top', 'smooth']), isNull);
      expect(
        scroll.problemWithOptions(['y']),
        'has no option "y": it takes top, left, smooth',
      );
      expect(
        windowMethods['copy']!.problemWithOptions(['text']),
        'takes no object',
      );
    });

    test('have an example when they take something', () {
      for (final MapEntry(:key, :value) in [
        ...elementMethods.entries,
        ...windowMethods.entries,
      ]) {
        expect(
          value.example.isNotEmpty,
          value.needed + value.optional > 0,
          reason: key,
        );
      }
    });

    test('are not values as well', () {
      final methods = elementMethods.keys.toSet()..add(findMethod);
      expect(methods.intersection(elementValues.keys.toSet()), isEmpty);
      expect(
        windowMethods.keys.toSet().intersection(windowValues.keys.toSet()),
        isEmpty,
      );
    });
  });

  group('a key', () {
    bool isPressed(
      String combo,
      String key, {
      bool ctrl = false,
      bool shift = false,
      bool alt = false,
      bool meta = false,
      bool isMac = false,
    }) => KeyCombo.parse(combo).matches(
      key,
      ctrl: ctrl,
      shift: shift,
      alt: alt,
      meta: meta,
      isMac: isMac,
    );

    test('is pressed alone', () {
      expect(isPressed('Escape', 'Escape'), isTrue);
      expect(isPressed('escape', 'Escape'), isTrue);
      expect(isPressed('Escape', 'Enter'), isFalse);
      expect(isPressed('Tab', 'Tab', shift: true), isFalse);
      expect(isPressed('Shift+Tab', 'Tab', shift: true), isTrue);
      expect(isPressed('Space', ' '), isTrue);
      expect(isPressed(' ', ' '), isTrue);
    });

    test('is a letter whether or not Caps Lock is on', () {
      expect(isPressed('k', 'K'), isTrue);
      expect(isPressed('K', 'k'), isTrue);
      expect(isPressed('k', 'k', ctrl: true), isFalse);
      expect(isPressed('Ctrl+Shift+P', 'P', ctrl: true, shift: true), isTrue);
    });

    test('with Mod is what the system uses', () {
      expect(isPressed('Mod+K', 'k', ctrl: true), isTrue);
      expect(isPressed('Mod+K', 'k', meta: true), isFalse);
      expect(isPressed('Mod+K', 'k', meta: true, isMac: true), isTrue);
      expect(isPressed('Mod+K', 'k', ctrl: true, isMac: true), isFalse);
    });

    test('is a sign however the keyboard types it', () {
      expect(isPressed('?', '?', shift: true), isTrue);
      expect(isPressed('/', '/'), isTrue);
      expect(isPressed('/', '/', ctrl: true), isFalse);
      expect(isPressed('@', '@', ctrl: true, alt: true), isTrue);
      expect(isPressed('+', '+', shift: true), isTrue);
      expect(isPressed('Ctrl++', '+', ctrl: true), isTrue);
      expect(isPressed('Ctrl++', '+'), isFalse);
    });

    test('that does not exist is an error', () {
      for (final (written, problem) in [
        ('Esc', 'is no key'),
        ('', 'is no key'),
        ('Ctrl+', 'is no key'),
        ('Strg+K', 'holds "strg"'),
      ]) {
        expect(
          () => KeyCombo.parse(written),
          throwsA(
            isFormatException.having(
              (e) => e.message,
              'message',
              contains(problem),
            ),
          ),
          reason: written,
        );
      }
    });
  });

  group('placing', () {
    const window = (width: 1000.0, height: 800.0);
    const size = (width: 200.0, height: 100.0);
    const anchor = (left: 400.0, top: 300.0, width: 100.0, height: 40.0);

    test('is next to the anchor', () {
      expect(placeBox(anchor: anchor, size: size, window: window), (
        left: 350.0,
        top: 344.0,
        side: 'bottom',
      ));
      for (final (side, left, top) in [
        ('bottom-start', 400.0, 344.0),
        ('bottom-end', 300.0, 344.0),
        ('top', 350.0, 196.0),
        ('left', 196.0, 270.0),
        ('right-start', 504.0, 300.0),
        ('right-end', 504.0, 240.0),
      ]) {
        expect(
          placeBox(anchor: anchor, size: size, window: window, side: side),
          (left: left, top: top, side: side),
        );
      }
    });

    test('takes the other side when only that has room', () {
      const low = (left: 400.0, top: 740.0, width: 100.0, height: 40.0);
      expect(
        placeBox(anchor: low, size: size, window: window, side: 'bottom-start'),
        (left: 400.0, top: 636.0, side: 'top-start'),
      );
      // Neither has: the one with more.
      const tall = (width: 200.0, height: 790.0);
      expect(
        placeBox(anchor: low, size: tall, window: window, side: 'top').side,
        'top',
      );
    });

    test('stays in the window', () {
      const corner = (left: 950.0, top: 10.0, width: 40.0, height: 40.0);
      expect(
        placeBox(
          anchor: corner,
          size: size,
          window: window,
          side: 'bottom-start',
        ).left,
        792.0,
      );
      expect(
        placeBox(anchor: corner, size: size, window: window, side: 'left').top,
        8.0,
      );
    });
  });
}
