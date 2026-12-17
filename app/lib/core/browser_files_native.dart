/// The desktop keeps its files on disk; there is nothing to prepare.
Future<void> prepareBrowserStorage() async {}

/// The apps keep their notes when signing out.
Future<void> forgetBrowserStorage() async {}

/// Nothing is buffered on the desktop.
Future<void> persistBrowserStorage() async {}
