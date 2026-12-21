// File exchange of the flashcards: export one deck (JSON), export the whole
// collection (ZIP), import a collection ZIP into a chosen notebook. Saving and
// opening go through Openote's usual file dialogs (file_selector).
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../../export/md_common.dart' show safeFilename;
import '../../l10n/app_strings.dart';
import '../../state/app_state.dart';
import '../../theme/tokens.dart';
import '../../ui/roomy_buttons.dart';
import '../../ui/toast.dart';
import '../flashcard_store.dart';
import '../import/collection_archive.dart';
import '../learning.dart';

void _say(BuildContext context, String text) =>
    ScaffoldMessenger.of(context).showToast(SnackBar(content: Text(text)));

String _fail(BuildContext context, Object e) => e is StudyException
    ? e.localized((s) => tr(context, s))
    : '$e';

/// Saves [deck] as JSON (format/version/name/cards).
Future<void> exportDeck(BuildContext context, FlashcardItem deck) async {
  final location = await getSaveLocation(
      suggestedName: '${safeFilename(deck.name)}.json',
      acceptedTypeGroups: const [
        XTypeGroup(label: 'JSON', extensions: ['json'])
      ]);
  if (location == null || !context.mounted) return;
  try {
    await File(location.path).writeAsString(exportDeckJson(deck));
    if (context.mounted) _say(context, tr(context, 'Exported.'));
  } catch (e) {
    if (context.mounted) _say(context, _fail(context, e));
  }
}

/// Saves every notebook's flashcards as one ZIP.
Future<void> exportCollection(BuildContext context, AppState app) async {
  final location = await getSaveLocation(
      suggestedName: 'flashcard-collection.zip',
      acceptedTypeGroups: const [
        XTypeGroup(label: 'ZIP', extensions: ['zip'])
      ]);
  if (location == null || !context.mounted) return;
  try {
    await File(location.path).writeAsBytes(
        exportCollectionZip(app.flashcards, app.notebooks));
    if (context.mounted) _say(context, tr(context, 'Exported.'));
  } catch (e) {
    if (context.mounted) _say(context, _fail(context, e));
  }
}

/// Picks a collection ZIP, shows what it holds and adds it to a notebook as
/// a new folder. [onDone] runs after a successful import.
Future<void> importCollection(BuildContext context, AppState app,
    {VoidCallback? onDone}) async {
  final file = await openFile(acceptedTypeGroups: const [
    XTypeGroup(label: 'ZIP', extensions: ['zip'])
  ]);
  if (file == null || !context.mounted) return;
  final CollectionArchive archive;
  try {
    if (await file.length() > maxArchiveBytes) {
      throw const StudyException('This version imports ZIP files up to 8 MB.');
    }
    archive = readCollectionZip(await file.readAsBytes());
  } catch (e) {
    if (context.mounted) _say(context, _fail(context, e));
    return;
  }
  if (!context.mounted) return;
  final nb = await showRoomyDialog<String>(
      context: context,
      builder: (_) => _CollectionConfirm(app: app, archive: archive));
  if (nb == null || !context.mounted) return;
  try {
    app.flashcards
        .importCollection(nb, tr(context, 'Imported collection'), archive);
    onDone?.call();
    if (context.mounted) {
      _say(context,
          tr(context, 'Collection imported. Your existing decks are kept.'));
    }
  } catch (e) {
    if (context.mounted) _say(context, _fail(context, e));
  }
}

class _CollectionConfirm extends StatefulWidget {
  const _CollectionConfirm({required this.app, required this.archive});
  final AppState app;
  final CollectionArchive archive;
  @override
  State<_CollectionConfirm> createState() => _CollectionConfirmState();
}

class _CollectionConfirmState extends State<_CollectionConfirm> {
  late String? _nb =
      widget.app.notebookId ?? widget.app.notebooks.firstOrNull?.id;

  @override
  Widget build(BuildContext context) {
    final s = context.surfaces;
    final a = widget.archive;
    return AlertDialog(
      title: const AppText('Add collection?'),
      content: SizedBox(
        width: 420,
        child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text.rich(TextSpan(children: [
                TextSpan(text: '${tr(context, 'The ZIP contains')} '),
                TextSpan(
                    text: tr(context, '{n} decks')
                        .replaceAll('{n}', '${a.decks.length}'),
                    style: OnoteType.uiStrong),
                TextSpan(
                    text:
                        ' ${tr(context, 'in {n} folders.').replaceAll('{n}', '${a.folders.length}')}'),
              ])),
              const SizedBox(height: OnoteSpace.x4),
              AppText(
                  'They are added in a new folder “Imported collection”. Existing content is not overwritten.',
                  style: OnoteType.small.copyWith(color: s.textSecondary)),
              const SizedBox(height: OnoteSpace.x5),
              DropdownButtonFormField<String>(
                initialValue: _nb,
                isExpanded: true,
                decoration: InputDecoration(labelText: tr(context, 'Notebook')),
                items: [
                  for (final n in widget.app.notebooks)
                    DropdownMenuItem(
                        value: n.id,
                        child: Text(n.title, overflow: TextOverflow.ellipsis))
                ],
                onChanged: (v) => setState(() => _nb = v),
              ),
            ]),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const AppText('Cancel')),
        FilledButton(
            onPressed: _nb == null ? null : () => Navigator.pop(context, _nb),
            child: const AppText('Import')),
      ],
    );
  }
}
