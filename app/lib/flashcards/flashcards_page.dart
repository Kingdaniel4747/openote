// The flashcard collection as a whole page in the content area
// ("Start" and "Sammlung"): top bar, breadcrumbs and tiles for notebooks,
// folders and card sets. Opened from the navigator's "Flashcards" button.
import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../core/ids.dart';
import '../l10n/app_strings.dart';
import '../model/models.dart';
import '../state/app_state.dart';
import '../theme/tokens.dart';
import '../ui/roomy_buttons.dart';
import '../ui/text_context_menu.dart';
import '../ui/toast.dart';
import 'flashcard_store.dart';
import 'flow_store.dart';
import 'learning.dart';
import 'study_source.dart';
import 'ui/deck_view.dart';
import 'ui/dialogs.dart';
import 'ui/flows_section.dart';
import 'ui/study_modes.dart';
import 'ui/study_settings.dart';
import 'ui/import_dialog.dart';
import 'ui/study_view.dart';
import 'ui/transfer_actions.dart';

class FlashcardsPage extends StatefulWidget {
  const FlashcardsPage({super.key, required this.app});
  final AppState app;
  @override
  State<FlashcardsPage> createState() => _FlashcardsPageState();
}

/// The round on screen: its state and where it is stored (null = not saved).
class _Active {
  _Active(this.session, this.saved);
  final StudySession session;
  final SavedSession? saved;
}

class _FlashcardsPageState extends State<FlashcardsPage> {
  AppState get app => widget.app;
  FlashcardStore get store => app.flashcards;

  /// null = top level (all notebooks).
  late String? _nb = app.flashcardsNotebookId ?? app.notebookId;
  String? _folder;
  FlashcardItem? _deck;
  bool _home = false;
  _Active? _study;

  /// Tiles ticked for "study together": id → is a folder (in tick order).
  final Map<String, bool> _selected = {};

  /// Saved rounds, read once per build.
  List<SavedSession> _rounds = const [];
  bool _searchOpen = false;
  final _search = TextEditingController();

  /// Flows, read once per build. Renewal that has come due runs here (also
  /// every 30 s while the page is open), never in the browser.
  List<StudyFlow> _flows = const [];
  Timer? _renewTimer;

  @override
  void initState() {
    super.initState();
    _renewTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (_renewDue() && mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _renewTimer?.cancel();
    _search.dispose();
    super.dispose();
  }

  bool _renewDue() {
    if (!app.flashcardsWritable) return false;
    try {
      return app.flows.renewDue() > 0;
    } catch (_) {
      return false; // a damaged flow must not break the page
    }
  }

  String get _q => _search.text.trim();

  NotebookRef? _book(String? id) =>
      app.notebooks.where((n) => n.id == id).firstOrNull;

  void _go({String? nb, String? folder, FlashcardItem? deck, bool home = false}) =>
      setState(() {
        _nb = nb;
        _folder = folder;
        _deck = deck;
        _home = home;
        _search.clear();
        _searchOpen = false;
      });

  // ── Study ─────────────────────────────────────────────────────────────

  /// Opens the saved round of [source] in [mode], or starts a new one. With
  /// [restart] a saved round is replaced.
  void _startStudy(StudySource source, StudyMode mode, {bool restart = false}) {
    try {
      _renewDue();
      final existing = !app.flashcardsWritable ? null : store.findSession(source, mode);
      if (existing != null && !restart) {
        _openSaved(existing);
        return;
      }
      final flowId = source.flowId;
      final session = flowId != null
          ? _flowSession(flowId, mode)
          : store.startSession(source, mode, app.flashcardDefaults);
      final saved =
          !app.flashcardsWritable ? null : store.saveSession(session, existing: existing);
      setState(() => _study = _Active(session, saved));
    } on StudyException catch (e) {
      ScaffoldMessenger.of(context).showToast(SnackBar(
          content: Text(e.localized((s) => tr(context, s)))));
    }
  }

  StudySession _flowSession(String flowId, StudyMode mode) {
    final flow = app.flows.get(flowId);
    if (flow == null) {
      throw const StudyException('This item no longer exists.');
    }
    return app.flows.startSession(flow, mode, app.flashcardDefaults);
  }

  void _openSaved(SavedSession saved) =>
      setState(() => _study = _Active(saved.session, saved));

  void _restartStudy(_Active a) {
    final src = StudySource.tryFromJson(a.session.source);
    if (src == null) {
      setState(() => _study = null);
      return;
    }
    _startStudy(src, a.session.mode, restart: true);
  }

  StudySource get _selection => StudySource(
      [for (final e in _selected.entries) (id: e.key, folder: e.value)]);

  void _toggle(String id, bool folder) => setState(() {
        if (_selected.remove(id) == null) _selected[id] = folder;
      });

  Future<void> _endRound(SavedSession r) async {
    final src = r.source;
    final title = src?.title ??
        tr(context, (src?.deckCount ?? 0) == 1 ? '{n} deck' : '{n} decks')
            .replaceAll('{n}', '${src?.deckCount ?? 0}');
    final ok = await showRoomyDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const AppText('End study round?'),
        content: SizedBox(
            width: 360,
            child: Text(tr(ctx,
                    'The progress for “{title}” will be removed. Your cards are kept.')
                .replaceAll('{title}', title))),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const AppText('Cancel')),
          FilledButton(
              style: FilledButton.styleFrom(
                  backgroundColor: Theme.of(ctx).colorScheme.error,
                  foregroundColor: Theme.of(ctx).colorScheme.onError),
              onPressed: () => Navigator.pop(ctx, true),
              child: const AppText('End')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    store.deleteSession(r);
    _say('Study round ended.');
    setState(() {});
  }

  void _say(String key) => ScaffoldMessenger.of(context)
      .showToast(SnackBar(content: Text(tr(context, key))));

  // ── Actions ───────────────────────────────────────────────────────────

  Future<void> _create(FlashcardKind kind) async {
    final nb = _nb ?? app.notebookId ?? app.notebooks.firstOrNull?.id;
    if (nb == null) return;
    final parent = _nb == null ? null : _folder;
    final isFolder = kind == FlashcardKind.folder;
    final made = await showNameDialog<FlashcardItem>(context,
        title: isFolder ? 'New folder' : 'New deck',
        okLabel: 'Create',
        action: (n) => isFolder
            ? store.createFolder(nb, parent, n)
            : store.createDeck(nb, parent, n));
    if (made == null || !mounted) return;
    _say(isFolder ? 'Folder created.' : 'Deck created.');
    if (isFolder) {
      setState(() {});
    } else {
      _go(nb: nb, folder: parent, deck: made);
    }
  }

  /// "Create → Import": a new deck from pasted text or a file.
  Future<void> _importNew() async {
    final destinations = importDestinations(store, app.notebooks);
    if (destinations.isEmpty) return;
    final nb = _nb ?? app.notebookId;
    final parent = _nb == null ? null : _folder;
    final initial = destinations.firstWhere(
        (d) => d.notebookId == nb && d.parentId == parent,
        orElse: () => destinations.first);
    FlashcardItem? made;
    final n = await showImportDialog(context,
        destinations: destinations,
        initialDestination: initial,
        onSave: (draft) async {
          final d = draft.destination!;
          final deck = store.createDeck(d.notebookId, d.parentId, draft.name ?? '');
          try {
            made = store.saveCards(deck, [
              for (final c in draft.cards)
                FlashCard(id: newId(), front: c.front, back: c.back)
            ]);
          } catch (_) {
            store.delete(deck);
            rethrow;
          }
          return draft.cards.length;
        });
    if (n == null || made == null || !mounted) return;
    ScaffoldMessenger.of(context).showToast(SnackBar(
        content:
            Text(tr(context, '{n} cards imported.').replaceAll('{n}', '$n'))));
    _go(nb: made!.notebookId, folder: made!.parentId, deck: made);
  }

  Future<void> _defaults() async {
    final value = await showStudySettingsDialog(context,
        // File dialogs (ZIP) do not exist in the browser view.
        actions: kIsWeb
            ? const []
            : [
                StudyDialogAction('Export collection', Icons.file_upload_outlined,
                    () => exportCollection(context, app),
                    hint: 'All folders and decks in one ZIP file.'),
                StudyDialogAction('Import ZIP', Icons.file_download_outlined,
                    () => importCollection(context, app,
                        onDone: () => setState(() {}))),
              ],
        title: 'Your study defaults',
        subtitle: 'For new decks and collections studied together.',
        saveLabel: 'Save defaults',
        initial: app.flashcardDefaults);
    if (value == null || !mounted) return;
    app.setFlashcardDefaults(value);
    _say('Your defaults were saved.');
  }

  Future<void> _menu(String action, FlashcardItem item) async {
    switch (action) {
      case 'rename':
        final r = await showNameDialog<FlashcardItem>(context,
            title: 'Rename',
            okLabel: 'Save',
            initial: item.name,
            action: (n) => store.rename(item, n));
        if (r != null) _say('Renamed.');
      case 'move':
        final r = await showMoveDialog(context, store, app.notebooks, item);
        if (r != null) _say('Moved.');
      case 'delete':
        final ok = await confirmDelete(context, item,
            deckCount: item.isFolder ? store.deckCount(item) : 0);
        if (ok) {
          store.delete(item);
          _say('Deleted.');
        }
    }
    if (mounted) setState(() {});
  }

  // ── Build ─────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final s = context.surfaces;
    final study = _study;
    if (study != null) {
      return StudyView(
        key: ObjectKey(study),
        store: store,
        session: study.session,
        saved: study.saved,
        persist: app.flashcardsWritable,
        onExit: () => setState(() => _study = null),
        onRestart: () => _restartStudy(study),
      );
    }
    _renewDue();
    _flows = app.flows.list();
    _rounds = !app.flashcardsWritable ? const [] : store.sessions();
    _selected.removeWhere((id, _) => store.findItem(id) == null);
    return RoomyButtons(
      child: ColoredBox(
        color: s.canvas,
        child: LayoutBuilder(builder: (context, c) {
          final compact = c.maxWidth < 600;
          return Column(children: [
            _bar(context, compact),
            Expanded(child: _body(context, c.maxWidth)),
            if (_selected.isNotEmpty) _selectionBar(context, compact),
          ]);
        }),
      ),
    );
  }

  Widget _bar(BuildContext context, bool compact) {
    final s = context.surfaces;
    final scheme = Theme.of(context).colorScheme;
    Widget tab(String label, IconData icon, bool active, VoidCallback onTap) =>
        InkWell(
          onTap: onTap,
          child: Container(
            padding: EdgeInsets.symmetric(
                horizontal: compact ? OnoteSpace.x5 : OnoteSpace.x7),
            decoration: BoxDecoration(
                border: Border(
                    bottom: BorderSide(
                        width: 3,
                        color: active ? scheme.primary : Colors.transparent))),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (!compact) ...[
                Icon(icon,
                    size: OnoteIcon.md,
                    color: active ? scheme.primary : s.textSecondary),
                const SizedBox(width: OnoteSpace.x3),
              ],
              AppText(label,
                  style: OnoteType.ui.copyWith(
                      fontWeight: active ? FontWeight.w600 : null,
                      color: active ? scheme.primary : s.textSecondary)),
            ]),
          ),
        );
    final tabs = Row(mainAxisSize: MainAxisSize.min, children: [
      tab('Home', Icons.home_outlined, _home, () => _go(home: true, nb: null)),
      tab('Collection', Icons.menu_book_outlined, !_home,
          () => _go(nb: null)),
    ]);
    final field = SizedBox(
      height: 36,
      child: TextField(
        contextMenuBuilder: onoteDefaultTextContextMenu,
        controller: _search,
        autofocus: compact,
        onChanged: (_) => setState(() {}),
        style: OnoteType.ui,
        decoration: InputDecoration(
          isDense: true,
          filled: true,
          hintText: tr(context, 'Search collection'),
          prefixIcon: const Icon(Icons.search, size: OnoteIcon.md),
          suffixIcon: (_q.isEmpty && !_searchOpen)
              ? null
              : IconButton(
                  tooltip: tr(context, 'Close search'),
                  icon: const Icon(Icons.close, size: OnoteIcon.sm),
                  onPressed: () => setState(() {
                    _search.clear();
                    _searchOpen = false;
                  })),
        ),
      ),
    );
    final create = !app.flashcardsWritable
        ? const SizedBox.shrink()
        : PopupMenuButton<String>(
            tooltip: tr(context, 'Create'),
            onSelected: (v) => v == 'import'
                ? _importNew()
                : _create(v == 'folder' ? FlashcardKind.folder : FlashcardKind.deck),
            itemBuilder: (_) => [
              PopupMenuItem(
                  value: 'deck',
                  child: _menuRow(Icons.style_outlined, 'Deck')),
              PopupMenuItem(
                  value: 'folder',
                  child: _menuRow(Icons.folder_outlined, 'Folder')),
              PopupMenuItem(
                  value: 'import',
                  child: _menuRow(Icons.file_download_outlined, 'Import')),
            ],
            child: Padding(
              padding: const EdgeInsets.symmetric(
                  horizontal: OnoteSpace.x6, vertical: OnoteSpace.x5),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.add, size: OnoteIcon.lg, color: scheme.primary),
                if (!compact) ...[
                  const SizedBox(width: OnoteSpace.x4),
                  AppText('Create',
                      style: OnoteType.uiStrong
                          .copyWith(color: scheme.primary)),
                ],
              ]),
            ),
          );
    return Container(
      decoration: BoxDecoration(
          color: s.chrome,
          border: Border(bottom: BorderSide(color: s.border))),
      padding: EdgeInsets.symmetric(
          horizontal: compact ? OnoteSpace.x5 : OnoteSpace.x8),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        SizedBox(
          height: OnoteSize.ribbon,
          child: Row(children: [
            tabs,
            SizedBox(width: compact ? OnoteSpace.x2 : OnoteSpace.x6),
            if (compact)
              const Spacer()
            else
              Expanded(child: Center(child: field)),
            if (app.flashcardsWritable)
              IconButton(
                  tooltip: tr(context, 'Your study defaults'),
                  icon: const Icon(Icons.settings_outlined, size: OnoteIcon.lg),
                  onPressed: _defaults),
            if (compact)
              IconButton(
                  tooltip: tr(context, 'Search'),
                  icon: const Icon(Icons.search, size: OnoteIcon.lg),
                  onPressed: () => setState(() => _searchOpen = !_searchOpen)),
            create,
          ]),
        ),
        if (compact && (_searchOpen || _q.isNotEmpty))
          Padding(
              padding: const EdgeInsets.only(bottom: OnoteSpace.x4),
              child: field),
      ]),
    );
  }

  /// Study bar: the ticked card sets / folders, one button per mode.
  Widget _selectionBar(BuildContext context, bool compact) {
    final s = context.surfaces;
    final scheme = Theme.of(context).colorScheme;
    final decks = store.decksOf(_selection).length;
    return Container(
      key: const ValueKey('selection-bar'),
      padding: EdgeInsets.symmetric(
          horizontal: compact ? OnoteSpace.x6 : OnoteSpace.x9,
          vertical: OnoteSpace.x5),
      decoration: BoxDecoration(
          color: s.chrome, border: Border(top: BorderSide(color: s.border))),
      child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: OnoteSpace.x7,
          runSpacing: OnoteSpace.x5,
          children: [
            Row(mainAxisSize: MainAxisSize.min, children: [
              Text('$decks', style: OnoteType.uiStrong),
              const SizedBox(width: OnoteSpace.x3),
              const AppText('decks selected'),
            ]),
            Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: OnoteSpace.x4,
                runSpacing: OnoteSpace.x4,
                children: [
                  for (final mode in StudyMode.values)
                    OutlinedButton.icon(
                      key: ValueKey('study-${mode.name}'),
                      icon: Icon(studyModeIcons[mode]!, size: OnoteIcon.md),
                      label: AppText(studyModeLabels[mode]!),
                      onPressed: () => _startStudy(_selection, mode),
                    ),
                  TextButton(
                      style: TextButton.styleFrom(
                          foregroundColor: scheme.primary),
                      onPressed: () => setState(_selected.clear),
                      child: const AppText('Clear')),
                ]),
          ]),
    );
  }

  Widget _menuRow(IconData icon, String label) => Row(children: [
        Icon(icon, size: OnoteIcon.md),
        const SizedBox(width: OnoteSpace.x5),
        AppText(label),
      ]);

  Widget _body(BuildContext context, double width) {
    final pad = width < 600 ? OnoteSpace.x6 : OnoteSpace.x9;
    final children = <Widget>[];
    final s = context.surfaces;

    if (_q.isNotEmpty) {
      final hits = store.search(_q);
      children.add(_title(context, 'Your collection'));
      children.add(hits.isEmpty
          ? _empty(context, searching: true)
          : _grid(width, [for (final h in hits) _itemTile(context, h, search: true)]));
    } else if (_deck != null) {
      final d = store.get(_deck!.notebookId, _deck!.id);
      if (d == null) {
        children.add(_notFound(context, 'Deck not found'));
      } else {
        children.add(_crumbs(context, d.notebookId, d.parentId, current: d.name));
        children.add(DeckView(
          key: ValueKey(d.id),
          app: app,
          deck: d,
          activeModes: {
            for (final r in _rounds)
              if (r.source?.key == 'd:${d.id}') r.session.mode
          },
          onStart: (mode) => _startStudy(
              StudySource([(id: d.id, folder: false)]), mode),
          onChanged: () => setState(() {}),
        ));
      }
    } else if (_nb == null) {
      if (_home) {
        children.add(FlowsSection(
          app: app,
          flows: _flows,
          rounds: _rounds,
          onStart: (flow, mode) => _startStudy(
              StudySource.flow(flow.id, title: flow.name), mode),
          onChanged: () => setState(() {}),
        ));
      }
      if (_home && _rounds.isNotEmpty) {
        children.add(_title(context, 'Continue where you were'));
        children.add(_grid(width, [
          for (final r in _rounds) _roundTile(context, r),
        ]));
        children.add(const SizedBox(height: OnoteSpace.x9));
      }
      children.add(_title(context, 'Your collection'));
      final books = app.notebooks;
      children.add(_grid(width, [
        for (final b in books) _bookTile(context, b),
      ]));
    } else {
      final book = _book(_nb);
      final folder = _folder == null ? null : store.get(_nb!, _folder!);
      if (book == null || (_folder != null && folder == null)) {
        children.add(_notFound(context, 'Folder not found'));
      } else {
        children.add(_crumbs(context, _nb!, _folder));
        final items = store.children(_nb!, _folder);
        final folders = items.where((i) => i.isFolder).length;
        final decks = items.length - folders;
        children.add(_title(context, folder?.name ?? book.title, raw: true));
        children.add(Text(_counts(context, folders, decks),
            style: OnoteType.small.copyWith(color: s.textSecondary)));
        children.add(const SizedBox(height: OnoteSpace.x8));
        children.add(items.isEmpty
            ? _empty(context)
            : _grid(width, [for (final i in items) _itemTile(context, i)]));
      }
    }
    return ListView(
      padding: EdgeInsets.symmetric(horizontal: pad, vertical: OnoteSpace.x9),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1100),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: children),
          ),
        ),
      ],
    );
  }

  String _counts(BuildContext context, int folders, int decks) =>
      '${tr(context, '{n} folders').replaceAll('{n}', '$folders')} · '
      '${tr(context, decks == 1 ? '{n} deck' : '{n} decks').replaceAll('{n}', '$decks')}';

  Widget _title(BuildContext context, String text, {bool raw = false}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: OnoteSpace.x7),
        child: raw
            ? Text(text, style: OnoteType.display)
            : AppText(text, style: OnoteType.display),
      );

  Widget _notFound(BuildContext context, String key) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _title(context, key),
            TextButton(
                onPressed: () => _go(nb: null), child: const AppText('To collection')),
          ]);

  Widget _crumbs(BuildContext context, String nb, String? folderId,
      {String? current}) {
    final s = context.surfaces;
    final chain = store.path(nb, folderId);
    Widget link(String label, VoidCallback onTap) => InkWell(
        onTap: onTap,
        child: Text(label,
            style: OnoteType.small.copyWith(color: s.textSecondary)));
    Widget sep() => Icon(Icons.chevron_right,
        size: OnoteIcon.sm, color: s.textSecondary);
    final parts = <Widget>[
      Semantics(
          label: tr(context, 'Folder path'),
          child: link(tr(context, 'Collection'), () => _go(nb: null))),
      sep(),
      link(_book(nb)?.title ?? '', () => _go(nb: nb)),
      for (final f in chain) ...[
        sep(),
        if (current == null && f.id == folderId)
          Text(f.name, style: OnoteType.small)
        else
          link(f.name, () => _go(nb: nb, folder: f.id)),
      ],
      if (current != null) ...[sep(), Text(current, style: OnoteType.small)],
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: OnoteSpace.x7),
      child: Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: OnoteSpace.x3,
          runSpacing: OnoteSpace.x2,
          children: parts),
    );
  }

  Widget _empty(BuildContext context, {bool searching = false}) {
    final s = context.surfaces;
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(minHeight: 240),
      padding: const EdgeInsets.all(OnoteSpace.x9),
      decoration: BoxDecoration(
          color: s.chrome,
          borderRadius: OnoteRadius.xlAll,
          border: Border.all(color: s.border)),
      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        Icon(searching ? Icons.search : Icons.style_outlined,
            size: OnoteIcon.xl, color: scheme.primary),
        const SizedBox(height: OnoteSpace.x6),
        AppText(searching ? 'No results' : 'No decks yet',
            style: OnoteType.headline),
        if (!searching && app.flashcardsWritable) ...[
          const SizedBox(height: OnoteSpace.x7),
          FilledButton.icon(
              icon: const Icon(Icons.add, size: OnoteIcon.md),
              label: const AppText('Create deck'),
              onPressed: () => _create(FlashcardKind.deck)),
        ],
      ]),
    );
  }

  Widget _grid(double width, List<Widget> tiles) {
    final inner = width - (width < 600 ? OnoteSpace.x6 : OnoteSpace.x9) * 2;
    final cols = inner >= 760 ? 3 : (inner >= 460 ? 2 : 1);
    return GridView(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: cols,
        mainAxisSpacing: OnoteSpace.x8,
        crossAxisSpacing: OnoteSpace.x8,
        mainAxisExtent: 168,
      ),
      children: tiles,
    );
  }

  Widget _roundTile(BuildContext context, SavedSession r) {
    final src = r.source;
    final st = r.session;
    final n = src?.deckCount ?? 0;
    final title = src?.title ??
        tr(context, n == 1 ? '{n} deck' : '{n} decks').replaceAll('{n}', '$n');
    final label = tr(context, studyModeLabels[st.mode]!);
    return _Tile(
      icon: studyModeIcons[st.mode]!,
      title: title,
      subtitle:
          '$label · ${tr(context, '{count} of {n}').replaceAll('{count}', '${st.progress}').replaceAll('{n}', '${st.cards.length}')}',
      progress: st.cards.isEmpty ? 0 : st.progress / st.cards.length,
      onTap: () => _openSaved(r),
      menu: Row(mainAxisSize: MainAxisSize.min, children: [
        IconButton(
            tooltip: tr(context, 'Restart'),
            icon: const Icon(Icons.restart_alt, size: OnoteIcon.lg),
            onPressed: () => _restartRound(r)),
        IconButton(
            tooltip: tr(context, '{title} – {mode}: end study round')
                .replaceAll('{title}', title)
                .replaceAll('{mode}', label),
            icon: const Icon(Icons.close, size: OnoteIcon.lg),
            onPressed: () => _endRound(r)),
      ]),
    );
  }

  Future<void> _restartRound(SavedSession r) async {
    final ok = await showRoomyDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const AppText('Restart this round?'),
        content: const SizedBox(
            width: 360,
            child: AppText(
                'The current session in this mode will be replaced. Your other sessions are kept.')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const AppText('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const AppText('Restart')),
        ],
      ),
    );
    final src = r.source;
    if (ok != true || !mounted || src == null) return;
    _startStudy(src, r.session.mode, restart: true);
  }

  Widget _bookTile(BuildContext context, NotebookRef b) {
    final items = store.children(b.id, null);
    final folders = items.where((i) => i.isFolder).length;
    return _Tile(
      icon: Icons.menu_book_outlined,
      title: b.title,
      subtitle: _counts(context, folders, items.length - folders),
      onTap: () => _go(nb: b.id),
    );
  }

  Widget _itemTile(BuildContext context, FlashcardItem i,
      {bool search = false}) {
    final n = i.isFolder
        ? tr(context, store.deckCount(i) == 1 ? '{n} deck' : '{n} decks')
            .replaceAll('{n}', '${store.deckCount(i)}')
        : tr(context, '{n} cards').replaceAll('{n}', '${i.cards.length}');
    final where = !search
        ? null
        : [
            _book(i.notebookId)?.title ?? '',
            ...store.path(i.notebookId, i.parentId).map((f) => f.name)
          ].join(' / ');
    return _Tile(
      icon: i.isFolder ? Icons.folder_outlined : Icons.style_outlined,
      folder: i.isFolder,
      title: i.name,
      subtitle: where == null ? n : '$where · $n',
      selected: _selected.containsKey(i.id),
      onSelect: (!i.isFolder || store.deckCount(i) > 0)
          ? () => _toggle(i.id, i.isFolder)
          : null,
      selectLabel: tr(context, 'Select {name} to study together')
          .replaceAll('{name}', i.name),
      onTap: () => i.isFolder
          ? _go(nb: i.notebookId, folder: i.id)
          : _go(nb: i.notebookId, folder: i.parentId, deck: i),
      menu: !app.flashcardsWritable
          ? null
          : PopupMenuButton<String>(
              tooltip: tr(context, 'Actions'),
              icon: const Icon(Icons.more_horiz, size: OnoteIcon.lg),
              onSelected: (a) => _menu(a, i),
              itemBuilder: (_) => [
                PopupMenuItem(
                    value: 'rename',
                    child: _menuRow(Icons.edit_outlined, 'Rename')),
                PopupMenuItem(
                    value: 'move',
                    child: _menuRow(Icons.drive_file_move_outlined, 'Move')),
                PopupMenuItem(
                    value: 'delete',
                    child: _menuRow(Icons.delete_outline, 'Delete')),
              ],
            ),
    );
  }
}

class _Tile extends StatefulWidget {
  const _Tile(
      {required this.icon,
      required this.title,
      required this.subtitle,
      required this.onTap,
      this.menu,
      this.folder = false,
      this.progress,
      this.selected = false,
      this.onSelect,
      this.selectLabel = ''});
  final IconData icon;
  final String title, subtitle;
  final VoidCallback onTap;
  final Widget? menu;
  final bool folder;

  /// 0..1: a thin bar under the subtitle (a saved round).
  final double? progress;

  /// "Study together" tick; null hides the box.
  final bool selected;
  final VoidCallback? onSelect;
  final String selectLabel;
  @override
  State<_Tile> createState() => _TileState();
}

class _TileState extends State<_Tile> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final s = context.surfaces;
    final scheme = Theme.of(context).colorScheme;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: AnimatedContainer(
        duration: OnoteMotion.standard,
        curve: OnoteMotion.curve,
        transform: Matrix4.translationValues(0, _hover ? -2 : 0, 0),
        decoration: BoxDecoration(
          color: s.raised,
          borderRadius: OnoteRadius.xlAll,
          border: Border.all(
              color: _hover || widget.selected ? scheme.primary : s.border,
              width: widget.selected ? 2 : 1),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: OnoteRadius.xlAll,
            onTap: widget.onTap,
            child: Padding(
              padding: const EdgeInsets.all(OnoteSpace.x7),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                            color: widget.folder
                                ? scheme.primary
                                    .withValues(alpha: OnoteAlpha.selectedStrong)
                                : s.chrome2,
                            borderRadius: OnoteRadius.lgAll),
                        child: Icon(widget.icon,
                            size: OnoteIcon.lg,
                            color: widget.folder
                                ? scheme.primary
                                : s.textSecondary),
                      ),
                      const Spacer(),
                      if (widget.onSelect != null)
                        Semantics(
                          label: widget.selectLabel,
                          child: Checkbox(
                              key: ValueKey('select-${widget.title}'),
                              value: widget.selected,
                              onChanged: (_) => widget.onSelect!()),
                        ),
                      if (widget.menu != null) widget.menu!,
                    ]),
                    const Spacer(),
                    Text(widget.title,
                        style: OnoteType.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis),
                    const SizedBox(height: OnoteSpace.x2),
                    Text(widget.subtitle,
                        style: OnoteType.small.copyWith(color: s.textSecondary),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis),
                    if (widget.progress != null) ...[
                      const SizedBox(height: OnoteSpace.x3),
                      ClipRRect(
                        borderRadius: OnoteRadius.smAll,
                        child: LinearProgressIndicator(
                            value: widget.progress,
                            minHeight: 4,
                            color: scheme.primary,
                            backgroundColor: s.chrome2),
                      ),
                    ],
                  ]),
            ),
          ),
        ),
      ),
    );
  }
}
