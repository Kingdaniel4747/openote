/// The operating system underneath, safe to ask in a browser too.
///
/// `dart:io`'s `Platform` throws in a browser build, so code that runs there
/// asks these instead. In a browser every answer is "none of them".
library;

import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;

bool get hostIsWindows => !kIsWeb && Platform.isWindows;
bool get hostIsMacOS => !kIsWeb && Platform.isMacOS;
bool get hostIsIOS => !kIsWeb && Platform.isIOS;
Map<String, String> get hostEnvironment =>
    kIsWeb ? const {} : Platform.environment;
String get hostPathSeparator => kIsWeb ? '/' : Platform.pathSeparator;
