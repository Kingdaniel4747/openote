import 'package:flutter/services.dart';

/// A browser tab has no window of its own to raise.
abstract final class WindowFocus {
  static const channel = MethodChannel('openote/window_controls');
  static bool allowForegroundHandover() => false;
  static Future<bool> raiseSelf() async => false;
}
