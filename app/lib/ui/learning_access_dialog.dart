import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api/learning_access.dart';
import '../l10n/app_strings.dart';
import '../theme/tokens.dart';

class LearningConnectionPanel extends StatelessWidget {
  const LearningConnectionPanel({super.key, required this.access});
  final LearningAccess access;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: access,
        builder: (context, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AppText(
              access.running
                  ? 'MCP is running on this device.'
                  : access.error ?? 'MCP is starting…',
              style: OnoteType.uiStrong,
            ),
            const SizedBox(height: OnoteSpace.x3),
            const AppText(
                'Your connected client can read and edit unprotected pages. Passcode-protected content stays private.'),
            if (access.running) ...[
              const SizedBox(height: OnoteSpace.x5),
              SelectableText(access.url!),
              const SizedBox(height: OnoteSpace.x3),
              OutlinedButton.icon(
                icon: const Icon(Icons.copy_outlined),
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
            ],
          ],
        ),
      );
}
