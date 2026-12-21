// The import flow of Vokora: paste text or open a file -> check -> editable
// preview (front, back, count, exact duplicates) -> save. The input is kept
// when something is refused. For a new deck it also asks for name and
// destination; for an existing deck it appends.
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../../l10n/app_strings.dart';
import '../../model/models.dart';
import '../../theme/tokens.dart';
import '../../ui/onote_dialog.dart';
import '../../ui/text_context_menu.dart';
import '../../ui/toast.dart';
import '../flashcard_store.dart';
import '../import/anki_package.dart';
import '../import/import_prompt.dart';
import '../import/import_text.dart';
import '../learning.dart';

/// Where a new deck goes.
class ImportDestination {
  const ImportDestination(this.notebookId, this.parentId, this.label);
  final String notebookId;
  final String? parentId;
  final String label;
}

/// All notebooks and their folders, as "Book / Folder / Sub".
List<ImportDestination> importDestinations(
    FlashcardStore store, List<NotebookRef> notebooks) {
  final out = <ImportDestination>[];
  for (final nb in notebooks) {
    out.add(ImportDestination(nb.id, null, nb.title));
    final folders = store.folders(nb.id);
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

    final rows = [
      for (final f in folders) ImportDestination(nb.id, f.id, pathOf(f))
    ]..sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()));
    out.addAll(rows);
  }
  return out;
}

/// What the dialog hands to [showImportDialog]'s `onSave`.
class ImportDraft {
  ImportDraft(this.cards, {this.name, this.destination});
  final List<ImportCard> cards;
  final String? name;
  final ImportDestination? destination;
}

/// Opens the import dialog. [onSave] stores the cards and may throw a
/// [StudyException], which stays in the dialog. Returns the number of cards
/// [onSave] reported, or null when cancelled.
///
/// New deck: pass [destinations] (and [initialDestination]); the dialog asks
/// for a name and a destination. Existing deck: pass [existing] to find
/// duplicates.
Future<int?> showImportDialog(
  BuildContext context, {
  required Future<int> Function(ImportDraft draft) onSave,
  List<ImportDestination>? destinations,
  ImportDestination? initialDestination,
  List<FlashCard> existing = const [],
}) =>
    showOnoteDialog<int>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _ImportDialog(
          onSave: onSave,
          destinations: destinations,
          initialDestination: initialDestination,
          existing: existing),
    );

class _ImportDialog extends StatefulWidget {
  const _ImportDialog(
      {required this.onSave,
      required this.destinations,
      required this.initialDestination,
      required this.existing});
  final Future<int> Function(ImportDraft) onSave;
  final List<ImportDestination>? destinations;
  final ImportDestination? initialDestination;
  final List<FlashCard> existing;
  @override
  State<_ImportDialog> createState() => _ImportDialogState();
}

class _ImportDialogState extends State<_ImportDialog> {
  final _text = TextEditingController();
  final _name = TextEditingController();
  List<ImportCard>? _preview;
  String? _error, _note;
  bool _busy = false, _skipDuplicates = true;
  ImportDestination? _dest;
  bool _showPrompt = false;

  bool get _newDeck => widget.destinations != null;

  @override
  void initState() {
    super.initState();
    _dest = widget.initialDestination ??
        (_newDeck && widget.destinations!.isNotEmpty
            ? widget.destinations!.first
            : null);
  }

  @override
  void dispose() {
    _text.dispose();
    _name.dispose();
    super.dispose();
  }

  String _msg(Object e) => e is StudyException
      ? e.localized((s) => tr(context, s))
      : tr(context, 'The file is not a valid Anki package (.apkg).');

  void _check() {
    try {
      final cards = parseImport(_text.text);
      setState(() {
        _preview = cards;
        _error = null;
        _note = null;
      });
    } on StudyException catch (e) {
      setState(() => _error = _msg(e));
    }
  }

  Future<void> _openFile() async {
    final file = await openFile(acceptedTypeGroups: const [
      XTypeGroup(
          label: 'Cards', extensions: ['json', 'txt', 'csv', 'tsv', 'apkg'])
    ]);
    if (file == null || !mounted) return;
    final ext = p.extension(file.name).toLowerCase();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (ext == '.apkg') {
        if (await file.length() > 200 * 1024 * 1024) {
          throw const StudyException('The file is too large.');
        }
        final Uint8List bytes = await file.readAsBytes();
        await Future<void>.delayed(Duration.zero); // let the spinner paint
        final r = readAnkiPackage(bytes);
        if (!mounted) return;
        setState(() {
          _preview = r.cards;
          _note = r.skipped == 0
              ? null
              : tr(context,
                      '{n} Anki notes without a text front and back (for example only images or cloze notes) were skipped.')
                  .replaceAll('{n}', '${r.skipped}');
          if (_name.text.isEmpty) {
            _name.text = r.name.isNotEmpty ? r.name : p.basenameWithoutExtension(file.name);
          }
        });
      } else {
        if (await file.length() > 8 * 1024 * 1024) {
          throw const StudyException('The file is too large.');
        }
        final text = await file.readAsString();
        if (!mounted) return;
        setState(() {
          _text.text = text;
          if (_name.text.isEmpty) _name.text = p.basenameWithoutExtension(file.name);
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = _msg(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copyPrompt() async {
    final prompt = tr(context, importPromptEn);
    try {
      await Clipboard.setData(ClipboardData(text: prompt));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showToast(SnackBar(
          content: Text(tr(context,
              'Prompt copied. Paste it into your chat with your photo.'))));
    } catch (_) {
      if (mounted) setState(() => _showPrompt = true);
    }
  }

  String _key(ImportCard c) => '${c.front}\u0000${c.back}';

  /// Cards that equal an earlier card (of the deck or of this import).
  Set<ImportCard> get _duplicates {
    final seen = {for (final c in widget.existing) '${c.front}\u0000${c.back}'};
    final out = <ImportCard>{};
    for (final c in _preview ?? const <ImportCard>[]) {
      final k = _key(ImportCard(c.front.trim(), c.back.trim()));
      if (!seen.add(k)) out.add(c);
    }
    return out;
  }

  Future<void> _save() async {
    final dupes = _skipDuplicates ? _duplicates : const <ImportCard>{};
    final cards = [
      for (final c in _preview!)
        if (!dupes.contains(c)) ImportCard(c.front.trim(), c.back.trim())
    ];
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (cards.isEmpty && _preview!.isNotEmpty) {
        throw const StudyException('At least one card is required.');
      }
      validateCards(cards);
      final n = await widget.onSave(ImportDraft(cards,
          name: _newDeck ? _name.text : null, destination: _dest));
      if (mounted) Navigator.pop(context, n);
    } on StudyException catch (e) {
      if (mounted) setState(() => _error = _msg(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.surfaces;
    final scheme = Theme.of(context).colorScheme;
    final preview = _preview;
    return AlertDialog(
      title: const AppText('Import vocabulary'),
      content: SizedBox(
        width: 640,
        child: _showPrompt
            ? _promptBody(context)
            : preview == null
                ? _inputBody(context, s)
                : _previewBody(context, s, preview),
      ),
      actions: _showPrompt
          ? [
              TextButton(
                  onPressed: () => setState(() => _showPrompt = false),
                  child: const AppText('Back to import')),
            ]
          : [
              if (preview != null)
                TextButton(
                    onPressed: _busy ? null : () => setState(() => _preview = null),
                    child: const AppText('Back to text')),
              TextButton(
                  onPressed: _busy ? null : () => Navigator.pop(context),
                  child: const AppText('Cancel')),
              FilledButton(
                  onPressed: _busy
                      ? null
                      : preview == null
                          ? (_text.text.trim().isEmpty ? null : _check)
                          : _save,
                  child: _busy
                      ? SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: scheme.onPrimary))
                      : AppText(preview == null ? 'Show preview' : 'Add cards')),
            ],
    );
  }

  Widget _errorLine(BuildContext context) => _error == null
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(top: OnoteSpace.x4),
          child: Text(_error!,
              key: const ValueKey('import-error'),
              style: OnoteType.small
                  .copyWith(color: Theme.of(context).colorScheme.error)),
        );

  Widget _inputBody(BuildContext context, OnoteSurfaces s) =>
      SingleChildScrollView(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          AppText(
              'Paste text from Quizlet, Anki or a spreadsheet: one card per line, front and back separated by a tab, semicolon or comma. Or open an Anki file (.apkg). For book pages: give a photo and the prompt to your chat and paste the answer here.',
              style: OnoteType.small.copyWith(color: s.textSecondary)),
          const SizedBox(height: OnoteSpace.x5),
          Wrap(spacing: OnoteSpace.x4, runSpacing: OnoteSpace.x3, children: [
            OutlinedButton.icon(
                icon: const Icon(Icons.content_paste_outlined, size: OnoteIcon.md),
                label: const AppText('Copy prompt'),
                onPressed: _copyPrompt),
            if (!kIsWeb)
              OutlinedButton.icon(
                  icon: const Icon(Icons.folder_open_outlined, size: OnoteIcon.md),
                  label: const AppText('Open file'),
                  onPressed: _busy ? null : _openFile),
          ]),
          const SizedBox(height: OnoteSpace.x5),
          TextField(
            key: const ValueKey('import-text'),
            contextMenuBuilder: onoteDefaultTextContextMenu,
            controller: _text,
            minLines: 9,
            maxLines: 9,
            style: OnoteType.ui,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
                labelText: tr(context, 'Paste text'),
                alignLabelWithHint: true,
                hintText: 'la rue\tdie Straße\nle chat\tdie Katze'),
          ),
          _errorLine(context),
        ]),
      );

  Widget _promptBody(BuildContext context) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const AppText('Prompt for your chat', style: OnoteType.uiStrong),
            const SizedBox(height: OnoteSpace.x3),
            const AppText(
                'Select and copy the text. Paste it into your chat together with your photo.'),
            const SizedBox(height: OnoteSpace.x4),
            TextField(
              contextMenuBuilder: onoteDefaultTextContextMenu,
              controller: TextEditingController(text: tr(context, importPromptEn)),
              readOnly: true,
              minLines: 8,
              maxLines: 12,
              style: OnoteType.small,
            ),
          ]);

  Widget _previewBody(
      BuildContext context, OnoteSurfaces s, List<ImportCard> preview) {
    final dupes = _duplicates;
    return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_newDeck) ...[
            TextField(
              key: const ValueKey('import-name'),
              contextMenuBuilder: onoteDefaultTextContextMenu,
              controller: _name,
              maxLength: 120,
              decoration: InputDecoration(labelText: tr(context, 'Name')),
            ),
            if (widget.destinations!.length > 1) ...[
              DropdownButtonFormField<ImportDestination>(
                initialValue: widget.destinations!.firstWhere(
                    (d) =>
                        d.notebookId == _dest?.notebookId &&
                        d.parentId == _dest?.parentId,
                    orElse: () => widget.destinations!.first),
                isExpanded: true,
                decoration:
                    InputDecoration(labelText: tr(context, 'Target folder')),
                items: [
                  for (final d in widget.destinations!)
                    DropdownMenuItem(
                        value: d,
                        child: Text(d.label, overflow: TextOverflow.ellipsis))
                ],
                onChanged: (d) => setState(() => _dest = d),
              ),
            ],
            const SizedBox(height: OnoteSpace.x5),
          ],
          Text.rich(TextSpan(children: [
            TextSpan(
                text: tr(context, '{n} cards found.')
                    .replaceAll('{n}', '${preview.length}'),
                style: OnoteType.uiStrong),
            TextSpan(
                text: ' ${tr(context, 'Check both sides before adding them.')}'),
          ])),
          if (_note != null)
            Padding(
                padding: const EdgeInsets.only(top: OnoteSpace.x2),
                child: Text(_note!,
                    style: OnoteType.small.copyWith(color: s.textSecondary))),
          const SizedBox(height: OnoteSpace.x4),
          Flexible(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 340),
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: preview.length,
                itemBuilder: (context, i) {
                  final c = preview[i];
                  return Padding(
                    key: ObjectKey(c),
                    padding: const EdgeInsets.only(bottom: OnoteSpace.x3),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      SizedBox(
                          width: 36,
                          child: Padding(
                              padding: const EdgeInsets.only(top: OnoteSpace.x5),
                              child: Text('${i + 1}',
                                  style: OnoteType.caption
                                      .copyWith(color: s.textSecondary)))),
                      Expanded(child: _side(context, c.front, (v) => c.front = v,
                          tr(context, 'Import {n} front').replaceAll('{n}', '${i + 1}'))),
                      const SizedBox(width: OnoteSpace.x3),
                      Expanded(child: _side(context, c.back, (v) => c.back = v,
                          tr(context, 'Import {n} back').replaceAll('{n}', '${i + 1}'))),
                    ]),
                  );
                },
              ),
            ),
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            dense: true,
            value: _skipDuplicates,
            title: Text(dupes.isEmpty
                ? tr(context, 'Skip exact duplicate cards')
                : '${tr(context, 'Skip exact duplicate cards')} (${dupes.length})'),
            onChanged: (v) => setState(() => _skipDuplicates = v ?? true),
          ),
          _errorLine(context),
        ]);
  }

  Widget _side(BuildContext context, String value, void Function(String) set,
          String label) =>
      TextFormField(
        contextMenuBuilder: onoteDefaultTextContextMenu,
        initialValue: value,
        minLines: 1,
        maxLines: 3,
        style: OnoteType.ui,
        inputFormatters: [LengthLimitingTextInputFormatter(2000)],
        onChanged: (v) {
          set(v);
          if (_error != null) setState(() => _error = null);
        },
        decoration: InputDecoration(isDense: true, labelText: label),
      );
}
