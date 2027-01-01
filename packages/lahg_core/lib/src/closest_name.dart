import 'dart:math';

/// The one of [names] that [name] was probably meant to be, or `null` when
/// none is close: about one letter in four may differ. Two letters that
/// changed places count as one.
String? closestName(String name, Iterable<String> names) {
  String? closest;
  var least = max(1, name.length ~/ 4) + 1;
  for (final candidate in names) {
    if ((candidate.length - name.length).abs() >= least) continue;
    final distance = _distance(name.toLowerCase(), candidate.toLowerCase());
    if (distance < least) {
      least = distance;
      closest = candidate;
    }
  }
  return closest;
}

/// How many letters have to be added, removed, changed or swapped with the next
/// one to get from [a] to [b].
int _distance(String a, String b) {
  var row = [for (var j = 0; j <= b.length; j++) j];
  var before = row;
  for (var i = 1; i <= a.length; i++) {
    final next = [i];
    for (var j = 1; j <= b.length; j++) {
      var least = min(
        min(next[j - 1], row[j]) + 1,
        row[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1),
      );
      if (i > 1 && j > 1 && a[i - 1] == b[j - 2] && a[i - 2] == b[j - 1]) {
        least = min(least, before[j - 2] + 1);
      }
      next.add(least);
    }
    before = row;
    row = next;
  }
  return row.last;
}
