import 'dart:async';

import 'package:fl_clash/common/mod_store.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Animation speed tier: 0 standard, 1 fast (default), 2 extreme, 3 off.
final animationSpeedProvider = NotifierProvider<AnimationSpeed, int>(
  AnimationSpeed.new,
);

class AnimationSpeed extends Notifier<int> {
  @override
  int build() {
    unawaited(
      ModStore.ensureLoaded().then((_) {
        if (ref.mounted) {
          state = ModStore.animationSpeed;
          _apply();
        }
      }),
    );
    return ModStore.animationSpeed;
  }

  void _apply() {
    timeDilation = ModStore.animationTimeDilation;
  }

  Future<void> reload() async {
    await ModStore.ensureLoaded();
    timeDilation = ModStore.animationTimeDilation;
    state = ModStore.animationSpeed;
  }

  Future<void> set(int value) async {
    await ModStore.setAnimationSpeed(value);
    state = value;
    _apply();
  }
}

/// Chain dialers keyed "profileId|proxyName"; bumped on every change so
/// cards and the config builder re-read ModStore.
final chainDialersVersionProvider =
    NotifierProvider<ChainDialersVersion, int>(ChainDialersVersion.new);

class ChainDialersVersion extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state++;
}

/// Continuous delay-test interval edits, same bump pattern.
final autoTestIntervalVersionProvider =
    NotifierProvider<AutoTestIntervalVersion, int>(
      AutoTestIntervalVersion.new,
    );

class AutoTestIntervalVersion extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state++;
}

/// Download speed results, same bump pattern.
final speedVersionProvider = NotifierProvider<SpeedVersion, int>(
  SpeedVersion.new,
);

class SpeedVersion extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state++;
}

/// Speed test source edits, same bump pattern.
final speedTestSourceVersionProvider =
    NotifierProvider<SpeedTestSourceVersion, int>(
      SpeedTestSourceVersion.new,
    );

class SpeedTestSourceVersion extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state++;
}

/// Speed test duration edits, same bump pattern.
final speedTestDurationVersionProvider =
    NotifierProvider<SpeedTestDurationVersion, int>(
      SpeedTestDurationVersion.new,
    );

class SpeedTestDurationVersion extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state++;
}

/// Delay test URL edits, same bump pattern.
final delayTestUrlVersionProvider =
    NotifierProvider<DelayTestUrlVersion, int>(DelayTestUrlVersion.new);

class DelayTestUrlVersion extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state++;
}

/// Speed test start/finish, same bump pattern; the proxies menu label
/// reads the running state from the speed test session itself.
final speedTestRunningVersionProvider =
    NotifierProvider<SpeedTestRunningVersion, int>(
      SpeedTestRunningVersion.new,
    );

class SpeedTestRunningVersion extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state++;
}

/// Smart-sort toggle edits, same bump pattern.
final smartSortVersionProvider = NotifierProvider<SmartSortVersion, int>(
  SmartSortVersion.new,
);

class SmartSortVersion extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state++;
}

/// Pinned-proxy list edits, same bump pattern.
final pinnedVersionProvider = NotifierProvider<PinnedVersion, int>(
  PinnedVersion.new,
);

class PinnedVersion extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state++;
}

/// Hide-timeout debounce flips, same bump pattern.
final hideTimeoutDebounceVersionProvider =
    NotifierProvider<HideTimeoutDebounceVersion, int>(
      HideTimeoutDebounceVersion.new,
    );

class HideTimeoutDebounceVersion extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state++;
}

/// Proxy flag picks and exit-IP results, same bump pattern.
final proxyFlagsVersionProvider = NotifierProvider<ProxyFlagsVersion, int>(
  ProxyFlagsVersion.new,
);

class ProxyFlagsVersion extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state++;
}

/// Smart selection toggle edits, same bump pattern.
final smartSelectVersionProvider = NotifierProvider<SmartSelectVersion, int>(
  SmartSelectVersion.new,
);

class SmartSelectVersion extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state++;
}

/// Temporary proxy edit saves and restores, same bump pattern.
final proxyOverridesVersionProvider =
    NotifierProvider<ProxyOverridesVersion, int>(ProxyOverridesVersion.new);

class ProxyOverridesVersion extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state++;
}

class WebdavAutoDaysNotifier extends Notifier<int> {
  @override
  int build() {
    unawaited(_load());
    return ModStore.webDavAutoBackupDays;
  }

  Future<void> _load() async {
    await ModStore.ensureLoaded();
    state = ModStore.webDavAutoBackupDays;
  }

  Future<void> set(int value) async {
    await ModStore.setWebDavAutoBackupDays(value);
    state = value;
  }
}

final webdavAutoDaysProvider = NotifierProvider<WebdavAutoDaysNotifier, int>(
  WebdavAutoDaysNotifier.new,
);
