import 'text_context_menu.dart';
import 'package:flutter/material.dart';

import '../l10n/app_strings.dart';
import '../state/app_state.dart';
import 'onote_dialog.dart';

/// Ctrl+K: make a link of the selection, or change the one at the caret. An
/// empty address takes the link off and leaves its words.
Future<void> showLinkDialog(BuildContext context, AppState app) async {
  final at = app.linkAtCaret();
  if (at == null) return;
  final label = TextEditingController(text: at.label);
  final url = TextEditingController(text: at.page ? '' : at.target ?? '');
  final ok = await showOnoteDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const AppText('Link'),
      content: SizedBox(
        width: 360,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            contextMenuBuilder: onoteDefaultTextContextMenu,
            controller: label,
            autofocus: at.label.isEmpty || at.page,
            decoration: InputDecoration(labelText: tr(ctx, 'Text')),
            onSubmitted: (_) => Navigator.pop(ctx, true),
          ),
          if (!at.page)
            TextField(
              contextMenuBuilder: onoteDefaultTextContextMenu,
              controller: url,
              autofocus: at.label.isNotEmpty,
              decoration: InputDecoration(
                  labelText: tr(ctx, 'Address'), hintText: 'https://…'),
              onSubmitted: (_) => Navigator.pop(ctx, true),
            ),
        ]),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const AppText('Cancel')),
        FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const AppText('Save')),
      ],
    ),
  );
  if (ok == true) app.setLink(at, label.text, url.text);
  label.dispose();
  url.dispose();
}
