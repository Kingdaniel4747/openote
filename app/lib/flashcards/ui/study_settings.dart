// Study settings (direction, case, test size) as a dialog. Used for
// one card set and for the personal defaults ("Deine Lernstandards").
import 'package:flutter/material.dart';

import '../../l10n/app_strings.dart';
import '../../theme/tokens.dart';
import '../../ui/roomy_buttons.dart';
import '../../ui/settings_group.dart';
import '../../ui/text_context_menu.dart';
import '../learning.dart';

/// An extra button under the settings (export, import …). The dialog closes
/// first, then [run] starts, so its messages are not hidden behind the dialog.
class StudyDialogAction {
  const StudyDialogAction(this.label, this.icon, this.run, {this.hint});
  final String label;
  final IconData icon;
  final String? hint;
  final void Function() run;
}

/// Opens the settings dialog and returns the saved settings, or null when
/// cancelled. [subtitle] sits under the title; [saveLabel] is the button.
Future<StudySettings?> showStudySettingsDialog(
  BuildContext context, {
  required String title,
  required StudySettings initial,
  String? subtitle,
  String saveLabel = 'Save',
  List<StudyDialogAction> actions = const [],
}) =>
    showRoomyDialog<StudySettings>(
      context: context,
      builder: (_) => _StudySettingsDialog(
          title: title,
          subtitle: subtitle,
          initial: initial,
          saveLabel: saveLabel,
          actions: actions),
    );

class _StudySettingsDialog extends StatefulWidget {
  const _StudySettingsDialog(
      {required this.title,
      required this.subtitle,
      required this.initial,
      required this.saveLabel,
      required this.actions});
  final List<StudyDialogAction> actions;
  final String title, saveLabel;
  final String? subtitle;
  final StudySettings initial;
  @override
  State<_StudySettingsDialog> createState() => _StudySettingsDialogState();
}

class _StudySettingsDialogState extends State<_StudySettingsDialog> {
  late StudySettings _value = widget.initial;
  late final _count = TextEditingController(text: '${widget.initial.testCount}');
  bool _countInvalid = false;

  @override
  void dispose() {
    _count.dispose();
    super.dispose();
  }

  void _setCount(String text) {
    final n = int.tryParse(text.trim());
    setState(() {
      _countInvalid = n == null || n < 1 || n > 5000;
      if (!_countInvalid) _value = _value.copyWith(testCount: n);
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = context.surfaces;
    Widget help(String text) => Padding(
          padding: const EdgeInsets.only(top: OnoteSpace.x4),
          child: AppText(text,
              style: OnoteType.small.copyWith(color: s.textSecondary)),
        );
    Widget row(Widget child) => Padding(
        padding: const EdgeInsets.symmetric(
            horizontal: OnoteSpace.x6, vertical: OnoteSpace.x6),
        child: child);
    return AlertDialog(
      title: AppText(widget.title, style: OnoteType.headline),
      content: SizedBox(
        width: OnoteSize.dialogFormWidth,
        child: SingleChildScrollView(
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (widget.subtitle != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: OnoteSpace.x7),
                    child: AppText(widget.subtitle!,
                        style:
                            OnoteType.small.copyWith(color: s.textSecondary)),
                  ),
                SettingsGroup(
                    gap: widget.actions.isEmpty ? OnoteSpace.x0 : OnoteSpace.x7,
                    children: [
                      row(Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            DropdownButtonFormField<StudyDirection>(
                              initialValue: _value.direction,
                              isExpanded: true,
                              decoration: InputDecoration(
                                  labelText: tr(context, 'Study direction')),
                              items: [
                                for (final (d, label) in [
                                  (StudyDirection.front, 'Front → back'),
                                  (StudyDirection.back, 'Back → front'),
                                  (StudyDirection.random,
                                      'Both directions mixed'),
                                ])
                                  DropdownMenuItem(
                                      value: d, child: AppText(label)),
                              ],
                              onChanged: (d) => setState(
                                  () => _value = _value.copyWith(direction: d)),
                            ),
                            help(
                                'For example: French on the front, English on the back.'),
                          ])),
                      row(TextField(
                        contextMenuBuilder: onoteDefaultTextContextMenu,
                        controller: _count,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                            labelText:
                                tr(context, 'Cards in the vocabulary test'),
                            errorText: _countInvalid ? '1 – 5000' : null),
                        onChanged: _setCount,
                      )),
                      CheckboxListTile(
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: OnoteSpace.x6, vertical: OnoteSpace.x3),
                        controlAffinity: ListTileControlAffinity.leading,
                        value: _value.caseSensitive,
                        title: const AppText('Match upper and lower case',
                            style: OnoteType.uiStrong),
                        onChanged: (v) => setState(() =>
                            _value = _value.copyWith(caseSensitive: v ?? false)),
                      ),
                      row(Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(Icons.shuffle,
                                size: OnoteIcon.md, color: s.textSecondary),
                            const SizedBox(width: OnoteSpace.x5),
                            Expanded(
                              child: AppText(
                                  'Cards are always shuffled. Commas, full stops, semicolons and extra spaces do not affect the score.',
                                  style: OnoteType.small
                                      .copyWith(color: s.textSecondary)),
                            ),
                          ])),
                    ]),
                if (widget.actions.isNotEmpty)
                  SettingsGroup(gap: OnoteSpace.x0, children: [
                    for (final a in widget.actions)
                      row(Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            OutlinedButton.icon(
                                icon: Icon(a.icon, size: OnoteIcon.lg),
                                label: AppText(a.label),
                                onPressed: () {
                                  Navigator.pop(context);
                                  a.run();
                                }),
                            if (a.hint != null) help(a.hint!),
                          ])),
                  ]),
              ]),
        ),
      ),
      actionsPadding: const EdgeInsets.fromLTRB(
          OnoteSpace.x9, OnoteSpace.x3, OnoteSpace.x9, OnoteSpace.x8),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const AppText('Cancel')),
        FilledButton(
            onPressed: _countInvalid ? null : () => Navigator.pop(context, _value),
            child: AppText(widget.saveLabel)),
      ],
    );
  }
}
