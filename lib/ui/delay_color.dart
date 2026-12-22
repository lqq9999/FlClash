import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

extension DelayColorScheme on ColorScheme {
  Color? delayColor(int? delay) {
    if (delay == null) return null;
    if (delay < 0) {
      return brightness == Brightness.dark
          ? const Color(0xFFFF5252)
          : const Color(0xFFD50000);
    }
    if (delay < 200) {
      return brightness == Brightness.dark
          ? const Color(0xFF2EE6A8)
          : const Color(0xFF00A86B);
    }
    if (delay < 500) {
      return brightness == Brightness.dark
          ? const Color(0xFF2E9E5B)
          : const Color(0xFF1B7A43);
    }
    if (delay < 1000) {
      return brightness == Brightness.dark
          ? const Color(0xFFFFA726)
          : const Color(0xFFFF8F00);
    }
    return brightness == Brightness.dark
        ? const Color(0xFFEF5350)
        : const Color(0xFFC62828);
  }
}
