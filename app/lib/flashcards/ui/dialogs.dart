// Dialogs of the flashcard collection: name (create / rename), move, delete.
// Each owns its controllers (see the note on promptForText) and shows a
// refusal from the store inline instead of closing.
import 'package:flutter/material.dart';

import '../../l10n/app_strings.dart';
import '../../model/models.dart';
import '../../theme/tokens.dart';
import '../../ui/roomy_buttons.dart';
import '../../ui/text_context_menu.dart';
import '../flashcard_store.dart';
import '../learning.dart';

/// Asks for a name and runs [action] with it. Returns what [action] returned,
/// or null when cancelled. A [StudyException] from [action] stays in the
/// dialog as an error under the field.
Future<T?> showNameDialog<T>(
  BuildContext context, {
  required String title,
  required String okLabel,
  required T Function(String name) action,
  String initial = '',
}) =>
    showRoomyDialog<T>(
      context: context,
      builder: (_) => _NameDialog<T>(
          title: title, okLabel: okLabel, initial: initial, action: action),
    );

class _NameDialog<T> extends StatefulWidget {
  const _NameDialog(
      {required this.title,
      required this.okLabel,
      required this.initial,
      required this.action});
  final String title, okLabel, initial;
  final T Function(String) action;
  @override
  State<_NameDialog<T>> createState() => _NameDialogState<T>();
}

class _NameDialogState<T> extends State<_NameDialog<T>> {
  late final _ctl = TextEditingController(text: widget.initial);
  String? _error;

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  void _submit() {
    try {
      Navigator.pop(context, widget.action(_ctl.text));
    } on StudyException catch (e) {
      setState(() => _error = e.localized((s) => tr(context, s)));
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: AppText(widget.title),
        content: SizedBox(
          width: 360,
          child: TextField(
            contextMenuBuilder: onoteDefaultTextContextMenu,
            controller: _ctl,
            autofocus: true,
            maxLength: 120,
            decoration: InputDecoration(
                labelText: tr(context, 'Name'),
                errorText: _error,
                counterText: ''),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            onSubmitted: (_) => _submit(),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const AppText('Cancel')),
          FilledButton(onPressed: _submit, child: AppText(widget.okLabel)),
        ],
      );
}

Future<bool> confirmDelete(BuildContext context, FlashcardItem item,
    {required int deckCount}) async {
  final text = tr(
          context,
          item.isFolder
              ? '“{name}”, all subfolders and {n} contained decks will be deleted.'
              : '“{name}” and {n} cards will be deleted.')
      .replaceAll('{name}', item.name)
      .replaceAll('{n}', '${item.isFolder ? deckCount : item.cards.length}');
  final ok = await showRoomyDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: AppText(item.isFolder ? 'Delete folder?' : 'Delete deck?'),
      content: SizedBox(width: 360, child: Text(text)),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const AppText('Cancel')),
        FilledButton(
            style: FilledButton.styleFrom(
                backgroundColor: Theme.of(ctx).colorScheme.error,
                foregroundColor: Theme.of(ctx).colorScheme.onError),
            onPressed: () => Navigator.pop(ctx, true),
            child: const AppText('Delete')),
      ],
    ),
  );
  return ok == true;
}

class _Target {
  const _Target(this.notebookId, this.parentId, this.label, this.path,
      {this.forbidden = false});
  final String notebookId;
  final String? parentId;
  final String label, path;
  final bool forbidden;
}

/// Target picker over all notebooks and their folders. Moves [item] itself;
/// returns the moved item, or null when cancelled.
Future<FlashcardItem?> showMoveDialog(BuildContext context,
        FlashcardStore store, List<NotebookRef> notebooks, FlashcardItem item) =>
    showRoomyDialog<FlashcardItem>(
      context: context,
      builder: (_) => _MoveDialog(store: store, notebooks: notebooks, item: item),
    );

class _MoveDialog extends StatefulWidget {
  const _MoveDialog(
      {required this.store, required this.notebooks, required this.item});
  final FlashcardStore store;
  final List<NotebookRef> notebooks;
  final FlashcardItem item;
  @override
  State<_MoveDialog> createState() => _MoveDialogState();
}

class _MoveDialogState extends State<_MoveDialog> {
  final _query = TextEditingController();
  late final List<_Target> _targets = _build();
  late _Target _chosen = _targets.firstWhere(
      (t) =>
          t.notebookId == widget.item.notebookId &&
          t.parentId == widget.item.parentId,
      orElse: () => _targets.first);
  String? _error;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  List<_Target> _build() {
    final item = widget.item;
    final out = <_Target>[];
    for (final nb in widget.notebooks) {
      out.add(_Target(nb.id, null, nb.title, ''));
      final folders = widget.store.folders(nb.id);
      final byId = {for (final f in folders) f.id: f};
      String pathOf(FlashcardItem f) {
        final names = <String>[];
        final seen = <String>{};
        FlashcardItem? c = f;
        while (c != null && seen.add(c.id)) {
          names.insert(0, c.name);
          c = c.parentId == null ? null : byId[c.parentId];
        }
        return [nb.title, ...names].join(' / ');
      }

      bool inside(FlashcardItem f) {
        final seen = <String>{};
        FlashcardItem? c = f;
        while (c != null && seen.add(c.id)) {
          if (c.id == item.id) return true;
          c = c.parentId == null ? null : byId[c.parentId];
        }
        return false;
      }

      final rows = [
        for (final f in folders)
          _Target(nb.id, f.id, f.name, pathOf(f),
              forbidden:
                  item.isFolder && nb.id == item.notebookId && inside(f))
      ]..sort((a, b) => a.path.toLowerCase().compareTo(b.path.toLowerCase()));
      out.addAll(rows);
    }
    return out;
  }

  bool get _same =>
      _chosen.notebookId == widget.item.notebookId &&
      _chosen.parentId == widget.item.parentId;

  void _submit() {
    try {
      Navigator.pop(context,
          widget.store.move(widget.item, _chosen.notebookId, _chosen.parentId));
    } on StudyException catch (e) {
      setState(() => _error = e.localized((s) => tr(context, s)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.surfaces;
    final scheme = Theme.of(context).colorScheme;
    final q = _query.text.trim().toLowerCase();
    final shown = [
      for (final t in _targets)
        if (q.isEmpty || '${t.label} ${t.path}'.toLowerCase().contains(q)) t
    ];
    return AlertDialog(
      title: const AppText('Move'),
      content: SizedBox(
        width: 420,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Align(
              alignment: Alignment.centerLeft,
              child: Text(widget.item.name, style: OnoteType.uiStrong)),
          const SizedBox(height: OnoteSpace.x4),
          TextField(
            contextMenuBuilder: onoteDefaultTextContextMenu,
            controller: _query,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
                hintText: tr(context, 'Search folders …'),
                prefixIcon: const Icon(Icons.search, size: 16)),
          ),
          const SizedBox(height: OnoteSpace.x4),
          Flexible(
            child: shown.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(OnoteSpace.x6),
                    child: AppText('No folders found.',
                        style: OnoteType.small
                            .copyWith(color: s.textSecondary)))
                : ListView(shrinkWrap: true, children: [
                    for (final t in shown)
                      _row(context, t, scheme, s),
                  ]),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: OnoteSpace.x4),
              child: Text(_error!,
                  style: OnoteType.small.copyWith(color: scheme.error)),
            ),
        ]),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context), child: const AppText('Cancel')),
        FilledButton(
            onPressed: _same || _chosen.forbidden ? null : _submit,
            child: const AppText('Move here')),
      ],
    );
  }

  Widget _row(BuildContext context, _Target t, ColorScheme scheme,
      OnoteSurfaces s) {
    final chosen = identical(t, _chosen);
    final isBook = t.parentId == null;
    return Padding(
      padding: const EdgeInsets.only(bottom: OnoteSpace.x2),
      child: Material(
        color: chosen
            ? scheme.primary.withValues(alpha: OnoteAlpha.selected)
            : Colors.transparent,
        shape: RoundedRectangleBorder(
            borderRadius: OnoteRadius.lgAll,
            side: BorderSide(color: chosen ? scheme.primary : s.border)),
        child: InkWell(
          borderRadius: OnoteRadius.lgAll,
          onTap: t.forbidden
              ? null
              : () => setState(() {
                    _chosen = t;
                    _error = null;
                  }),
          child: Opacity(
            opacity: t.forbidden ? OnoteAlpha.disabled + .2 : 1,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                  horizontal: OnoteSpace.x5, vertical: OnoteSpace.x4),
              child: Row(children: [
                Icon(isBook ? Icons.menu_book_outlined : Icons.folder_outlined,
                    size: OnoteIcon.md, color: s.textSecondary),
                const SizedBox(width: OnoteSpace.x5),
                Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(t.label,
                            style: OnoteType.uiStrong,
                            overflow: TextOverflow.ellipsis),
                        if (!isBook)
                          Text(t.path,
                              style: OnoteType.caption
                                  .copyWith(color: s.textSecondary),
                              overflow: TextOverflow.ellipsis),
                      ]),
                ),
                if (chosen)
                  Icon(Icons.check, size: OnoteIcon.md, color: scheme.primary),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
