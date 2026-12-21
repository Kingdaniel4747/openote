// The card set page of Vokora's editor: title, mode buttons, the card list
// (front / back, add, edit, move up and down, remove) and the set's settings.
// Edits stay in the text fields until "Save" (like Vokora), then go through
// FlashcardStore.saveCards.
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../../core/ids.dart';
import '../../l10n/app_strings.dart';
import '../../state/app_state.dart';
import '../../theme/tokens.dart';
import '../../ui/text_context_menu.dart';
import '../../ui/toast.dart';
import '../flashcard_store.dart';
import '../learning.dart';
import 'study_modes.dart';
import 'import_dialog.dart';
import 'study_settings.dart';
import 'transfer_actions.dart';

class DeckView extends StatefulWidget {
  const DeckView({
    super.key,
    required this.app,
    required this.deck,
    required this.activeModes,
    required this.onStart,
    required this.onChanged,
  });
  final AppState app;
  final FlashcardItem deck;

  /// Modes that have a round to continue.
  final Set<StudyMode> activeModes;
  final void Function(StudyMode mode) onStart;

  /// The store changed (parent rebuilds with the fresh item).
  final VoidCallback onChanged;

  @override
  State<DeckView> createState() => _DeckViewState();
}

class _Row {
  _Row(FlashCard c)
      : id = c.id,
        front = TextEditingController(text: c.front),
        back = TextEditingController(text: c.back);
  final String id;
  final TextEditingController front, back;
  final focus = FocusNode();
  void dispose() {
    front.dispose();
    back.dispose();
    focus.dispose();
  }
}

class _DeckViewState extends State<DeckView> {
  AppState get app => widget.app;
  FlashcardStore get store => app.flashcards;
  late List<_Row> _rows = [for (final c in widget.deck.cards) _Row(c)];
  final _search = TextEditingController();
  bool _searchOpen = false;

  @override
  void dispose() {
    _search.dispose();
    for (final r in _rows) {
      r.dispose();
    }
    super.dispose();
  }

  /// The deck was changed from outside (MCP): show the new cards, unless the
  /// user has unsaved edits or the rows already match.
  @override
  void didUpdateWidget(DeckView old) {
    super.didUpdateWidget(old);
    if (old.deck.updatedAt == widget.deck.updatedAt) return;
    final fresh = widget.deck.cards;
    bool same(List<FlashCard> cards) {
      if (cards.length != _rows.length) return false;
      for (var i = 0; i < cards.length; i++) {
        final r = _rows[i];
        if (cards[i].id != r.id ||
            cards[i].front != r.front.text.trim() ||
            cards[i].back != r.back.text.trim()) {
          return false;
        }
      }
      return true;
    }

    if (same(fresh) || !same(old.deck.cards)) return;
    for (final r in _rows) {
      r.dispose();
    }
    _rows = [for (final c in fresh) _Row(c)];
  }

  String get _q => _search.text.trim().toLowerCase();

  List<FlashCard> get _cards => [
        for (final r in _rows)
          FlashCard(id: r.id, front: r.front.text, back: r.back.text)
      ];

  bool get _dirty {
    final saved = widget.deck.cards;
    if (saved.length != _rows.length) return true;
    for (var i = 0; i < saved.length; i++) {
      final r = _rows[i];
      if (saved[i].id != r.id ||
          saved[i].front != r.front.text.trim() ||
          saved[i].back != r.back.text.trim()) {
        return true;
      }
    }
    return false;
  }

  void _say(String text) => ScaffoldMessenger.of(context)
      .showToast(SnackBar(content: Text(text)));

  /// Saves the list; shows the reason and returns false when refused.
  bool _save() {
    try {
      final saved = store.saveCards(widget.deck, _cards);
      for (var i = 0; i < _rows.length; i++) {
        // Show what was stored (trimmed), so the page is not "dirty" again.
        if (_rows[i].front.text != saved.cards[i].front) {
          _rows[i].front.text = saved.cards[i].front;
        }
        if (_rows[i].back.text != saved.cards[i].back) {
          _rows[i].back.text = saved.cards[i].back;
        }
      }
      widget.onChanged();
      _say(tr(context, 'Deck saved.'));
      return true;
    } on StudyException catch (e) {
      _say(e.localized((s) => tr(context, s)));
      return false;
    }
  }

  void _begin(StudyMode mode) {
    if (_dirty && !_save()) return;
    widget.onStart(mode);
  }

  void _add() {
    final row = _Row(FlashCard(id: newId(), front: '', back: ''));
    setState(() {
      _rows.add(row);
      _search.clear();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) row.focus.requestFocus();
    });
  }

  /// Appends imported cards to this deck (with the edits on the page).
  Future<void> _import() async {
    final n = await showImportDialog(context,
        existing: _cards,
        onSave: (draft) async {
          final saved = store.saveCards(widget.deck, [
            ..._cards,
            for (final c in draft.cards)
              FlashCard(id: newId(), front: c.front, back: c.back)
          ]);
          setState(() {
            for (var i = 0; i < _rows.length && i < saved.cards.length; i++) {
              _rows[i].front.text = saved.cards[i].front;
              _rows[i].back.text = saved.cards[i].back;
            }
            for (var i = _rows.length; i < saved.cards.length; i++) {
              _rows.add(_Row(saved.cards[i]));
            }
          });
          widget.onChanged();
          return draft.cards.length;
        });
    if (n != null && mounted) {
      _say(tr(context, '{n} cards imported.').replaceAll('{n}', '$n'));
    }
  }

  void _move(int i, int offset) => setState(() {
        final row = _rows.removeAt(i);
        _rows.insert(i + offset, row);
      });

  void _remove(int i) => setState(() => _rows.removeAt(i).dispose());

  Future<void> _settings() async {
    final defaults = app.flashcardDefaults;
    final value = await showStudySettingsDialog(context,
        title: 'Deck settings',
        // File dialogs do not exist in the browser view.
        actions: kIsWeb
            ? const []
            : [
                StudyDialogAction('Export', Icons.file_upload_outlined,
                    () => exportDeck(context, widget.deck)),
              ],
        initial: widget.deck.effectiveSettings(defaults));
    if (value == null || !mounted) return;
    try {
      store.saveDeckSettings(widget.deck, value, defaults);
    } on StudyException catch (e) {
      _say(e.localized((s) => tr(context, s)));
      return;
    }
    widget.onChanged();
    _say(tr(context, 'Deck saved.'));
  }

  @override
  Widget build(BuildContext context) {
    final s = context.surfaces;
    final scheme = Theme.of(context).colorScheme;
    final ro = !app.flashcardsWritable;
    final q = _q;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Expanded(
            child: Text(widget.deck.name,
                style: OnoteType.display, key: const ValueKey('deck-title'))),
        if (!ro)
          IconButton(
              tooltip: tr(context, 'Deck settings'),
              icon: const Icon(Icons.settings_outlined, size: OnoteIcon.lg),
              onPressed: _settings),
      ]),
      Text(
          tr(context, '{n} cards')
              .replaceAll('{n}', '${widget.deck.cards.length}'),
          style: OnoteType.small.copyWith(color: s.textSecondary)),
      const SizedBox(height: OnoteSpace.x7),
      ModeButtonGrid(activeModes: widget.activeModes, onStart: _begin),
      const SizedBox(height: OnoteSpace.x9),
      Row(children: [
        const AppText('Cards', style: OnoteType.headline),
        const SizedBox(width: OnoteSpace.x4),
        Container(
          padding: const EdgeInsets.symmetric(
              horizontal: OnoteSpace.x4, vertical: OnoteSpace.x1),
          decoration: BoxDecoration(
              color: s.chrome2,
              borderRadius: const BorderRadius.all(Radius.circular(OnoteRadius.full))),
          child: Text('${_rows.length}', style: OnoteType.caption),
        ),
        const Spacer(),
        if (!ro)
          IconButton(
              tooltip: tr(context, 'Add card'),
              icon: const Icon(Icons.add, size: OnoteIcon.lg),
              onPressed: _add),
        if (!ro)
          IconButton(
              tooltip: tr(context, 'Import'),
              icon: const Icon(Icons.file_download_outlined, size: OnoteIcon.lg),
              onPressed: _import),
        IconButton(
            tooltip: tr(context, 'Search cards'),
            icon: const Icon(Icons.search, size: OnoteIcon.lg),
            onPressed: () => setState(() {
                  _searchOpen = !_searchOpen;
                  _search.clear();
                })),
      ]),
      if (_searchOpen)
        Padding(
          padding: const EdgeInsets.only(top: OnoteSpace.x4),
          child: SizedBox(
            height: 36,
            child: TextField(
              contextMenuBuilder: onoteDefaultTextContextMenu,
              controller: _search,
              autofocus: true,
              style: OnoteType.ui,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                  isDense: true,
                  filled: true,
                  hintText: tr(context, 'Find cards'),
                  prefixIcon: const Icon(Icons.search, size: OnoteIcon.md)),
            ),
          ),
        ),
      if (_dirty && !ro)
        Padding(
          padding: const EdgeInsets.only(top: OnoteSpace.x5),
          child: Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
                icon: const Icon(Icons.save_outlined, size: OnoteIcon.md),
                label: const AppText('Save'),
                onPressed: _save),
          ),
        ),
      const SizedBox(height: OnoteSpace.x5),
      if (_rows.isEmpty)
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(OnoteSpace.x9),
          decoration: BoxDecoration(
              color: s.chrome,
              borderRadius: OnoteRadius.xlAll,
              border: Border.all(color: s.border)),
          child: Column(children: [
            Icon(Icons.style_outlined,
                size: OnoteIcon.xl, color: scheme.primary),
            const SizedBox(height: OnoteSpace.x5),
            const AppText('No cards yet', style: OnoteType.headline),
          ]),
        )
      else
        LayoutBuilder(builder: (context, c) {
          final stacked = c.maxWidth < 560;
          return Container(
            decoration: BoxDecoration(
                color: s.raised,
                borderRadius: OnoteRadius.xlAll,
                border: Border.all(color: s.border)),
            child: Column(children: [
              if (!stacked)
                Padding(
                  padding: const EdgeInsets.symmetric(
                      horizontal: OnoteSpace.x6, vertical: OnoteSpace.x4),
                  child: Row(children: [
                    SizedBox(
                        width: 32,
                        child: Text('#',
                            style: OnoteType.caption
                                .copyWith(color: s.textSecondary))),
                    Expanded(
                        child: AppText('Front',
                            style: OnoteType.caption
                                .copyWith(color: s.textSecondary))),
                    const SizedBox(width: OnoteSpace.x5),
                    Expanded(
                        child: AppText('Back side',
                            style: OnoteType.caption
                                .copyWith(color: s.textSecondary))),
                    SizedBox(width: ro ? 0 : 3 * 36.0),
                  ]),
                ),
              for (var i = 0; i < _rows.length; i++)
                if (q.isEmpty ||
                    '${_rows[i].front.text} ${_rows[i].back.text}'
                        .toLowerCase()
                        .contains(q))
                  _cardRow(context, i, stacked, q.isNotEmpty),
            ]),
          );
        }),
    ]);
  }

  Widget _field(BuildContext context, int i, bool front) {
    final r = _rows[i];
    final key = front ? 'card-front-$i' : 'card-back-$i';
    if (!app.flashcardsWritable) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: OnoteSpace.x3),
        child: SelectableText(front ? r.front.text : r.back.text,
            style: OnoteType.ui),
      );
    }
    return TextField(
      key: ValueKey(key),
      contextMenuBuilder: onoteDefaultTextContextMenu,
      controller: front ? r.front : r.back,
      focusNode: front ? r.focus : null,
      minLines: 2,
      maxLines: 6,
      maxLength: 2000,
      style: OnoteType.ui,
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(
          isDense: true,
          counterText: '',
          hintText: tr(context, front ? 'Term' : 'Translation')),
    );
  }

  Widget _cardRow(BuildContext context, int i, bool stacked, bool filtered) {
    final s = context.surfaces;
    final n = i + 1;
    String t(String key) => tr(context, key).replaceAll('{n}', '$n');
    final actions = !app.flashcardsWritable
        ? const <Widget>[]
        : [
            IconButton(
                tooltip: t('Move card {n} up'),
                icon: const Icon(Icons.arrow_upward, size: OnoteIcon.sm),
                onPressed: i == 0 || filtered ? null : () => _move(i, -1)),
            IconButton(
                tooltip: t('Move card {n} down'),
                icon: const Icon(Icons.arrow_downward, size: OnoteIcon.sm),
                onPressed: i == _rows.length - 1 || filtered
                    ? null
                    : () => _move(i, 1)),
            IconButton(
                tooltip: t('Remove card {n}'),
                icon: const Icon(Icons.delete_outline, size: OnoteIcon.sm),
                onPressed: () => _remove(i)),
          ];
    return Container(
      key: ValueKey('card-row-${_rows[i].id}'),
      padding: const EdgeInsets.symmetric(
          horizontal: OnoteSpace.x6, vertical: OnoteSpace.x4),
      decoration: BoxDecoration(
          border: Border(top: BorderSide(color: s.border))),
      child: stacked
          ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Text('$n',
                    style: OnoteType.caption.copyWith(color: s.textSecondary)),
                const Spacer(),
                ...actions,
              ]),
              _field(context, i, true),
              const SizedBox(height: OnoteSpace.x4),
              _field(context, i, false),
            ])
          : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(
                  width: 32,
                  child: Padding(
                    padding: const EdgeInsets.only(top: OnoteSpace.x5),
                    child: Text('$n',
                        style: OnoteType.caption
                            .copyWith(color: s.textSecondary)),
                  )),
              Expanded(child: _field(context, i, true)),
              const SizedBox(width: OnoteSpace.x5),
              Expanded(child: _field(context, i, false)),
              ...actions,
            ]),
    );
  }
}

/// The four mode buttons of a card set (Vokora's `ModeButtons`).
class ModeButtonGrid extends StatelessWidget {
  const ModeButtonGrid(
      {super.key, required this.activeModes, required this.onStart});
  final Set<StudyMode> activeModes;
  final void Function(StudyMode) onStart;

  @override
  Widget build(BuildContext context) {
    final s = context.surfaces;
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(builder: (context, c) {
      final cols = c.maxWidth >= 760 ? 4 : 2;
      final w = (c.maxWidth - (cols - 1) * OnoteSpace.x5) / cols;
      return Wrap(spacing: OnoteSpace.x5, runSpacing: OnoteSpace.x5, children: [
        for (final mode in StudyMode.values)
          SizedBox(
            width: w,
            child: Material(
              color: s.raised,
              shape: RoundedRectangleBorder(
                  borderRadius: OnoteRadius.xlAll,
                  side: BorderSide(color: s.border)),
              child: InkWell(
                key: ValueKey('mode-${mode.name}'),
                borderRadius: OnoteRadius.xlAll,
                onTap: () => onStart(mode),
                child: Padding(
                  padding: const EdgeInsets.all(OnoteSpace.x5),
                  child: Row(children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                          color: scheme.primary
                              .withValues(alpha: OnoteAlpha.selectedStrong),
                          borderRadius: OnoteRadius.lgAll),
                      child: Icon(studyModeIcons[mode]!,
                          size: OnoteIcon.lg, color: scheme.primary),
                    ),
                    const SizedBox(width: OnoteSpace.x5),
                    Expanded(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            AppText(studyModeLabels[mode]!,
                                style: OnoteType.uiStrong,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis),
                            if (activeModes.contains(mode))
                              AppText('Continue',
                                  style: OnoteType.caption
                                      .copyWith(color: scheme.primary)),
                          ]),
                    ),
                    Icon(Icons.chevron_right,
                        size: OnoteIcon.sm, color: s.textSecondary),
                  ]),
                ),
              ),
            ),
          ),
      ]);
    });
  }
}
