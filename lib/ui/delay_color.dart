import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

const _tierGreen = Color(0xFF43A047);
const _tierYellowGreen = Color(0xFFC0CA33);
const _tierOrange = Color(0xFFFB8C00);
const _tierRed = Color(0xFFE53935);

extension DelayColorScheme on ColorScheme {
  Color? delayColor(int? delay) {
    if (delay == null) return null;
    if (delay < 0) return _tierRed;
    if (delay < 200) return _tierGreen;
    if (delay < 500) return _tierYellowGreen;
    if (delay < 1000) return _tierOrange;
    return _tierRed;
  }

  /// Speed tiered by absolute MB/s: >=9 green, 5-9 yellow-green,
  /// 2-5 orange, below 2 red.
  Color? speedColor(double speed) {
    if (speed <= 0) return null;
    if (speed >= 9) return _tierGreen;
    if (speed >= 5) return _tierYellowGreen;
    if (speed >= 2) return _tierOrange;
    return _tierRed;
  }
}
