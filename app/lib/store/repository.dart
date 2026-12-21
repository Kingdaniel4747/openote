import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ChangeNotifier, kIsWeb, visibleForTesting;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/common.dart';

import 'sqlite_backend.dart';

import '../core/ids.dart';
import '../core/test_workspace.dart';
import '../ink/ink_codec.dart' show inkMimeType;
import '../ink/ink_storage.dart';
import '../model/models.dart';
import 'database.dart';
import 'media_store.dart';
import 'notebook_writer.dart';

/// The `workspace.json` layout this build writes and understands (spec §7's
/// `format.major`).
///
/// **Why this number is now read and not merely written.** [_loadWorkspace]
/// skips any registry entry whose file is not there
/// (`if (File(file).existsSync())`), and [_saveWorkspace] then rewrites the
/// whole registry from whatever survived. So a student who upgrades the laptop
/// in October and the desktop at Christmas opens the old build on a migrated
/// workspace, sees an empty sidebar, creates one notebook — and *permanently
/// prunes all the others*. Nothing on disk was corrupt; the old build simply
/// wrote down what it could see.
///
/// This is the only mechanical guard against that, and it has to be shipped
/// and baked **before** any release moves a container (v0.17 plan, Step 8),
/// which is why it lands first with nothing yet depending on it.
///
/// Format 2 is still accepted so workspaces written by earlier releases remain
/// readable. New writes use the original local-only layout.
const int workspaceFormat = 2;

typedef SeededNotebook = ({
  NotebookRef notebook,
  TreeNode section,
  TreeNode page
});

/// Workspace + notebook persistence. One SQLite CommonDatabase handle per open
/// .onote (File Format Spec §2); workspace.json registry per spec §7.
class Repository {
  Repository._(this.workspaceDir);
  final Directory workspaceDir;
  static const recycleBinDirectoryName = 'Recycle Bin';
  final Map<String, CommonDatabase> _open = {}; // notebookId -> db
  // Compatibility-only locations from the removed sync layout. They are never
  // scanned at startup; an old blob is copied only if a page asks for it.
  final Map<String, String> _legacyAssetRoots = {};
  final List<NotebookRef> notebooks = [];

  /// Emitted when the background workspace scan finds a manually added
  /// notebook, so an already open notebook overview updates on its own.
  final _NotebookNotifier _notebooksChanged = _NotebookNotifier();
  ChangeNotifier get notebooksChanged => _notebooksChanged;
  // Soft-deleted notebooks (ORG-7). Their complete `.onotebook` directory is
  // moved under `Recycle Bin`, so restore is lossless and the live workspace
  // never contains a notebook that is no longer in the sidebar.
  final List<NotebookRef> trashedNotebooks = [];

  static Future<Repository> open() async {
    final dir = await resolveWorkspaceDir();
    final repo = Repository._(dir);
    await repo._loadWorkspace();
    // The browser view gets its notebooks from the sync server only.
    if (repo.notebooks.isEmpty && !kIsWeb) {
      await repo.createNotebook('My Notebook');
    }
    return repo;
  }

  /// Open a workspace at an explicit directory, bypassing platform folder
  /// resolution. For tests/tools that need an isolated, path_provider-free
  /// workspace. Does NOT seed a default notebook.
  static Future<Repository> openAt(Directory dir) async {
    await dir.create(recursive: true);
    final repo = Repository._(dir);
    await repo._loadWorkspace();
    return repo;
  }

  /// Prefer ~/Documents/Openote, but fall back to the app-support directory.
  /// On Windows the Documents "known folder" can be redirected (OneDrive) so
  /// the literal path may not exist — creating it then fails with errno 2.
  ///
  /// Public because `main()` needs the answer *before* it opens anything: the
  /// single-instance lock lives in this folder, and a second Openote has to
  /// find it and step aside before it paints a window (see
  /// `core/single_instance.dart`).
  static Future<Directory> resolveWorkspaceDir() async {
    if (kIsWeb) {
      // The browser keeps its files in memory (core/browser_files_web.dart).
      return Directory('/Openote')..createSync(recursive: true);
    }
    Future<Directory?> tryCreate(Future<Directory> Function() base) async {
      try {
        final root = await base();
        final dir = Directory(p.join(root.path,
            TestWorkspace.active ? TestWorkspace.folder : 'Openote'));
        await dir.create(recursive: true);
        return dir;
      } catch (_) {
        return null;
      }
    }

    final dir = await tryCreate(getApplicationDocumentsDirectory) ??
        await tryCreate(getApplicationSupportDirectory);
    if (dir == null) {
      throw StateError(
          'Openote could not create a workspace folder in Documents or app data.');
    }
    return dir;
  }

  File get _workspaceFile => File(p.join(workspaceDir.path, 'workspace.json'));

  /// True when the registry was unreadable and a backup had to be used (or
  /// nothing could be recovered) — the UI warns rather than silently pretending
  /// the workspace is empty.
  String? workspaceRecoveryNote;

  /// Non-null when `workspace.json` was written by a newer Openote than this
  /// one, in which case this build reads the registry and **never rewrites
  /// it** — see [workspaceFormat] for the notebook-pruning disaster that
  /// prevents.
  ///
  /// Two fields for the same reason `OpenNotebookResult` has two: `message` is
  /// plain sentences safe to put in front of anybody, `details` is the version
  /// numbers, which belong behind an Advanced fold and nowhere else.
  ({String message, String details})? registryReadOnly;

  /// The registry's layout number, tolerant of every shape this file has had.
  ///
  /// Before the guard existed the field was written — and documented in spec
  /// §7 — as `{"major": 1, "minor": 0}`, and that is what every workspace on
  /// disk today still carries. A bare integer is accepted too so that a future
  /// build which flattens the field is still guarded by this one. **An
  /// unrecognised shape means "written by a build that predates the guard",
  /// which is by definition not newer than us**: guessing "newer" there would
  /// lock every existing user out of their own notebook list, which is the
  /// exact harm the guard exists to prevent.
  static int _formatOf(Map<String, dynamic> j) {
    final f = j['format'];
    if (f is num) return f.toInt();
    if (f is Map && f['major'] is num) return (f['major'] as num).toInt();
    return workspaceFormat;
  }

  Future<void> _loadWorkspace() async {
    // Try the live registry, then the `.bak` written before the last replace.
    // A registry we can't parse must never look like "you have no notebooks".
    Map<String, dynamic>? j;
    for (final candidate in [
      _workspaceFile,
      File('${_workspaceFile.path}.bak')
    ]) {
      if (!candidate.existsSync()) continue;
      try {
        final decoded = jsonDecode(await candidate.readAsString());
        if (decoded is Map<String, dynamic>) {
          j = decoded;
          // `.path`, not the `File` objects. `_workspaceFile` is a getter that
          // returns a NEW `File` each call, and `dart:io`'s File does not
          // override `==` — so comparing the objects was always true, and the
          // "recovered from the backup" note was shown on every single launch,
          // including every successful one. A recovery notice that appears
          // when nothing was recovered is worse than none.
          if (candidate.path != _workspaceFile.path) {
            workspaceRecoveryNote =
                'workspace.json was unreadable; recovered from the backup.';
          }
          break;
        }
      } catch (_) {
        // Try the next candidate.
      }
    }
    if (j == null) {
      // Recover folders before the caller can seed an empty default notebook.
      await refreshNotebooks();
      final recovered = notebooks.length + trashedNotebooks.length;
      if (recovered > 0) {
        workspaceRecoveryNote =
            'workspace.json was missing or unreadable; recovered '
            '$recovered notebook${recovered == 1 ? '' : 's'} from disk.';
      }
      return;
    }
    final found = _formatOf(j);
    if (found > workspaceFormat) {
      // Load everything below as usual — the entries this build CAN see are
      // still real notebooks and the user should be able to open them. What it
      // must not do is write the list back.
      registryReadOnly = (
        message: 'This list of notebooks was last used by a newer version of '
            'Openote, so Openote is only reading it, not changing it. '
            'Notebooks you add, rename or delete now will be forgotten when '
            'you next start up.\n\n'
            'Updating Openote to the latest version fixes this. Nothing '
            'already in the list can be lost in the meantime.',
        details: 'workspace.json is format $found; this build writes and '
            'understands format $workspaceFormat.',
      );
    }
    _settings = (j['settings'] as Map?)?.cast<String, dynamic>() ?? {};
    var relocated = false;
    for (final n in (j['notebooks'] as List? ?? const [])) {
      final m = (n as Map).cast<String, dynamic>();
      // `p.join` with a RELATIVE path, which is what `_registryPath` writes: for
      // a notebook sitting directly in the workspace that is still the bare
      // basename every registry on disk holds today, and for a migrated one it
      // is `.cache/<id>/cache.onote`. An absolute path wins outright, which is
      // how a notebook moved into a cloud folder resolves.
      final id = m['id'] as String;
      var file = p.join(workspaceDir.path, m['file'] as String);
      final manualMove = _manualNotebookLocation(file);
      if (!File(file).existsSync() && manualMove != null) {
        file = manualMove;
        relocated = true;
      }
      final ref = NotebookRef(
          id: id, file: file, title: m['title'] as String? ?? 'Notebook');
      notebooks.add(ref);
      _rememberLegacyAssetFolder(
          ref, m['legacyAssets'] as String? ?? m['logDir'] as String?);
    }
    for (final n in (j['trashed'] as List? ?? const [])) {
      final m = (n as Map).cast<String, dynamic>();
      final id = m['id'] as String;
      var file = p.join(workspaceDir.path, m['file'] as String);
      final manualMove = _manualNotebookLocation(file);
      if (!File(file).existsSync() && manualMove != null) {
        file = manualMove;
        relocated = true;
      }
      {
        final ref = NotebookRef(
            id: id,
            file: file,
            title: m['title'] as String? ?? 'Notebook',
            deletedAt: (m['deletedAt'] as num?)?.toInt() ?? nowMs());
        trashedNotebooks.add(ref);
        _rememberLegacyAssetFolder(
            ref, m['legacyAssets'] as String? ?? m['logDir'] as String?);
        // Older builds kept a trashed notebook in its live location and only
        // changed this registry list. Move such entries once on startup into
        // the real recycle-bin folder; afterwards the registry points at the
        // moved folder and normal restore/purge paths take over.
        if (File(ref.file).existsSync() && !_isInRecycleBin(ref.file)) {
          try {
            final destination = _recyclePathFor(ref);
            _moveNotebook(ref, destination);
            ref.file = destination;
            relocated = true;
          } catch (_) {
            // Keep the old entry usable rather than losing a recoverable
            // notebook when an antivirus or another process has it locked.
          }
        }
      }
    }
    // The registry is the fast path. A cloud folder can contain hundreds of
    // containers and `listSync` made opening the notebook overview wait for
    // every Nextcloud file operation. Discover manual copies after the UI is
    // usable; discovery reads identity metadata, never the stored media.
    if (relocated && registryReadOnly == null) await _saveNow();
    final needsReconcile = [...notebooks, ...trashedNotebooks].any((ref) =>
        !File(ref.file).existsSync() ||
        (_isStructuredNotebook(ref) &&
            (p.basenameWithoutExtension(p.dirname(ref.file)) != ref.title ||
                p.basenameWithoutExtension(ref.file) != ref.title)));
    if (notebooks.isEmpty || needsReconcile) {
      await refreshNotebooks();
    } else {
      unawaited(refreshNotebooks());
    }
  }

  Future<void>? _discovery;

  /// A shallow, coalesced scan at startup and when notebook management opens.
  /// Images and PDF contents are never traversed or decoded for discovery.
  Future<void> refreshNotebooks() {
    if (_disposed) return Future.value();
    return _discovery ??= _discoverUnregisteredNotebooks().whenComplete(() {
      _discovery = null;
    });
  }

  Future<File?> _notebookContainer(FileSystemEntity entry) async {
    if (entry is File && p.extension(entry.path).toLowerCase() == '.onote') {
      return entry;
    }
    if (entry is! Directory ||
        p.extension(entry.path).toLowerCase() != '.onotebook') {
      return null;
    }
    final expected = File(
        p.join(entry.path, '${p.basenameWithoutExtension(entry.path)}.onote'));
    if (await expected.exists()) return expected;
    // A manually renamed folder can still contain its original container name.
    File? found;
    await for (final child in entry.list(followLinks: false)) {
      if (child is File && p.extension(child.path).toLowerCase() == '.onote') {
        if (found != null) return null; // Ambiguous: do not guess a notebook.
        found = child;
      }
    }
    return found;
  }

  String? _storedNotebookId(String path) {
    CommonDatabase? db;
    try {
      db = openSqliteFile(path, readOnly: true);
      final raw = db
          .select("SELECT value FROM notebook_meta WHERE key='notebook_id'")
          .firstOrNull?['value'];
      if (raw is String) {
        final decoded = jsonDecode(raw);
        if (decoded is String && decoded.isNotEmpty) return decoded;
      }
    } catch (_) {
      // Older containers may lack this metadata. Their content stays readable.
    } finally {
      db?.dispose();
    }
    return null;
  }

  Future<void> _discoverUnregisteredNotebooks() async {
    var adopted = false;
    final renamedTitles = <String>{};
    // First repair stale display labels from existing, consistently named
    // folders. This prevents an old duplicate label from renaming the original.
    for (final ref in [...notebooks, ...trashedNotebooks]) {
      if (_isStructuredNotebook(ref) && File(ref.file).existsSync()) {
        final folderTitle = p.basenameWithoutExtension(p.dirname(ref.file));
        if (folderTitle == p.basenameWithoutExtension(ref.file) &&
            folderTitle != ref.title) {
          final legacySuffix = RegExp('^${RegExp.escape(ref.title)}-(\\d+)\$')
              .firstMatch(folderTitle);
          ref.title = legacySuffix == null
              ? folderTitle
              : '${ref.title} ${legacySuffix.group(1)}';
          renamedTitles.add(ref.id);
          adopted = true;
        }
      }
    }
    for (final directory in [workspaceDir, recycleBinDir]) {
      try {
        if (!await directory.exists()) continue;
        await for (final entry in directory.list(followLinks: false)) {
          if (_disposed) return;
          try {
            final container = await _notebookContainer(entry);
            if (_disposed) return;
            if (container == null) continue;
            if (notebookFileProblem(container.path) != null) continue;
            var ref = notebookAt(container.path);
            final storedId = ref?.id ?? _storedNotebookId(container.path);
            ref ??= [...notebooks, ...trashedNotebooks]
                .where((n) => n.id == storedId && !File(n.file).existsSync())
                .firstOrNull;
            final oldFile = ref?.file;
            final inTrash = _isInRecycleBin(container.path);
            final structured =
                p.extension(container.parent.path).toLowerCase() ==
                    '.onotebook';
            final fileWasRenamed = oldFile != null &&
                !p.equals(oldFile, container.path) &&
                p.equals(p.dirname(oldFile), container.parent.path);
            final wantedTitle = ref != null && renamedTitles.contains(ref.id)
                ? ref.title
                : structured && !fileWasRenamed
                    ? p.basenameWithoutExtension(container.parent.path)
                    : p.basenameWithoutExtension(container.path);
            final isNew = ref == null;
            if (ref == null) {
              var id = storedId ?? newId();
              if ([...notebooks, ...trashedNotebooks].any((n) => n.id == id)) {
                id = newId(); // Independently copied book, not a moved book.
              }
              ref = NotebookRef(
                  id: id,
                  file: container.path,
                  title: wantedTitle,
                  deletedAt: inTrash ? nowMs() : null);
              (inTrash ? trashedNotebooks : notebooks).add(ref);
            } else if (!p.equals(ref.file, container.path)) {
              closeNotebook(ref.id);
              ref.file = container.path;
              if (inTrash && notebooks.remove(ref)) {
                ref.deletedAt ??= nowMs();
                trashedNotebooks.add(ref);
              } else if (!inTrash && trashedNotebooks.remove(ref)) {
                ref.deletedAt = null;
                notebooks.add(ref);
              }
            }
            final localBlobs =
                Directory(p.join(container.parent.path, 'blobs'));
            if (await localBlobs.exists()) {
              _rememberLegacyAssetFolder(ref, container.parent.path);
            }
            final title = availableNotebookTitle(wantedTitle,
                exceptId: ref.id, currentFile: ref.file);
            final changed = isNew ||
                !structured ||
                oldFile != ref.file ||
                ref.title != title ||
                renamedTitles.contains(ref.id) ||
                (structured && p.basenameWithoutExtension(ref.file) != title);
            if (changed && registryReadOnly == null) {
              _renameNotebookFiles(ref, title, structureFlat: !structured);
              ref.title = title;
              _writeNotebookIdentity(_db(ref.id), ref.id, title);
            }
            adopted = adopted || changed;
          } catch (_) {
            // A partial/locked cloud file must not hide the following books.
          }
        }
      } catch (_) {
        // An unavailable directory can be retried when management opens.
      }
    }
    if (adopted && !_disposed) {
      if (registryReadOnly == null) {
        try {
          await _saveNow();
        } catch (_) {
          // _enqueueWorkspaceWrite records the failure for the save indicator.
        }
      }
      if (!_disposed) _notebooksChanged.changed();
    }
  }

  void _rememberLegacyAssetFolder(NotebookRef ref, String? registeredFolder) {
    if (registeredFolder == null || registeredFolder.isEmpty) return;
    final root = p.isAbsolute(registeredFolder)
        ? registeredFolder
        : p.join(workspaceDir.path, registeredFolder);
    ref.legacyAssetRoot = root;
    _legacyAssetRoots[ref.id] = root;
  }

  /// Recognise exactly the documented manual reorganisation, without moving
  /// or deleting any user file ourselves.
  String? _manualNotebookLocation(String oldFile) {
    final stem = p.basenameWithoutExtension(oldFile);
    final candidate = p.join(
      workspaceDir.path,
      '$stem.onotebook',
      '$stem.onote',
    );
    return File(candidate).existsSync() ? candidate : null;
  }

  static String _mimeOf(Uint8List bytes) {
    bool starts(List<int> signature) =>
        bytes.length >= signature.length &&
        List.generate(signature.length, (i) => bytes[i] == signature[i])
            .every((matches) => matches);
    if (starts(const [0x89, 0x50, 0x4e, 0x47])) return 'image/png';
    if (starts(const [0xff, 0xd8, 0xff])) return 'image/jpeg';
    if (starts(const [0x47, 0x49, 0x46, 0x38])) return 'image/gif';
    if (starts(const [0x25, 0x50, 0x44, 0x46])) return 'application/pdf';
    if (bytes.length >= 12 &&
        starts(const [0x52, 0x49, 0x46, 0x46]) &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return 'image/webp';
    }
    return 'application/octet-stream';
  }

  // Workspace-registry write serialisation. `workspace.json` lists every
  // notebook, and it used to be written with a bare (truncate-then-write)
  // `writeAsString`, fire-and-forget, up to three times per page switch. Any
  // crash inside that window truncated the file and the app then loaded ZERO
  // notebooks. Writes are now atomic (tmp + rename), chained so they can never
  // interleave, and coalesced so routine session state doesn't hammer the disk.
  Future<void> _writeChain = Future<void>.value();
  Timer? _writeDebounce;
  bool _writePending = false;

  /// The last workspace-write failure, if there has been one.
  ///
  /// Recorded rather than thrown, because the debounced path has nobody to
  /// throw to. `AppState` already surfaces `saveError` for page saves; this is
  /// the registry's equivalent and exists so a swallowed failure is still
  /// *discoverable*.
  Object? lastWorkspaceWriteError;

  /// Put one workspace write on the shared chain.
  ///
  /// **Returns a future that reports failure; leaves behind one that cannot.**
  /// That split is the whole point, and it fixes two distinct faults:
  ///
  /// *A failed write used to poison every later one.* `_writeChain.then(...)`
  /// on an already-errored future skips the callback entirely and
  /// re-propagates the old error for ever — so a single transient failure
  /// (antivirus holding the file, a redirected folder, a full disk) meant
  /// `workspace.json` was never written again for the lifetime of the process,
  /// and every subsequent `createNotebook` / `trashNotebook` threw someone
  /// else's stale exception. `_writeChain` is now the *recovered* future, so
  /// ordering is still guaranteed but failure does not accumulate.
  ///
  /// *A failed write used to escape into nowhere.* The debounced path awaits
  /// nothing, so an error there becomes an unhandled async error — which
  /// `flutter test` charges to whichever test happens to be running when it
  /// lands. That is precisely how a 400 ms registry write racing a temp
  /// directory's teardown produced an intermittent failure in an *unrelated*
  /// test, on the slowest CI runner and only there.
  Future<void> _enqueueWorkspaceWrite() {
    final result = _writeChain.then((_) => _saveWorkspace());
    _writeChain = result.catchError((Object e) {
      lastWorkspaceWriteError = e;
    });
    return result;
  }

  /// Queue an atomic workspace write. Coalesces bursts; returns immediately.
  void _scheduleSaveWorkspace() {
    _writePending = true;
    _writeDebounce?.cancel();
    _writeDebounce = Timer(const Duration(milliseconds: 400), () {
      // `.ignore()` rather than a bare call: it marks the future handled, so a
      // failure is recorded in `lastWorkspaceWriteError` and goes no further.
      // Dropping the future on the floor instead is what made this an
      // unhandled error.
      _enqueueWorkspaceWrite().ignore();
    });
  }

  /// Drop a pending debounced workspace write without performing it.
  ///
  /// For `AppState.cancelPendingSave` — a widget test that navigates arms the
  /// 400 ms debounce inside testWidgets' fake-async zone, where the write's
  /// file I/O could never complete and the armed timer fails the framework's
  /// own no-pending-timers invariant. `_writePending` is left true, so a later
  /// [flushWorkspace] still writes everything that was owed.
  void cancelPendingWorkspaceWrite() => _writeDebounce?.cancel();

  /// Write any pending workspace state now and wait for it (called on
  /// shutdown, and by any test that is about to delete the directory it lives
  /// in).
  ///
  /// **This one throws**, unlike the debounced path — a caller that asked to
  /// wait has somewhere to put the answer.
  Future<void> flushWorkspace() async {
    _writeDebounce?.cancel();
    if (_writePending) {
      await _enqueueWorkspaceWrite();
      return;
    }
    // Nothing pending: still wait for anything already in flight, but do not
    // resurrect an old failure that `_enqueueWorkspaceWrite` already recorded.
    await _writeChain;
  }

  /// Chain a write and wait for it — for structural changes (notebook created,
  /// renamed, trashed, purged) that must be durable before we report success.
  /// Goes through the same chain as the debounced writes so the two can never
  /// interleave on the file.
  Future<void> _saveNow() {
    if (!muteLocalWrites) onLocalWrite?.call();
    _writeDebounce?.cancel();
    _writePending = true;
    return _enqueueWorkspaceWrite();
  }

  Future<void> _saveWorkspace() async {
    if (_disposed) return; // the workspace may no longer exist
    _writePending = false;
    // A registry written by a newer build is read, never rewritten. Rewriting
    // it from what THIS build managed to load is the pruning disaster
    // [workspaceFormat] documents, and it is one `createNotebook` away. Silent
    // here on purpose: the message is already on screen, via
    // `AppState.saveError`.
    if (registryReadOnly != null) return;
    await _writeAtomic(const JsonEncoder.withIndent('  ').convert({
      'format': {'major': _formatToWrite, 'minor': 0},
      'workspace_id': _workspaceId ??= newId(),
      'notebooks': [
        for (final n in notebooks)
          {
            'id': n.id,
            'file': _registryPath(n.file),
            'title': n.title,
            if (_legacyAssetRoots[n.id] case final legacy?)
              'legacyAssets': legacy,
            // Always absolute: the shared folder is by definition outside the
            // workspace, so a basename would be meaningless.
          }
      ],
      'trashed': [
        for (final n in trashedNotebooks)
          {
            'id': n.id,
            // Same rules as the live list above. `trashNotebook` moves the
            // very same NotebookRef between the two, so a notebook deleted
            // after being moved to a cloud folder kept its absolute path and
            // was then written as a bare basename — dropped at the next load,
            // unrecoverable, and its file orphaned. The 30-day retention
            // promise quietly became "until you restart".
            'file': _registryPath(n.file),
            'title': n.title,
            'deletedAt': n.deletedAt,
            if (_legacyAssetRoots[n.id] case final legacy?)
              'legacyAssets': legacy,
          }
      ],
      'settings': _settings,
    }));
  }

  /// How a notebook's container path is recorded in `workspace.json`.
  ///
  /// Files inside the workspace are stored as relative paths so a complete
  /// workspace backup can be restored at a different location.
  String _registryPath(String file) => p.isWithin(workspaceDir.path, file)
      ? p.relative(file, from: workspaceDir.path)
      : file;

  /// New registries use the local-only format.
  int get _formatToWrite => 1;

  /// Atomic replace: write a temp file, flush it to disk, keep the previous
  /// version as `.bak`, then rename over the original. `rename` within a
  /// directory is atomic on NTFS, APFS and ext4, so a crash leaves either the
  /// old file or the new one — never a truncated one.
  Future<void> _writeAtomic(String contents) async {
    final target = _workspaceFile;
    final tmp = File('${target.path}.tmp');
    try {
      final handle = await tmp.open(mode: FileMode.writeOnly);
      try {
        await handle.writeString(contents);
        await handle.flush();
      } finally {
        await handle.close();
      }
      if (target.existsSync()) {
        try {
          await target.copy('${target.path}.bak');
        } catch (_) {/* a missing backup must never block the real write */}
      }
      // Re-checked here, not only at the top of `_saveWorkspace`. Every line
      // above this one is an `await`, and the workspace can be disposed — or,
      // in a test, have its whole directory deleted — during any of them. The
      // top-of-function guard cannot see that; it already ran. Bailing quietly
      // is right because a disposed repository has, by definition, nobody left
      // who wants this file.
      if (_disposed) {
        try {
          if (tmp.existsSync()) await tmp.delete();
        } catch (_) {/* best effort */}
        return;
      }
      await tmp.rename(target.path);
    } catch (_) {
      // Leave the existing (valid) file alone rather than half-replacing it.
      try {
        if (tmp.existsSync()) await tmp.delete();
      } catch (_) {/* best effort */}
      rethrow;
    }
  }

  String? _workspaceId;

  /// Workspace settings (spec §7): session state, custom colours, templates.
  Map<String, dynamic> _settings = {};
  dynamic getSetting(String key) => _settings[key];

  /// Every settings key currently held. For callers that store a FAMILY of
  /// keys under a prefix (`protect:<notebook>:<node>`) and need to enumerate
  /// them without knowing the ids in advance.
  Iterable<String> settingKeys() => _settings.keys.toList(growable: false);

  void setSetting(String key, dynamic value) {
    // A null value REMOVES the key rather than storing a null. Without this a
    // "protected" flag could only ever be set, never taken off — the map would
    // keep the key and a prefix scan would still find it.
    if (value == null) {
      _settings.remove(key);
    } else {
      _settings[key] = value;
    }
    // Session state (view memory, last page) changes constantly — coalesce.
    _scheduleSaveWorkspace();
  }

  /// The open handle for [notebookId], opening it if this session has not yet.
  ///
  /// **[openExistingOnote], not [openOnote]** (v0.17 plan, Step 8 item 2). Every
  /// notebook reaching this line is one the registry already lists, so the file
  /// is *expected* to be there and a missing one is a fault to report, never a
  /// notebook to invent. Before this, a registered container whose path had gone
  /// — an unmounted drive, a cloud client that evicted the file, a user who
  /// moved it in Explorer — was silently re-seeded as an empty 73,728-byte
  /// notebook that `notebookFileProblem` then called *"looks like a notebook"*.
  /// The three callers that really do mean "make me one" ([createNotebook],
  /// [adoptLogDirectory], [adoptWorkspaceNotebook]) call [openOnote] directly
  /// and put the handle in `_open` themselves, so none of them comes through
  /// here.
  /// The notebook's open container, for the flashcard store
  /// (`flashcards/flashcard_store.dart`), which owns its own table.
  CommonDatabase containerFor(String notebookId) => _db(notebookId);

  CommonDatabase _db(String notebookId) {
    final nb = [...notebooks, ...trashedNotebooks]
        .firstWhere((n) => n.id == notebookId);
    return _open.putIfAbsent(
        notebookId,
        () => _track(
            openExistingOnote(nb.file, notebookId: nb.id, title: nb.title)));
  }

  /// The container-level writer for [notebookId]. Built per call rather than
  /// cached beside `_open`: [NotebookWriter] is a stateless wrapper over the
  /// handle, so a second cache to keep in step would be pure risk.
  NotebookWriter _writer(String notebookId) => NotebookWriter(_db(notebookId));

  /// Release this process's handle on a notebook's container.
  ///
  /// For handing the file to something else that will open it — today, the
  /// import writer isolate. Two connections to one WAL database is legal, but
  /// this one would sit on a stale page cache for the whole import and its
  /// decoded pages would describe a notebook that no longer exists. Closing is
  /// cheaper than reasoning about that, and the next read reopens.
  ///
  /// Safe to call for a notebook that was never opened.
  void closeNotebook(String notebookId) {
    _open.remove(notebookId)?.dispose();
    _decodedPages.remove(notebookId);
  }

  /// Write a **consistent** copy of a notebook's container to [destPath].
  ///
  /// Not `File.copy`. The container is open in WAL mode, so recent commits
  /// live in the `-wal` sidecar rather than the main file: copying the file
  /// alone can produce a database missing the last however-many saves, or —
  /// mid-checkpoint — a torn one. `VACUUM INTO` asks SQLite itself to
  /// serialise a complete, self-contained database at a consistent point,
  /// which is exactly what a backup has to be.
  ///
  /// Returns false if it couldn't (locked, out of disk); a backup that failed
  /// must never look like one that worked.
  bool snapshotContainer(String notebookId, String destPath) {
    try {
      final out = File(destPath);
      if (out.existsSync()) out.deleteSync();
      _db(notebookId).execute('VACUUM INTO ?', [destPath]);
      return out.existsSync() && out.lengthSync() > 0;
    } catch (_) {
      return false;
    }
  }

  // ── Notebooks ──────────────────────────────────────────────────────────

  final _creatingNotebookTitles = <String>{};

  Future<NotebookRef> createNotebook(String title) async =>
      (await createSeededNotebook(title,
              sectionTitle: 'Section 1', pageTitle: 'Untitled page'))
          .notebook;

  Future<SeededNotebook> createSeededNotebook(String title,
      {required String sectionTitle, required String pageTitle}) async {
    title = _validatedNotebookTitle(title);
    final key = title.toLowerCase();
    _ensureNotebookTitleAvailable(title);
    if (!_creatingNotebookTitles.add(key)) {
      throw StateError('A notebook with this name is being created.');
    }
    try {
      final id = newId();
      final file = _newNotebookPath(title);
      await Directory(p.dirname(file)).create(recursive: true);
      final ref = NotebookRef(id: id, file: file, title: title);
      final db = openOnote(file, notebookId: id, title: title);
      final writer = NotebookWriter(db);
      final section = TreeNode(kind: NodeKind.section, title: sectionTitle);
      final page =
          TreeNode(kind: NodeKind.page, parentId: section.id, title: pageTitle);
      try {
        writer.runInTransaction(() {
          writer.upsertNode(section);
          writer.upsertNode(page);
        });
      } catch (_) {
        db.dispose();
        rethrow;
      }
      notebooks.add(ref);
      _open[id] = _track(db);
      try {
        await _saveNow();
      } catch (_) {
        // Not in the registry: undo, so no half-made notebook stays visible.
        notebooks.remove(ref);
        _open.remove(id)?.dispose();
        for (final suffix in ['', '-wal', '-shm', '-journal']) {
          try {
            File('$file$suffix').deleteSync();
          } on FileSystemException {
            // Keep the original storage error.
          }
        }
        rethrow;
      }
      return (notebook: ref, section: section, page: page);
    } finally {
      _creatingNotebookTitles.remove(key);
    }
  }

  Future<NotebookRef> createImportedNotebook(String title) =>
      createNotebook(availableNotebookTitle(title));

  /// Imports reserve both the visible name and its portable directory.
  String availableNotebookTitle(String title,
      {String? exceptId, String? currentFile}) {
    final base =
        _validatedNotebookTitle(title.trim().isEmpty ? 'Notebook' : title);
    bool occupied(String candidate) =>
        [...notebooks, ...trashedNotebooks].any((n) =>
            n.id != exceptId &&
            n.title.trim().toLowerCase() == candidate.toLowerCase()) ||
        _notebookNameOccupied(candidate, currentFile: currentFile);
    if (!occupied(base)) return base;
    var number = 2;
    final numbered =
        RegExp('^${RegExp.escape(base)} (\\d+)\$', caseSensitive: false);
    for (final book in [...notebooks, ...trashedNotebooks]) {
      if (book.id == exceptId) continue;
      final match = numbered.firstMatch(book.title);
      final existingNumber = int.tryParse(match?.group(1) ?? '');
      if (existingNumber != null && existingNumber >= number) {
        number = existingNumber + 1;
      }
    }
    var candidate = '$base $number';
    while (occupied(candidate)) {
      candidate = '$base ${++number}';
    }
    return candidate;
  }

  bool _notebookNameOccupied(String title, {String? currentFile}) {
    for (final root in [workspaceDir.path, recycleBinDir.path]) {
      final folder = p.join(root, '$title.onotebook');
      final flat = p.join(root, '$title.onote');
      if (Directory(folder).existsSync() &&
          (currentFile == null || !p.equals(p.dirname(currentFile), folder))) {
        return true;
      }
      if (File(flat).existsSync() &&
          (currentFile == null || !p.equals(currentFile, flat))) {
        return true;
      }
    }
    return false;
  }

  /// Copy an existing notebook into this workspace.
  Future<NotebookRef> openExistingNotebook(String path, {String? title}) async {
    final file = File(path);
    if (!file.existsSync()) throw StateError('no notebook at $path');
    bool sameNotebook(NotebookRef n) => _isNotebookAt(n, path);

    final already = notebooks.where(sameNotebook).firstOrNull;
    if (already != null) return already;

    // The recycle bin counts. Joining a notebook you had deleted used to skip
    // this check entirely and copy the container again under a fresh id —
    // which is how a workspace ends up holding five ~95MB copies of one
    // notebook, each with its own local settings. Restoring
    // the entry you already have is both cheaper and what the user meant.
    final trashed = trashedNotebooks.where(sameNotebook).firstOrNull;
    if (trashed != null) {
      await restoreNotebook(trashed.id);
      return trashed;
    }

    final name =
        availableNotebookTitle(title ?? p.basenameWithoutExtension(path));
    final local = _newNotebookPath(name);
    await Directory(p.dirname(local)).create(recursive: true);
    await file.copy(local);
    if (!File(local).existsSync() ||
        File(local).lengthSync() != file.lengthSync()) {
      throw StateError('could not copy the notebook into this workspace');
    }

    final id = newId();
    final ref = NotebookRef(id: id, file: local, title: name);
    notebooks.add(ref);
    _open[id] = _track(openOnote(local, notebookId: id, title: name));
    _writeNotebookIdentity(_open[id]!, id, name);
    await _saveNow();
    return ref;
  }

  bool _isNotebookAt(NotebookRef n, String path) => p.equals(n.file, path);

  /// The registry entry for the notebook stored at [path] — live or in the
  /// recycle bin — or null when this workspace has never seen it.
  ///
  /// Exists for the *open this file* paths (the command line, a double-click
  /// in the file manager), which have to answer "do I already have this?"
  /// **before** deciding to copy anything. [openExistingNotebook] answers the
  /// same question internally, but only after it has committed to copying the
  /// file into the workspace, which a file already there does not need.
  NotebookRef? notebookAt(String path) =>
      notebooks.where((n) => _isNotebookAt(n, path)).firstOrNull ??
      trashedNotebooks.where((n) => _isNotebookAt(n, path)).firstOrNull;

  /// Register a `.onote` that is ALREADY sitting in the workspace folder,
  /// where it is, without copying it.
  ///
  /// The case is a file the user dropped into `Documents/Openote` by hand and
  /// then double-clicked. [openExistingNotebook] would answer it by copying —
  /// and since the obvious destination name is taken (by the source file
  /// itself) the copy lands as `Physics-1.onote`, leaving the workspace
  /// holding two containers for one notebook, the second of which is the one
  /// the user's edits go to. That is the same shape of mess as the five
  /// 95 MB copies described above, reached by an easier route.
  ///
  Future<NotebookRef> adoptWorkspaceNotebook(String path,
      {String? title}) async {
    if (!File(path).existsSync()) throw StateError('no notebook at $path');
    if (!p.isWithin(workspaceDir.path, path)) {
      throw StateError('$path is not inside the workspace');
    }
    final already = notebookAt(path);
    if (already != null) {
      if (trashedNotebooks.any((n) => n.id == already.id)) {
        await restoreNotebook(already.id);
      }
      return already;
    }
    final id = newId();
    final name = availableNotebookTitle(
        title ?? p.basenameWithoutExtension(path),
        currentFile: path);
    final ref = NotebookRef(id: id, file: path, title: name);
    notebooks.add(ref);
    _open[id] = _track(openOnote(path, notebookId: id, title: name));
    _writeNotebookIdentity(_open[id]!, id, name);
    _renameNotebookFiles(ref, name, structureFlat: true);
    await _saveNow();
    return ref;
  }

  // Copies/restores receive their own portable identity, independent of the
  // original notebook and of this workspace's disposable registry.
  void _writeNotebookIdentity(CommonDatabase db, String id, String title) {
    db.execute('SAVEPOINT notebook_identity');
    try {
      for (final entry in {'notebook_id': id, 'title': title}.entries) {
        db.execute(
            'INSERT OR REPLACE INTO notebook_meta(key,value) VALUES (?,?)',
            [entry.key, jsonEncode(entry.value)]);
      }
      db.execute('RELEASE notebook_identity');
    } catch (_) {
      db.execute('ROLLBACK TO notebook_identity');
      db.execute('RELEASE notebook_identity');
      rethrow;
    }
  }

  /// The page mirror's raw JSON, for tests that assert on what is actually
  /// stored rather than on what is read back.
  ///
  /// [readPage] deliberately inflates ink on the way out, so a test that only
  /// went through it could never tell whether the geometry was still in this
  /// column — which is the entire claim.
  @visibleForTesting
  String? rawPageJsonForTest(String notebookId, String pageId) =>
      _db(notebookId).select('SELECT json FROM page_mirror WHERE page_id=?',
          [pageId]).firstOrNull?['json'] as String?;

  /// Write page JSON straight into the mirror, bypassing every projection.
  ///
  /// For tests that need to construct a page the way an OLDER build wrote it —
  /// inline ink strokes, for instance. Going through [writePage] would run it
  /// through today's code and produce today's shape, which is precisely what a
  /// migration test must not do.
  @visibleForTesting
  void writePageRawForTest(
          String notebookId, String pageId, Map<String, dynamic> json) =>
      _db(notebookId).execute(
          'INSERT INTO page_mirror(page_id,json,mirror_rev,updated_at) '
          'VALUES(?,?,1,?) ON CONFLICT(page_id) DO UPDATE SET '
          'json=excluded.json, mirror_rev=mirror_rev+1, '
          'updated_at=excluded.updated_at',
          [pageId, jsonEncode(json), nowMs()]);

  /// The blob hashes a page declares, for the garbage-collection reachability
  /// test.
  @visibleForTesting
  List<String> blobRefsForTest(String notebookId, String pageId) => [
        for (final r in _db(notebookId)
            .select('SELECT hash FROM blob_refs WHERE page_id=?', [pageId]))
          r['hash'] as String
      ];

  /// Hand back the space a notebook is holding but no longer using.
  ///
  /// Two distinct kinds of waste, and they need different instruments:
  ///
  /// * **Free pages inside the container.** Deleting a 60-slide deck frees
  ///   SQLite pages, but the FILE keeps its high-water mark and reuses them
  ///   internally. `VACUUM` rewrites the database without them. The real
  ///   workspace's 97 MB container was holding 742 free pages ≈ 3 MB.
  /// * **The write-ahead log.** See [checkpointAndClose] — measured at 4–8 MB
  ///   per notebook, and on one of them larger than the database itself.
  ///
  /// `VACUUM` and not `PRAGMA incremental_vacuum`: the incremental form only
  /// releases pages the auto-vacuum bookkeeping knows about, and every
  /// notebook that exists today was created before that pragma was set. A full
  /// VACUUM works on both, and this runs from an explicit user action rather
  /// than on a timer, so its cost is one the user asked for.
  ///
  /// The interactive "new notebook" path is deliberately stricter than the
  /// import-copy path above: creating a second user-visible notebook with a
  /// generated numeric suffix hides a naming mistake. An empty structured
  /// directory is the one safe exception â€” older builds left exactly that
  /// behind after a permanent delete, so repair it before making the name
  /// available again.
  String _newNotebookPath(String title) {
    final folder = Directory(p.join(workspaceDir.path, '$title.onotebook'));
    final file = p.join(folder.path, '$title.onote');
    if (folder.existsSync()) {
      try {
        if (folder.listSync().isEmpty) folder.deleteSync();
      } on FileSystemException {
        // The check below turns a race or a locked folder into a clear error.
      }
    }
    if (folder.existsSync() || File(file).existsSync()) {
      throw StateError(
          'A notebook folder named â€œ$titleâ€ already exists. Remove or rename it before creating this notebook.');
    }
    return file;
  }

  /// Notebook titles are names, not generated identifiers.  In particular, a
  /// notebook in the recycle bin still owns its name: creating a second
  /// "Maths" beside it makes restoring the first one needlessly ambiguous.
  ///
  /// Keep this check at the repository boundary as well as in the UI, because
  /// imports and automation create notebooks without going through a dialog.
  String _validatedNotebookTitle(String title) {
    var value = title
        .trim()
        .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), '_')
        .replaceFirst(RegExp(r'[. ]+$'), '');
    if (value.isEmpty) throw ArgumentError.value(title, 'title', 'is empty');
    if (RegExp(r'^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)',
            caseSensitive: false)
        .hasMatch(value)) {
      value = 'Notebook $value';
    }
    return value;
  }

  void _ensureNotebookTitleAvailable(String title, {String? exceptId}) {
    final key = title.trim().toLowerCase();
    final exists = [...notebooks, ...trashedNotebooks].any(
      (notebook) =>
          notebook.id != exceptId && notebook.title.trim().toLowerCase() == key,
    );
    if (exists) {
      throw StateError('A notebook named â€œ$titleâ€ already exists.');
    }
  }

  Future<void> renameNotebook(String id, String title) async {
    final ref = notebooks.firstWhere((n) => n.id == id);
    title = _validatedNotebookTitle(title);
    _ensureNotebookTitleAvailable(title, exceptId: id);
    _renameNotebookFiles(ref, title, structureFlat: true);
    ref.title = title;
    _writeNotebookIdentity(_db(id), id, title);
    await _saveNow();
  }

  void _renameNotebookFiles(NotebookRef ref, String title,
      {bool structureFlat = false}) {
    if (!File(ref.file).existsSync()) {
      throw StateError('The notebook file for “${ref.title}” is missing.');
    }
    final structured =
        p.extension(p.dirname(ref.file)).toLowerCase() == '.onotebook';
    final root =
        structured ? p.dirname(p.dirname(ref.file)) : p.dirname(ref.file);
    final destination = structured || structureFlat
        ? p.join(root, '$title.onotebook', '$title.onote')
        : p.join(root, '$title.onote');
    if (p.normalize(destination) != p.normalize(ref.file)) {
      if ((File(destination).existsSync() &&
              !p.equals(destination, ref.file)) ||
          ((structured || structureFlat) &&
              !p.equals(p.dirname(destination), p.dirname(ref.file)) &&
              Directory(p.dirname(destination)).existsSync())) {
        throw StateError('A notebook named “$title” already exists.');
      }
      // SQLite can keep the main database open on Windows. Close the cached
      // handle after the caller has flushed edits, then move its companion
      // files and local media as one notebook identity.
      closeNotebook(ref.id);
      if (structured) {
        // Moving only the folder left its database with the old name inside
        // it. The registry then pointed at a non-existent new-name `.onote`
        // file; opening the renamed notebook could appear to lose its pages.
        // Move the folder *and* every SQLite companion to the new basename.
        final oldFolder = p.dirname(ref.file);
        final newFolder = p.dirname(destination);
        final oldNameInNewFolder = p.join(newFolder, p.basename(ref.file));
        if (p.normalize(oldFolder) != p.normalize(newFolder)) {
          Directory(oldFolder).renameSync(newFolder);
        }
        try {
          _renameIfPresent(oldNameInNewFolder, destination);
          _renameIfPresent('$oldNameInNewFolder-wal', '$destination-wal');
          _renameIfPresent('$oldNameInNewFolder-shm', '$destination-shm');
        } catch (_) {
          // A later scan can finish a partial inner rename. Never reopen the
          // missing old path and seed an empty notebook over the real data.
          ref.file =
              File(destination).existsSync() ? destination : oldNameInNewFolder;
          rethrow;
        }
        final legacy = _legacyAssetRoots[ref.id];
        if (legacy != null && p.equals(legacy, oldFolder)) {
          _rememberLegacyAssetFolder(ref, newFolder);
        }
      } else {
        if (structureFlat) Directory(p.dirname(destination)).createSync();
        _renameIfPresent(ref.file, destination);
        _renameIfPresent('${ref.file}-wal', '$destination-wal');
        _renameIfPresent('${ref.file}-shm', '$destination-shm');
        final oldMedia = MediaStore.dirFor(ref);
        final moved = NotebookRef(id: ref.id, file: destination, title: title);
        final newMedia = MediaStore.dirFor(moved);
        if (oldMedia.existsSync()) oldMedia.renameSync(newMedia.path);
        if (structureFlat) {
          final legacyRoot = ref.legacyAssetRoot ??
              '${p.withoutExtension(ref.file)}.onotebook';
          for (final child in ['blobs', 'media']) {
            final source = Directory(p.join(legacyRoot, child));
            final target = Directory(p.join(p.dirname(destination), child));
            if (source.existsSync() &&
                !target.existsSync() &&
                !p.equals(source.path, target.path)) {
              source.renameSync(target.path);
            }
          }
          _rememberLegacyAssetFolder(ref, p.dirname(destination));
        }
      }
      ref.file = destination;
    }
  }

  static void _renameIfPresent(String source, String destination) {
    if (p.normalize(source) == p.normalize(destination)) return;
    final file = File(source);
    if (file.existsSync()) file.renameSync(destination);
  }

  ({int sections, int pages}) notebookCounts(String id) {
    final rows = _db(id).select(
        "SELECT kind, COUNT(*) AS n FROM nodes WHERE deleted_at IS NULL GROUP BY kind");
    var sections = 0;
    var pages = 0;
    for (final row in rows) {
      if (row['kind'] == 'section') sections = (row['n'] as num).toInt();
      if (row['kind'] == 'page') pages = (row['n'] as num).toInt();
    }
    return (sections: sections, pages: pages);
  }

  /// Bytes a notebook takes on disk, and how many of them are pictures and
  /// files: every blob except handwriting, plus loose media files an older
  /// build kept beside the container.
  ({int total, int media}) notebookStorage(String id) {
    final ref = notebooks.firstWhere((n) => n.id == id);
    var total = 0, media = 0;
    final container = p.basename(ref.file);
    final files = _isStructuredNotebook(ref)
        ? Directory(p.dirname(ref.file))
            .listSync(recursive: true)
            .whereType<File>()
        : [File(ref.file), File('${ref.file}-wal')]
            .where((f) => f.existsSync());
    for (final f in files) {
      final size = f.lengthSync();
      total += size;
      if (!p.basename(f.path).startsWith(container)) media += size;
    }
    media += (_db(id).select(
            'SELECT COALESCE(SUM(size), 0) AS n FROM blobs WHERE mime != ?',
            [inkMimeType]).first['n'] as num)
        .toInt();
    return (total: total, media: media > total ? total : media);
  }

  Directory get recycleBinDir =>
      Directory(p.join(workspaceDir.path, recycleBinDirectoryName));

  bool _isInRecycleBin(String file) =>
      p.isWithin(recycleBinDir.path, p.normalize(p.absolute(file)));

  bool _isStructuredNotebook(NotebookRef ref) =>
      p.extension(p.dirname(ref.file)).toLowerCase() == '.onotebook';

  String _recyclePathFor(NotebookRef ref) {
    final filename = p.basename(ref.file);
    if (_isStructuredNotebook(ref)) {
      return p.join(
          recycleBinDir.path, p.basename(p.dirname(ref.file)), filename);
    }
    return p.join(recycleBinDir.path, filename);
  }

  String _restoredPathFor(NotebookRef ref) {
    final filename = p.basename(ref.file);
    if (_isStructuredNotebook(ref)) {
      return p.join(
          workspaceDir.path, p.basename(p.dirname(ref.file)), filename);
    }
    return p.join(workspaceDir.path, filename);
  }

  void _moveNotebook(NotebookRef ref, String destination) {
    final source = File(ref.file);
    if (!source.existsSync()) {
      throw StateError('The notebook file for “${ref.title}” is missing.');
    }
    final sourceFolder = source.parent;
    final destinationFile = File(destination);
    final destinationFolder = destinationFile.parent;
    if (destinationFile.existsSync() ||
        (_isStructuredNotebook(ref) && destinationFolder.existsSync())) {
      throw StateError('A notebook named “${ref.title}” already exists there.');
    }
    if (_isStructuredNotebook(ref)) {
      destinationFolder.parent.createSync(recursive: true);
      sourceFolder.renameSync(destinationFolder.path);
      return;
    }
    destinationFolder.createSync(recursive: true);
    source.renameSync(destination);
    _renameIfPresent('${ref.file}-wal', '$destination-wal');
    _renameIfPresent('${ref.file}-shm', '$destination-shm');
    final oldMedia = MediaStore.dirFor(ref);
    final moved = NotebookRef(id: ref.id, file: destination, title: ref.title);
    final newMedia = MediaStore.dirFor(moved);
    if (oldMedia.existsSync()) oldMedia.renameSync(newMedia.path);
  }

  /// Move a notebook's complete folder into the physical recycle-bin folder.
  /// Its file path changes together with the registry entry, so a restart still
  /// knows exactly where to restore it from.
  Future<void> trashNotebook(String id, {int? deletedAt}) async {
    final i = notebooks.indexWhere((n) => n.id == id);
    if (i < 0) return;
    final ref = notebooks[i];
    _open.remove(id)?.dispose();
    _decodedPages.remove(id);
    final destination = _recyclePathFor(ref);
    _moveNotebook(ref, destination);
    ref.file = destination;
    ref.deletedAt = deletedAt ?? nowMs();
    notebooks.removeAt(i);
    trashedNotebooks.add(ref);
    await _saveNow();
  }

  /// Return a notebook from the physical recycle-bin folder to the workspace.
  /// A live notebook or folder at the destination is never overwritten.
  Future<void> restoreNotebook(String id) async {
    final i = trashedNotebooks.indexWhere((n) => n.id == id);
    if (i < 0) return;
    final ref = trashedNotebooks[i];
    if (notebooks.any((n) =>
        n.title.trim().toLowerCase() == ref.title.trim().toLowerCase())) {
      throw StateError(
          '“${ref.title}” cannot be restored because a notebook with that name already exists.');
    }
    final destination = _restoredPathFor(ref);
    _moveNotebook(ref, destination);
    ref.file = destination;
    ref.deletedAt = null;
    trashedNotebooks.removeAt(i);
    notebooks.add(ref);
    await _saveNow();
  }

  /// Permanently delete a trashed notebook and its local media.
  Future<void> purgeNotebook(String id) async {
    final i = trashedNotebooks.indexWhere((n) => n.id == id);
    if (i < 0) return;
    final ref = trashedNotebooks[i];
    _open.remove(id)?.dispose();
    _decodedPages.remove(id);
    final folder = Directory(p.dirname(ref.file));
    final structured = p.extension(folder.path).toLowerCase() == '.onotebook';
    if (structured) {
      // A structured notebook owns this whole directory: its container,
      // SQLite's `-wal`/`-shm` sidecars, media, and any interrupted temporary
      // file. Removing individual files used to strand an empty folder, which
      // forced the next notebook of the same name to become "-2".
      if (folder.existsSync()) folder.deleteSync(recursive: true);
    } else {
      _deleteContainerFiles(ref.file);
      final media = MediaStore.dirFor(ref);
      if (media.existsSync()) media.deleteSync(recursive: true);
    }
    // Do not remove the recycle-bin entry until the filesystem deletion has
    // actually succeeded. A locked file can then be retried instead of being
    // silently orphaned outside an otherwise empty bin.
    trashedNotebooks.removeAt(i);
    await _saveNow();
  }

  /// A container and the two files SQLite keeps beside it.
  ///
  /// Deleting the `.onote` alone strands its `-wal` and `-shm`, and they are
  /// not small: the real workspace held a 32 KB `-shm` and a 4.1 MB `-wal` for
  /// a notebook that no longer existed, and `findOrphanFiles` had to grow a
  /// case for them because nothing ever cleaned them up at the source. The
  /// `-wal` is the worse of the two — it holds committed pages that never made
  /// it into the main file, so a stranded one is real content in a file
  /// nothing will ever open again.
  static void _deleteContainerFiles(String container) {
    for (final path in [container, '$container-wal', '$container-shm']) {
      final file = File(path);
      if (file.existsSync()) file.deleteSync();
    }
  }

  /// Remove a live notebook and its files outright, bypassing the recycle bin.
  ///
  /// For a notebook that was never the user's — the half-built target of a
  /// cancelled or crashed import. The recycle-bin route is wrong for it twice
  /// over: it would offer to restore half a notebook, and `deleteNotebook`
  /// refuses the *last* notebook (there is always somewhere to be), so on a
  /// workspace with nothing else in it a cancelled import was silently kept.
  Future<void> discardNotebook(String id) async {
    final i = notebooks.indexWhere((n) => n.id == id);
    if (i < 0) return;
    trashedNotebooks.add(notebooks.removeAt(i));
    await purgeNotebook(id);
  }

  // ── Recycle-bin retention (ORG-7): auto-purge after N days ──────────────

  /// Deleted notebooks and nodes are permanently removed this long after they
  /// were trashed, so the recycle bin doesn't grow without bound.
  static const int recycleRetentionDays = 30;

  int _retentionCutoff(int retentionDays) =>
      nowMs() - Duration(days: retentionDays.clamp(1, 3650)).inMilliseconds;

  /// Purge trashed notebooks past their retention window. Returns how many.
  Future<int> purgeExpiredNotebooks(
      {int retentionDays = recycleRetentionDays}) async {
    final cutoff = _retentionCutoff(retentionDays);
    final expired = trashedNotebooks
        .where((n) => (n.deletedAt ?? 0) < cutoff)
        .map((n) => n.id)
        .toList();
    for (final id in expired) {
      await purgeNotebook(id);
    }
    return expired.length;
  }

  /// Purge soft-deleted nodes in [notebookId] past their retention window.
  void purgeExpiredNodes(String notebookId,
      {int retentionDays = recycleRetentionDays}) {
    final db = _db(notebookId);
    db.execute(
        'DELETE FROM nodes WHERE deleted_at IS NOT NULL AND deleted_at < ?',
        [_retentionCutoff(retentionDays)]);
    // **There is no `page_versions` sweep here any more** (plan decision 1).
    // This used to be the other half of the hole [NotebookWriter.purgeNode]
    // closed — the table declared no foreign key onto `nodes`, so an expired
    // page's snapshots outlived it for good, measured at 1,002,020 leaked bytes
    // for one expired page of average size. `block_authors` declares the
    // `ON DELETE CASCADE` the old table never did and `recent_deletions`' cap of
    // ten is its own prune, so the leak is designed out rather than swept up.
    //
    // …and the same for the copy of the page that lives in memory. This method
    // evicted nothing at all, which is the same hole [purgeNode] had for its
    // subtree, only wider: it names no ids, so a page whose retention ran out
    // stayed in `_decodedPages` in full. Measured: read a page, trash it,
    // backdate it past the window, run this — `readPageShared` still returned
    // its blocks while `readPage` returned nothing. Nobody has to press
    // anything for that; this runs by itself at startup.
    //
    // The orphan predicate again rather than a list of ids, for the reason
    // above: the DELETE takes whole subtrees through the cascade and never
    // names what it took. Safe as an eviction rule because `page_mirror.page_id`
    // is `REFERENCES nodes(id)` with `foreign_keys=ON` — a cached page with no
    // `nodes` row has no stored JSON either, so the only thing it can be
    // holding is a dead page or the empty one [readPage] returns for a missing
    // row, and both are re-read for free.
    final cached = _decodedPages[notebookId];
    if (cached == null || cached.isEmpty) return;
    final live = {
      for (final r in db.select('SELECT id FROM nodes')) r['id'] as String
    };
    cached.removeWhere((id, _) => !live.contains(id));
  }

  // ── Tree nodes ─────────────────────────────────────────────────────────

  List<TreeNode> loadNodes(String notebookId) =>
      _writer(notebookId).loadNodes();

  /// Parent first for insertion, including recycled descendants: deleting
  /// their parent in the source would otherwise cascade through them too.
  List<TreeNode> moveTree(String notebookId, String rootId) {
    final all = _writer(notebookId).loadNodes(includeDeleted: true);
    final children = <String?, List<TreeNode>>{};
    for (final n in all) {
      (children[n.parentId] ??= []).add(n);
    }
    final branch = [all.firstWhere((n) => n.id == rootId)];
    final seen = <String>{};
    for (var i = 0; i < branch.length; i++) {
      final id = branch[i].id;
      if (!seen.add(id)) throw StateError('Circular notebook hierarchy.');
      branch.addAll(children[id] ?? const []);
    }
    return branch;
  }

  /// Commit the complete destination before removing anything from the source.
  /// A failed copy leaves the source intact; media in the source stays available
  /// to backups and other pages that share it.
  Future<void> moveNodesToNotebook(
      String sourceId, String destinationId, List<TreeNode> moving,
      {required List<TreeNode> original,
      required bool Function() canCommit,
      required Map<String, Object?> sourceProtections,
      required Map<String, Object?> protections}) async {
    if (sourceId == destinationId || moving.isEmpty) {
      throw ArgumentError('Choose another notebook.');
    }
    final source = _db(sourceId), destination = _db(destinationId);
    final sourceRef = notebooks.firstWhere((n) => n.id == sourceId);
    final destinationRef = notebooks.firstWhere((n) => n.id == destinationId);
    // Undo must not overwrite a new item, revive a deleted root or cascade
    // through a child that was added after the original move.
    final ids = moving.map((n) => n.id).toSet();
    void validate() {
      final parent = moving.first.parentId;
      if (parent != null &&
          destination.select(
              'SELECT id FROM nodes WHERE id=? AND deleted_at IS NULL',
              [parent]).isEmpty) {
        throw StateError('The destination no longer exists.');
      }
      for (final node in original) {
        if (destination
            .select('SELECT id FROM nodes WHERE id=?', [node.id]).isNotEmpty) {
          throw StateError(
              'This item already exists in the destination notebook.');
        }
        final row = source
            .select('SELECT * FROM nodes WHERE id=?', [node.id]).firstOrNull;
        if (row == null ||
            (node.id == original.first.id && row['deleted_at'] != null) ||
            row['parent_id'] != node.parentId ||
            row['level'] != node.level ||
            row['position'] != node.position ||
            row['title'] != node.title ||
            row['color'] != node.color ||
            getSetting('protect:$sourceId:${node.id}') !=
                sourceProtections[node.id] ||
            source.select('SELECT id FROM nodes WHERE parent_id=?',
                [node.id]).any((child) => !ids.contains(child['id']))) {
          throw StateError('The moved items have changed.');
        }
      }
    }

    validate();
    final mirrors = <String, Map<String, Object?>>{};
    final hashes = <String>{};
    final mediaNames = <String>{};
    void findMedia(dynamic value) {
      if (value is Map) {
        if (value['media'] case final String name) mediaNames.add(name);
        for (final entry in value.values) {
          findMedia(entry);
        }
      } else if (value is List) {
        for (final entry in value) {
          findMedia(entry);
        }
      }
    }

    for (final node in moving.where((n) => n.kind == NodeKind.page)) {
      final row = source.select(
          'SELECT * FROM page_mirror WHERE page_id=?', [node.id]).firstOrNull;
      if (row == null) continue;
      mirrors[node.id] = Map.of(row);
      final json = row['json'] as String;
      hashes.addAll(RegExp(r'[0-9a-fA-F]{64}')
          .allMatches(json)
          .map((m) => m[0]!.toLowerCase()));
      findMedia(jsonDecode(json));
      hashes.addAll(source.select('SELECT hash FROM blob_refs WHERE page_id=?',
          [node.id]).map((r) => r['hash'] as String));
    }
    final renamedMedia = <String, String>{};
    for (final name in mediaNames) {
      final file = MediaStore.resolve(sourceRef, name);
      if (file == null) throw StateError('Media file is missing: $name');
      renamedMedia[name] = await MediaStore.add(destinationRef, file);
    }
    dynamic rewriteMedia(dynamic value) {
      if (value is Map) {
        return {
          for (final entry in value.entries)
            entry.key:
                entry.key == 'media' && renamedMedia.containsKey(entry.value)
                    ? renamedMedia[entry.value]
                    : rewriteMedia(entry.value)
        };
      }
      if (value is List) return value.map(rewriteMedia).toList();
      return value;
    }

    void copyRows(String table, String column, String id) {
      for (final row
          in source.select('SELECT * FROM $table WHERE $column=?', [id])) {
        final columns = row.keys.toList();
        destination.execute(
            'INSERT INTO $table (${columns.join(',')}) VALUES (${columns.map((_) => '?').join(',')})',
            [for (final column in columns) row[column]]);
      }
    }

    // Passcodes must be durable before the destination can become visible.
    final previous = <String, Object?>{};
    for (final node in moving) {
      final key = 'protect:$destinationId:${node.id}';
      if (getSetting(key) != protections[node.id]) {
        previous[key] = getSetting(key);
        setSetting(key, protections[node.id]);
      }
    }
    try {
      await flushWorkspace();
      if (!canCommit()) {
        throw StateError('The notebook changed during the move. Try again.');
      }
      validate();
      for (final node in moving.where((n) => n.kind == NodeKind.page)) {
        final current = source.select(
            'SELECT mirror_rev FROM page_mirror WHERE page_id=?',
            [node.id]).firstOrNull;
        if (current?['mirror_rev'] != mirrors[node.id]?['mirror_rev']) {
          throw StateError('The page changed while it was being moved.');
        }
      }
      runInTransaction(destinationId, () {
        for (final hash in hashes) {
          final bytes = getBlob(sourceId, hash);
          // Hash-like text need not be an asset reference.
          if (bytes == null) {
            final referenced = moving.any((n) => source.select(
                'SELECT hash FROM blob_refs WHERE page_id=? AND hash=?',
                [n.id, hash]).isNotEmpty);
            if (referenced) throw StateError('An attachment is missing: $hash');
            continue;
          }
          final mime = source.select('SELECT mime FROM blobs WHERE hash=?',
              [hash]).firstOrNull?['mime'] as String?;
          putBlob(destinationId, bytes, mime ?? 'application/octet-stream');
        }
        for (final node in moving) {
          upsertNode(destinationId, node);
          final deletedAt = source.select(
              'SELECT deleted_at FROM nodes WHERE id=?',
              [node.id]).firstOrNull?['deleted_at'];
          if (deletedAt != null) {
            destination.execute('UPDATE nodes SET deleted_at=? WHERE id=?',
                [deletedAt, node.id]);
          }
          final mirror = mirrors[node.id];
          if (mirror != null) {
            final json = renamedMedia.isEmpty
                ? mirror['json']
                : jsonEncode(
                    rewriteMedia(jsonDecode(mirror['json'] as String)));
            destination.execute(
                'INSERT INTO page_mirror(page_id,json,mirror_rev,updated_at) VALUES(?,?,?,?)',
                [node.id, json, mirror['mirror_rev'], mirror['updated_at']]);
            copyRows('blob_refs', 'page_id', node.id);
            copyRows('refs', 'src_page_id', node.id);
          }
        }
      });
    } catch (_) {
      previous.forEach(setSetting);
      if (previous.isNotEmpty) await flushWorkspace();
      rethrow;
    }
    runInTransaction(sourceId, () {
      for (final node in moving.reversed) {
        source.execute('DELETE FROM refs WHERE src_page_id=?', [node.id]);
        source.execute('DELETE FROM nodes WHERE id=?', [node.id]);
      }
    });
    _decodedPages[sourceId]?.clear();
    _decodedPages[destinationId]?.clear();
    for (final node in moving) {
      final key = 'protect:$sourceId:${node.id}';
      if (getSetting(key) != null) setSetting(key, null);
    }
  }

  TreeNode upsertNode(String notebookId, TreeNode n) =>
      _writer(notebookId).upsertNode(n);

  List<String> _descendants(CommonDatabase db, String id) {
    final out = <String>[id];
    final queue = [id];
    while (queue.isNotEmpty) {
      final cur = queue.removeLast();
      for (final r
          in db.select('SELECT id FROM nodes WHERE parent_id=?', [cur])) {
        final cid = r['id'] as String;
        out.add(cid);
        queue.add(cid);
      }
    }
    return out;
  }

  /// Soft-delete a node and everything under it (ORG-7 recycle bin).
  ///
  /// [at] makes bulk operations use one timestamp for every descendant.
  void softDeleteNode(String notebookId, String nodeId, {int? at}) {
    final db = _db(notebookId);
    final ts = at ?? nowMs();
    for (final id in _descendants(db, nodeId)) {
      db.execute(
          'UPDATE nodes SET deleted_at=? WHERE id=? AND deleted_at IS NULL',
          [ts, id]);
    }
  }

  /// Restore a node, its descendants, and its ancestors (so it reattaches).
  void restoreNode(String notebookId, String nodeId) {
    final db = _db(notebookId);
    for (final id in _descendants(db, nodeId)) {
      db.execute('UPDATE nodes SET deleted_at=NULL WHERE id=?', [id]);
    }
    var parent = db.select('SELECT parent_id FROM nodes WHERE id=?',
        [nodeId]).firstOrNull?['parent_id'] as String?;
    while (parent != null) {
      db.execute('UPDATE nodes SET deleted_at=NULL WHERE id=?', [parent]);
      parent = db.select('SELECT parent_id FROM nodes WHERE id=?',
          [parent]).firstOrNull?['parent_id'] as String?;
    }
  }

  /// Permanently delete a node and its subtree. The FK cascade clears
  /// `page_mirror`, `blob_refs` and `block_authors`; [NotebookWriter.purgeNode]
  /// is still the funnel rather than here because the import writer calls it
  /// directly, from its own isolate.
  void purgeNode(String notebookId, String nodeId) {
    // A purged page must not survive in the decoded cache: a page recreated
    // later under the same id would otherwise read as its dead predecessor.
    //
    // **Every id the purge took, not just the one we named.** `nodes.parent_id`
    // is `REFERENCES nodes(id) ON DELETE CASCADE`, so purging a SECTION deletes
    // its pages' rows without those page ids passing through here — and the
    // recycle bin purges sections, which is the common case rather than the
    // rare one. Evicting only [nodeId] left every page inside it cached:
    // measured, purging a section and then asking `readPageShared` for a page
    // that had been inside it returned that page's pre-purge blocks, while
    // `readPage` — the same page, straight from SQLite — correctly returned
    // nothing. Recreating the id later would then surface stale content. The
    // writer returns the complete subtree so there is only one traversal.
    final purged = _writer(notebookId).purgeNode(nodeId);
    final cached = _decodedPages[notebookId];
    if (cached == null) return;
    for (final id in purged) {
      cached.remove(id);
    }
  }

  List<({String id, String kind, String title, int deletedAt})>
      loadDeletedNodes(String notebookId) {
    final rows =
        _db(notebookId).select('SELECT id,kind,title,deleted_at FROM nodes '
            'WHERE deleted_at IS NOT NULL ORDER BY deleted_at DESC');
    return [
      for (final r in rows)
        (
          id: r['id'] as String,
          kind: r['kind'] as String,
          title: r['title'] as String,
          deletedAt: r['deleted_at'] as int,
        )
    ];
  }

  /// Distinct pages that link to [pageId] (backlinks, TEXT-8).
  List<String> backlinkPageIds(String notebookId, String pageId) {
    final rows = _db(notebookId).select(
        'SELECT DISTINCT src_page_id FROM refs '
        'WHERE dst_page_id=? AND src_page_id<>?',
        [pageId, pageId]);
    return [for (final r in rows) r['src_page_id'] as String];
  }

  // ── Page content (mirror-write mode, spec §4) ──────────────────────────

  /// How many times a page has been read and decoded out of SQLite — cache
  /// misses, in effect, since [readPageShared] only lands here when it has
  /// nothing cached. For tests that assert caching by COUNT: the wall-clock
  /// versions measured how busy the CI runner was, not whether the cache
  /// worked, and failed on loaded macOS/Linux runners while the cache was
  /// doing its job perfectly.
  static int debugPageDecodes = 0;

  PageData readPage(String notebookId, String pageId) {
    debugPageDecodes++;
    final rows = _db(notebookId)
        .select('SELECT json FROM page_mirror WHERE page_id=?', [pageId]);
    if (rows.isEmpty) return PageData([], PageProps());
    final data = _decodePage(rows.first['json'] as String);
    // **Ink comes back out of its blob here.** Every consumer above this line —
    // the painter, the eraser, lasso, drag, resize, the three exporters —
    // keeps seeing the stroke list it has always seen. Only what is written to
    // disk changed, which is where the 63 MB was.
    //
    // A page with no ink pays nothing: `workingAll` returns the same list
    // object when it changed nothing.
    final blocks =
        InkStorage.workingAll(data.blocks, (h) => getBlob(notebookId, h));
    if (kIsWeb) {
      // Handwriting whose file has not arrived: draw the page without it
      // instead of failing the whole page. Safe only because the browser
      // view never saves; the apps keep the reference untouched.
      for (final b in blocks) {
        if (b.type == BlockType.ink && b.content[kStrokesKey] == null) {
          b.content[kStrokesKey] = <dynamic>[];
        }
      }
    }
    return PageData(blocks, data.props);
  }

  static PageData _decodePage(String json) {
    final j = jsonDecode(json) as Map<String, dynamic>;
    return PageData(
      [
        for (final b in (j['blocks'] as List? ?? const []))
          Block.fromJson((b as Map).cast<String, dynamic>())
      ],
      PageProps.fromJson((j['page'] as Map?)?.cast<String, dynamic>()),
    );
  }

  // ── Read-only page access for the summary surfaces ────────────────────
  //
  // The tags rollup, the planner's agenda and the flashcard deck all derive
  // from "every tagged line in the notebook". Deriving that by decoding every
  // page's JSON on the UI thread is what made opening the study tab on a big
  // imported notebook a multi-second freeze — reported directly: "opening the
  // tab is very slow… there has to be a more efficient way".
  //
  // Two layers fix it without introducing a maintained index that could
  // drift (the reasoning at `allTags` still holds — one source of truth):
  //
  //  1. **A SQL prefilter.** Tags live in block content as a `"tags"` key, so
  //     `json LIKE '%"tags":%'` finds every page that could possibly matter —
  //     inside SQLite, in C, without decoding anything. False positives (a
  //     page whose *text* contains the literal string) merely get decoded and
  //     contribute nothing; false negatives are impossible because
  //     `NoteTag.writeInto` writes exactly that key. Most pages carry no tags,
  //     so this alone cuts the work by an order of magnitude.
  //  2. **A decoded-page cache**, invalidated per page on write. `docRevision`
  //     bumps on ANY page save, so the callers' own memos rebuild from scratch
  //     after every keystroke-debounce — with this cache a rebuild re-decodes
  //     only the pages that actually changed.

  final Map<String, Map<String, PageData>> _decodedPages = {};
  static const _decodedPagesMax = 600;

  /// [readPage], through the cache. **The result is shared and must be
  /// treated as read-only** — mutating a block from it would corrupt what
  /// every later caller sees. Editors go through [readPage], which hands out
  /// fresh objects.
  /// How many times a caller has asked for a page through the shared cache.
  ///
  /// Distinct from [debugPageDecodes], and the distinction is the whole point.
  /// That one counts cache MISSES at this layer, so it answers "did we hit
  /// SQLite?" — which a small fixture never does twice however broken the
  /// callers are. This one counts the ASK, which is what the per-keystroke
  /// caches upstream (deck counts, the tag rollup, the planner agenda) exist to
  /// avoid making at all: each of them walks every page in the notebook, and a
  /// cache that stopped holding would show up here as hundreds of reads and in
  /// `debugPageDecodes` as zero.
  ///
  /// Found by writing the assertion the other way round first: a test that
  /// required the decode counter to MOVE when a deck was invalidated failed,
  /// which is what exposed the zero it was pairing with as vacuous.
  static int debugSharedPageReads = 0;

  PageData readPageShared(String notebookId, String pageId) {
    debugSharedPageReads++;
    final perNb = _decodedPages.putIfAbsent(notebookId, () => {});
    final hit = perNb[pageId];
    if (hit != null) return hit;
    if (perNb.length >= _decodedPagesMax) perNb.clear();
    return perNb[pageId] = readPage(notebookId, pageId);
  }

  /// Ids of pages whose stored JSON can contain tags, cheaply.
  List<String> pageIdsWithTags(String notebookId) => [
        for (final r in _db(notebookId).select(
            'SELECT page_id FROM page_mirror WHERE json LIKE ?',
            const ['%"tags":%']))
          r['page_id'] as String
      ];

  /// Every block id in [notebookId], from the raw JSON, without decoding it.
  ///
  /// `jsonEncode` writes a block's identity as exactly `"id":"<uuid>"`, so a
  /// string scan recovers all of them at a fraction of the cost of
  /// materialising every page. It can also pick up a lookalike from note
  /// *text* — accepted, because the one consumer (card-state pruning) treats
  /// membership as "do not prune", where an extra id is harmless and a missing
  /// one destroys review history.
  Set<String> allBlockIds(String notebookId) {
    final out = <String>{};
    for (final r in _db(notebookId).select('SELECT json FROM page_mirror')) {
      for (final m in _blockIdRe.allMatches(r['json'] as String)) {
        out.add(m.group(1)!);
      }
    }
    return out;
  }

  static final _blockIdRe = RegExp(r'"id":"([0-9a-f-]{36})"');

  /// Every scrap of page content this container holds, as raw JSON text.
  ///
  /// For the video sweep, which has to answer "does anything anywhere still
  /// name this file?" and where a missed reference deletes a lecture. Three
  /// deliberate choices, each of which is a way the obvious query would be
  /// wrong:
  ///
  ///  * **No `deleted_at` filter.** A page in the recycle bin keeps its
  ///    `page_mirror` row untouched — only `nodes.deleted_at` is stamped — and
  ///    it can be restored for thirty days. The usual
  ///    `WHERE deleted_at IS NULL` would hide precisely the pages whose videos
  ///    look unused, which is the deleted-page-comes-back-empty shape.
  ///  * **No `page_versions` any more, and that is a reduction in pinning
  ///    rather than a hole.** This used to yield up to thirty autosnapshots per
  ///    page as well, so a video removed from a page this morning was still
  ///    named by every snapshot taken before that — for ever, on a single-device
  ///    notebook, because a snapshot is only evicted when thirty newer ones of
  ///    the *same* page exist. Plan decision 1 dropped the table and put
  ///    `recent_deletions`' ten-deep list in its place as an explicit, bounded
  ///    garbage-collection root: [MediaGc] reads its `pins` column, so a video
  ///    in the last ten notable deletions is still safe and one that has fallen
  ///    off the end becomes reclaimable after `kVideoReclaimMinimumAge` — which
  ///    is what that constant was written to be.
  ///  * **Raw text, not decoded pages.** Decoding asks the schema's question;
  ///    the sweep needs the bytes' question. It is also what keeps this from
  ///    materialising a notebook's worth of `Block` objects to look for one
  ///    string.
  ///
  /// Lazy: the caller stops as soon as every candidate has been accounted for.
  Iterable<String> everyStoredPageText(String notebookId) sync* {
    final db = _db(notebookId);
    for (final r in db.select('SELECT json FROM page_mirror')) {
      yield r['json'] as String;
    }
  }

  /// Run [fn] in ONE transaction on [notebookId]'s database. [writePage] uses
  /// savepoints so it nests; imports batch hundreds of page writes into a
  /// single commit instead of paying per-page transaction overhead.
  T runInTransaction<T>(String notebookId, T Function() fn) =>
      _writer(notebookId).runInTransaction(fn);

  void writePage(
      String notebookId, String pageId, List<Block> blocks, PageProps props) {
    // The write is the single funnel every page change goes through — saves,
    // imports and restores — so evicting here is what makes the
    // shared decoded-page cache above trustworthy.
    _decodedPages[notebookId]?.remove(pageId);
    _writer(notebookId).writePage(pageId, blocks, props);
  }

  // ── Sync access (lib/sync/) ────────────────────────────────────────────
  //
  // Raw rows in and out, so a synced page or node lands exactly as the other
  // device stored it instead of being re-stamped with this device's clock.

  /// Called (synchronously, from SQLite's update hook) after any local write,
  /// and after workspace-registry saves. Must only schedule work.
  void Function()? onLocalWrite;

  /// While true, writes do not trigger [onLocalWrite] (sync applying changes).
  bool muteLocalWrites = false;

  CommonDatabase _track(CommonDatabase db) {
    db.updatesSync.listen((_) {
      if (!muteLocalWrites) onLocalWrite?.call();
    });
    return db;
  }

  static const _nodeColumns = 'id,kind,parent_id,title,position,color,level,'
      'created_at,updated_at,deleted_at';

  List<Map<String, dynamic>> syncNodeRows(String notebookId) => [
        for (final r
            in _db(notebookId).select('SELECT $_nodeColumns FROM nodes'))
          {for (final c in r.keys) c: r[c]}
      ];

  Map<String, dynamic>? syncNodeRow(String notebookId, String nodeId) {
    final r = _db(notebookId).select(
        'SELECT $_nodeColumns FROM nodes WHERE id=?', [nodeId]).firstOrNull;
    return r == null ? null : {for (final c in r.keys) c: r[c]};
  }

  int? syncPageRev(String notebookId, String pageId) => _db(notebookId)
      .select('SELECT mirror_rev FROM page_mirror WHERE page_id=?', [pageId])
      .firstOrNull?['mirror_rev'] as int?;

  /// pageId -> mirror_rev, to find changed pages without reading them.
  Map<String, int> syncPageRevs(String notebookId) => {
        for (final r in _db(notebookId)
            .select('SELECT page_id,mirror_rev FROM page_mirror'))
          r['page_id'] as String: r['mirror_rev'] as int
      };

  String? syncPageJson(String notebookId, String pageId) =>
      _db(notebookId).select('SELECT json FROM page_mirror WHERE page_id=?',
          [pageId]).firstOrNull?['json'] as String?;

  void applySyncedNode(String notebookId, Map<String, dynamic> row) {
    _db(notebookId).execute(
        'INSERT INTO nodes(id,kind,parent_id,title,position,color,level,'
        'created_at,updated_at,deleted_at) VALUES(?,?,?,?,?,?,?,?,?,?) '
        'ON CONFLICT(id) DO UPDATE SET parent_id=excluded.parent_id,'
        'title=excluded.title,position=excluded.position,color=excluded.color,'
        'level=excluded.level,updated_at=excluded.updated_at,'
        'deleted_at=excluded.deleted_at',
        [
          for (final c in const [
            'id', 'kind', 'parent_id', 'title', 'position', 'color', 'level',
            'created_at', 'updated_at', 'deleted_at'
          ])
            row[c]
        ]);
  }

  /// Writes a synced page through the normal funnel so blob and link indexes
  /// stay right. Returns the JSON as stored.
  String applySyncedPage(String notebookId, String pageId, String json) {
    final data = _decodePage(json);
    writePage(notebookId, pageId, data.blocks, data.props);
    return syncPageJson(notebookId, pageId)!;
  }

  bool hasNode(String notebookId, String nodeId) => _db(notebookId)
      .select('SELECT 1 FROM nodes WHERE id=?', [nodeId]).isNotEmpty;

  Set<String> syncBlobHashes(String notebookId) => {
        for (final r in _db(notebookId).select('SELECT hash FROM blobs'))
          r['hash'] as String
      };

  Set<String> syncBlobRefs(String notebookId, Iterable<String> pageIds) {
    final db = _db(notebookId);
    return {
      for (final id in pageIds)
        for (final r
            in db.select('SELECT hash FROM blob_refs WHERE page_id=?', [id]))
          (r['hash'] as String).replaceFirst('sha256:', '').toLowerCase()
    };
  }

  String putSyncedBlob(String notebookId, Uint8List bytes) =>
      putBlob(notebookId, bytes, _mimeOf(bytes));

  /// A notebook another device created, under that device's id.
  Future<NotebookRef> createSyncedNotebook(String id, String title) async {
    title = availableNotebookTitle(_validatedNotebookTitle(title));
    final file = _newNotebookPath(title);
    await Directory(p.dirname(file)).create(recursive: true);
    final ref = NotebookRef(id: id, file: file, title: title);
    _open[id] = _track(openOnote(file, notebookId: id, title: title));
    notebooks.add(ref);
    await _saveNow();
    _notebooksChanged.changed();
    return ref;
  }

  // ── Blobs (content-addressed) ──────────────────────────────────────────

  String putBlob(String notebookId, Uint8List bytes, String mime) {
    final hash = sha256Hex(bytes);
    _db(notebookId).execute(
        'INSERT OR IGNORE INTO blobs(hash,bytes,mime,size,created_at) '
        'VALUES(?,?,?,?,?)',
        [hash, bytes, mime, bytes.length, nowMs()]);
    return hash;
  }

  Uint8List? getBlob(String notebookId, String hash) {
    final present = containerBlob(notebookId, hash);
    if (present != null) return present;

    // Older builds kept bytes beside the notebook. Looking through every one
    // at launch made a large workspace read gigabytes before drawing a single
    // frame. Recover only the one asset the open page actually asks for.
    final bare = hash.replaceFirst('sha256:', '').toLowerCase();
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(bare)) return null;
    final ref = [...notebooks, ...trashedNotebooks]
        .where((n) => n.id == notebookId)
        .firstOrNull;
    if (ref == null) return null;
    final roots = {
      if (_legacyAssetRoots[notebookId] case final legacy?) legacy,
      if (_isStructuredNotebook(ref)) p.dirname(ref.file),
      '${p.withoutExtension(ref.file)}.onotebook',
    };
    for (final root in roots) {
      final source = File(p.join(root, 'blobs', bare));
      if (!source.existsSync()) continue;
      try {
        final bytes = source.readAsBytesSync();
        if (sha256Hex(bytes) != bare) continue;
        putBlob(notebookId, bytes, _mimeOf(bytes));
        return bytes;
      } catch (_) {
        // Another portable or legacy location may still contain the bytes.
      }
    }
    return null;
  }

  Uint8List? containerBlob(String notebookId, String hash) {
    final rows = _db(notebookId).select('SELECT bytes FROM blobs WHERE hash=?',
        [hash.replaceFirst('sha256:', '')]);
    return rows.isEmpty ? null : rows.first['bytes'] as Uint8List;
  }

  /// Pages whose content contains [query], with a snippet around the first hit.
  ///
  /// Brute force over `page_mirror` by design (TEXT-7). An FTS5 index would be
  /// faster, but it is a second thing to keep correct — it must be rebuilt on
  /// every write, it can silently drift from the content, and the spec then has
  /// to describe it for third-party writers. Scanning JSON is ~10 ms for a
  /// 300-page notebook, which is well inside "instant" for a search box.
  /// Revisit when a real notebook makes it slow, not before.
  List<({String pageId, String snippet})> searchPageContent(
      String notebookId, String query,
      {int limit = 50}) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return const [];
    final out = <({String pageId, String snippet})>[];
    final rows =
        _db(notebookId).select('SELECT page_id, json FROM page_mirror');
    for (final r in rows) {
      final json = r['json'] as String;
      // Cheap reject on the raw JSON before parsing: most pages don't match,
      // and decoding every page's block tree to find that out is the expensive
      // part.
      if (!json.toLowerCase().contains(q)) continue;
      out.add((
        pageId: r['page_id'] as String,
        snippet: _snippetFrom(json, q),
      ));
      if (out.length >= limit) break;
    }
    return out;
  }

  /// A readable line of context around the first match, from the page's text
  /// blocks only — a raw-JSON substring would show field names and coordinates.
  static String _snippetFrom(String json, String lowerQuery) {
    try {
      final j = jsonDecode(json) as Map<String, dynamic>;
      for (final b in (j['blocks'] as List? ?? const [])) {
        final content = (b as Map)['content'] as Map?;
        // `sourceText` is an imported PDF slide's hidden text layer, so a
        // lecture deck is findable by its words even though the page shows a
        // picture (see export/pdf_import.dart).
        final text = content?['text'] ?? content?['sourceText'];
        if (text is! String) continue;
        final i = text.toLowerCase().indexOf(lowerQuery);
        if (i < 0) continue;
        final start = (i - 30).clamp(0, text.length);
        final end = (i + lowerQuery.length + 40).clamp(0, text.length);
        final s = text.substring(start, end).replaceAll('\n', ' ').trim();
        return '${start > 0 ? '…' : ''}$s${end < text.length ? '…' : ''}';
      }
    } catch (_) {/* fall through to no snippet */}
    return '';
  }

  /// Every blob hash with its mime and size, but **not** its bytes.
  ///
  /// Deliberately metadata-only: backup code reads blobs one at a time via
  /// [getBlob], avoiding loading a notebook's images into memory all at once.
  List<({String hash, String mime, int size})> blobIndex(String notebookId) => [
        for (final r in _db(notebookId)
            .select('SELECT hash,mime,size FROM blobs ORDER BY hash'))
          (
            hash: r['hash'] as String,
            mime: r['mime'] as String? ?? 'application/octet-stream',
            size: (r['size'] as num?)?.toInt() ?? 0,
          )
      ];

  void dispose() {
    // Stop the debounced registry writer first: a pending write firing after
    // the workspace has gone away throws an unhandled PathNotFoundException
    // (and in a test, after the temp directory is deleted).
    _writeDebounce?.cancel();
    _writePending = false;
    _disposed = true;
    for (final db in _open.values) {
      checkpointAndClose(db);
    }
    _open.clear();
  }

  bool _disposed = false;
}

class _NotebookNotifier extends ChangeNotifier {
  void changed() => notifyListeners();
}
