/// Combined delay+speed pick for automatic selection.
///
/// Candidates are live real proxies (delay > 0). The tier is every candidate
/// whose delay is at most max(300ms, twice the fastest delay); inside the
/// tier the fastest estimated download speed wins. A null [SmartCandidate]
/// speed means unknown (never measured, measurement failed, or too old) and
/// is estimated as the tier median of known speeds, so a node whose speed
/// cannot be measured is neither excluded nor favoured.
class SmartCandidate {
  const SmartCandidate({
    required this.name,
    required this.delay,
    required this.speed,
  });

  final String name;
  final int delay;

  /// Known download speed in MB/s, or null when unknown.
  final double? speed;
}

class SmartPick {
  const SmartPick({
    required this.name,
    required this.delay,
    required this.estimatedSpeed,
    required this.allUnknown,
    required this.medianSpeed,
  });

  final String name;
  final int delay;

  /// The pick's speed after unknown-speed estimation.
  final double estimatedSpeed;

  /// True when no tier candidate has a known speed; the pick is then the
  /// tier's lowest delay, equivalent to pure delay selection.
  final bool allUnknown;

  /// Median of known tier speeds, used to estimate unknown speeds.
  final double medianSpeed;
}

SmartPick? smartPick(List<SmartCandidate> candidates) {
  final live = [
    for (final candidate in candidates)
      if (candidate.delay > 0) candidate,
  ];
  if (live.isEmpty) return null;
  var fastest = live.first.delay;
  for (final candidate in live) {
    if (candidate.delay < fastest) fastest = candidate.delay;
  }
  final tierLimit = fastest * 2 > 300 ? fastest * 2 : 300;
  final tier = [
    for (final candidate in live)
      if (candidate.delay <= tierLimit) candidate,
  ];
  final known = [
    for (final candidate in tier)
      if (candidate.speed != null && candidate.speed! > 0) candidate.speed!,
  ]..sort();
  if (known.isEmpty) {
    var best = tier.first;
    for (final candidate in tier) {
      if (candidate.delay < best.delay) best = candidate;
    }
    return SmartPick(
      name: best.name,
      delay: best.delay,
      estimatedSpeed: 0,
      allUnknown: true,
      medianSpeed: 0,
    );
  }
  final middle = known.length ~/ 2;
  final median = known.length.isOdd
      ? known[middle]
      : (known[middle - 1] + known[middle]) / 2;
  double estimated(SmartCandidate candidate) =>
      candidate.speed != null && candidate.speed! > 0
      ? candidate.speed!
      : median;
  var topSpeed = 0.0;
  for (final candidate in tier) {
    final speed = estimated(candidate);
    if (speed > topSpeed) topSpeed = speed;
  }
  // Within 10% of the top speed counts as close; lowest delay wins there.
  SmartCandidate? best;
  for (final candidate in tier) {
    if (estimated(candidate) < topSpeed * 0.9) continue;
    if (best == null || candidate.delay < best.delay) {
      best = candidate;
    }
  }
  best ??= tier.first;
  return SmartPick(
    name: best.name,
    delay: best.delay,
    estimatedSpeed: estimated(best),
    allUnknown: false,
    medianSpeed: median,
  );
}
