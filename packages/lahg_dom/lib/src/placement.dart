import 'dart:math';

/// Where something is in the window, in pixels.
typedef Box = ({double left, double top, double width, double height});

/// The places next to an element that `placeBy` knows. Without an ending the
/// middles are in line, with `-start` the left or upper edges, with `-end` the
/// right or lower ones.
const Set<String> placementSides = {
  'top',
  'top-start',
  'top-end',
  'bottom',
  'bottom-start',
  'bottom-end',
  'left',
  'left-start',
  'left-end',
  'right',
  'right-start',
  'right-end',
};

/// Where to put something of [size] next to [anchor] on [side], and the side
/// that became: the opposite one when only that has the room.
///
/// It stays in a window of the size [window], [margin] pixels from its edges
/// and [gap] from the anchor, as far as it fits.
({double left, double top, String side}) placeBox({
  required Box anchor,
  required ({double width, double height}) size,
  required ({double width, double height}) window,
  String side = 'bottom',
  double gap = 4,
  double margin = 8,
}) {
  final [edge, ...end] = side.split('-');
  final right = anchor.left + anchor.width;
  final bottom = anchor.top + anchor.height;

  // How much more there is on each side than it takes.
  final room = {
    'top': anchor.top - gap - margin - size.height,
    'bottom': window.height - bottom - gap - margin - size.height,
    'left': anchor.left - gap - margin - size.width,
    'right': window.width - right - gap - margin - size.width,
  };
  const opposite = {
    'top': 'bottom',
    'bottom': 'top',
    'left': 'right',
    'right': 'left',
  };
  final other = opposite[edge]!;
  final chosen = room[edge]! < 0 && room[other]! > room[edge]! ? other : edge;

  double along(double from, double length, double own) => switch (end) {
    ['start'] => from,
    ['end'] => from + length - own,
    _ => from + (length - own) / 2,
  };
  double inside(double at, double own, double all) =>
      max(margin, min(at, all - own - margin));

  final isBeside = chosen == 'left' || chosen == 'right';
  final left = switch (chosen) {
    'left' => anchor.left - gap - size.width,
    'right' => right + gap,
    _ => along(anchor.left, anchor.width, size.width),
  };
  final top = switch (chosen) {
    'top' => anchor.top - gap - size.height,
    'bottom' => bottom + gap,
    _ => along(anchor.top, anchor.height, size.height),
  };
  return (
    left: isBeside ? left : inside(left, size.width, window.width),
    top: isBeside ? inside(top, size.height, window.height) : top,
    side: [chosen, ...end].join('-'),
  );
}
