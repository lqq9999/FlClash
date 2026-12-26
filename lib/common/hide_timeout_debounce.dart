/// Timeout hides at once; returning needs two counted successes, and
/// successes within the dedupe window are one round reported twice.
class HideTimeoutDebounce {
  static const dedupeWindowMillis = 8000;

  final Map<(String, String), _HideState> _states = {};

  Map<(String, String), bool> get hiddenByKey => {
    for (final entry in _states.entries) entry.key: entry.value.hidden,
  };

  bool record({
    required String testUrl,
    required String proxyName,
    required int value,
    required int nowMillis,
  }) {
    final key = (testUrl, proxyName);
    final state = _states[key] ??= _HideState();
    if (value <= 0) {
      state.successStreak = 0;
      if (state.hidden) return false;
      state.hidden = true;
      return true;
    }
    if (!state.hidden) return false;
    final lastCounted = state.lastCountedSuccessAt;
    if (lastCounted != null && nowMillis - lastCounted < dedupeWindowMillis) {
      return false;
    }
    state.lastCountedSuccessAt = nowMillis;
    state.successStreak++;
    if (state.successStreak < 2) return false;
    state.successStreak = 0;
    state.hidden = false;
    return true;
  }

  void clear() => _states.clear();
}

class _HideState {
  bool hidden = false;
  int successStreak = 0;
  int? lastCountedSuccessAt;
}

final hideTimeoutDebounce = HideTimeoutDebounce();
