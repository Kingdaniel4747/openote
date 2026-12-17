/// Run a code cell — SQL and JavaScript, sandboxed (v0.14 plan §1–3).
///
/// The rules this file exists to enforce, in the order they matter:
///
///  1. **Nothing here is ever called except by a click** (or Ctrl+Enter on
///     the block being edited). Opening and importing pages never
///     touch this file.
///  2. **The engines have no ambient authority.** SQL runs in a fresh
///     in-memory SQLite with nothing attached; JS runs in a bare QuickJS
///     (JavaScriptCore on Apple) constructed DIRECTLY — deliberately not
///     through flutter_js's `getJavascriptRuntime()`, whose default enables
///     a fetch() bridge. The JS world is exactly the globals the prelude
///     installs: `tables`, `console.log`, `print`.
///  3. **Bounded**: a wall-clock timeout enforced by killing the run's
///     isolate, an output cap so a print loop cannot manufacture megabytes
///     that would persist everywhere, and a row cap on result tables.
///
/// The honest residual: `Isolate.kill` takes effect at a Dart safepoint,
/// and a single native call that never returns (a pathological recursive
/// CTE inside one sqlite3_step, an infinite JS loop inside one eval) has
/// none — the UI gets its timeout answer on time, but that thread burns CPU
/// until its call completes or the app exits. Closing it needs the engines'
/// own interrupt hooks (sqlite3_progress_handler, JS_SetInterruptHandler),
/// which the current bindings do not expose. "A stranger's cell can waste
/// CPU, and nothing else" still holds; the five-second bound on the waste
/// does not yet, and this comment is the record of that.
library;

import 'dart:convert';

export 'code_run_native.dart' if (dart.library.js_interop) 'code_run_web.dart' show runCode;


/// How long a run may take before it is stopped.
const kCodeRunTimeout = Duration(seconds: 5);

/// Output text cap: past this the output is truncated with a notice. The
/// output PERSISTS in the block and syncs, so this is a format guard, not a
/// UI nicety.
const kMaxOutputChars = 64 * 1024;

/// Result-table row cap, same reasoning as the CSV import cap: the result
/// becomes a widget the canvas lays out.
const kMaxOutputRows = 200;

/// Languages the Run button appears for.
bool isRunnableLanguage(String? language) =>
    language == 'sql' || language == 'js' || language == 'javascript';

/// A page table handed to the run: [name] is the raw first header cell (the
/// runner sanitises), [cells] the padded rectangular grid, header first.
typedef CodeTable = ({String name, List<List<String>> cells});

/// What a run produced. Stored in the block's content as
/// `{output: toJson(), ranAt: …}` — additively, so older builds render the
/// source untouched and simply show no output.
class CodeOutput {
  const CodeOutput.text(String this.text)
      : kind = 'text',
        cells = null,
        truncated = false;
  const CodeOutput.error(String this.text)
      : kind = 'error',
        cells = null,
        truncated = false;
  const CodeOutput.table(List<List<String>> this.cells,
      {this.truncated = false})
      : kind = 'table',
        text = null;
  CodeOutput._(this.kind, this.text, this.cells, this.truncated);

  final String kind; // text | table | error
  final String? text;
  final List<List<String>>? cells;
  final bool truncated;

  Map<String, dynamic> toJson() => {
        'kind': kind,
        if (text != null) 'text': text,
        if (cells != null) 'cells': cells,
        if (truncated) 'truncated': true,
      };

  static CodeOutput? fromJson(Object? j) {
    if (j is! Map) return null;
    final kind = j['kind'];
    if (kind is! String) return null;
    return CodeOutput._(
      kind,
      j['text'] as String?,
      (j['cells'] as List?)
          ?.map((r) => [for (final c in (r as List)) '$c'])
          .toList(),
      j['truncated'] == true,
    );
  }
}

