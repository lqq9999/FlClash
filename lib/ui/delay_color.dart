import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

extension DelayColorScheme on ColorScheme {
  Color? delayColor(int? delay) {
    if (delay == null) return null;
    if (delay < 0) return const Color(0xFFE53935);
    if (delay < 200) return const Color(0xFF43A047);
    if (delay < 500) return const Color(0xFFC0CA33);
    if (delay < 1000) return const Color(0xFFFB8C00);
    return const Color(0xFFE53935);
  }
}
