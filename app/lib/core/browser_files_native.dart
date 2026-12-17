/// The desktop keeps its files on disk; there is nothing to prepare.
Future<void> prepareBrowserStorage() async {}

/// Only the browser view has a sign-in page of its own.
({String server, String user, bool admin, String token})? takeBrowserSignIn() => null;

/// Only the browser view has a sign-in page of its own.
void markBrowserSignedIn() {}

/// The apps keep their notes when signing out.
Future<void> forgetBrowserStorage() async {}

/// Nothing is buffered on the desktop.
Future<void> persistBrowserStorage() async {}
