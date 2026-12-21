import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api/learning_access.dart';
import '../l10n/app_strings.dart';
import '../theme/tokens.dart';
import 'roomy_buttons.dart';
import 'settings_group.dart';

class LearningConnectionPanel extends StatelessWidget {
  const LearningConnectionPanel({super.key, required this.access});
  final LearningAccess access;

  @override
  Widget build(BuildContext context) {
    final s = context.surfaces;
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: access,
      builder: (context, _) => SettingsGroup(children: [
        Padding(
          padding: OnoteSpace.settingsRow,
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.only(top: OnoteSpace.x2),
              child: Icon(
                  access.running
                      ? Icons.check_circle_outline
                      : Icons.hourglass_empty,
                  size: OnoteIcon.lg,
                  color: access.running ? scheme.primary : s.textSecondary),
            ),
            const SizedBox(width: OnoteSpace.x6),
            Expanded(
              child: SettingsLabel(
                access.running
                    ? 'MCP is running on this device.'
                    : access.error ?? 'MCP is starting…',
                help:
                    'Your connected client can read and edit unprotected pages. Passcode-protected content stays private.',
              ),
            ),
          ]),
        ),
        if (access.running) ...[
          Padding(
            padding: OnoteSpace.settingsRow,
            child: Container(
              padding: const EdgeInsets.symmetric(
                  horizontal: OnoteSpace.x6, vertical: OnoteSpace.x5),
              decoration: BoxDecoration(
                  color: s.canvas,
                  borderRadius: OnoteRadius.lgAll,
                  border: Border.all(color: s.border)),
              child: SelectableText(access.url!, style: OnoteType.mono),
            ),
          ),
          Padding(
            padding: OnoteSpace.settingsRow,
            child: Align(
              alignment: Alignment.centerLeft,
              child: RoomyButtons(
                child: Builder(
                  builder: (context) => OutlinedButton.icon(
                    icon: const Icon(Icons.copy_outlined, size: OnoteIcon.lg),
                    label: const AppText('Copy MCP configuration'),
                    onPressed: () async {
                      await Clipboard.setData(
                          ClipboardData(text: access.clientConfig));
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                        content: AppText('MCP configuration copied.'),
                      ));
                    },
                  ),
                ),
              ),
            ),
          ),
        ],
      ]),
    );
  }
}
