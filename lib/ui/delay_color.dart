import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

extension DelayColorScheme on ColorScheme {
  Color? delayColor(int? delay) {
    if (delay == null) return null;
    if (delay < 0) return error;
    if (delay < 200) {
      return brightness == Brightness.dark
          ? const Color(0xFF2EE6A8)
          : const Color(0xFF00A86B);
    }
    if (delay < 500) return Color.lerp(success, warning, 0.65);
    if (delay < 1000) return Color.lerp(warning, error, 0.45);
    return error;
  }
}
