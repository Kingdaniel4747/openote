/// Browser half of the code runner: running code needs the native engines,
/// so a run in the browser reports that instead.
library;

import 'code_runner.dart';

Future<CodeOutput> runCode({
  required String language,
  required String source,
  List<CodeTable> tables = const [],
  String? sqliteLibrary,
  Duration timeout = kCodeRunTimeout,
}) async =>
    const CodeOutput.error('Running code is only available in the desktop app.');
