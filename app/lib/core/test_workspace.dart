import 'dart:io';

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Development only: a separate notes folder (`Documents\Openote Test`) for
/// trying out sync without touching the real notes. Only debug builds
/// (`flutter run`) read the switch; an installed Openote never does.
abstract final class TestWorkspace {
  static const folder = 'Openote Test';

  /// Whether this run uses the test folder. Set once at startup.
  static bool active = false;

  static Future<File> _marker() async => File(
      p.join((await getApplicationSupportDirectory()).path, 'use-test-workspace'));

  /// Reads the switch before the workspace opens.
  static Future<bool> load() async {
    if (!kDebugMode) return active = false;
    try {
      return active = await (await _marker()).exists();
    } catch (_) {
      return active = false;
    }
  }

  /// Takes effect at the next start.
  static Future<void> choose(bool on) async {
    final marker = await _marker();
    if (on) {
      await marker.create(recursive: true);
    } else if (await marker.exists()) {
      await marker.delete();
    }
  }
}
