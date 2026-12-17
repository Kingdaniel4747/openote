import 'package:flutter/material.dart';

import '../l10n/app_strings.dart';
import '../sync/sync_service.dart';
import '../theme/tokens.dart';
import 'sync_settings_panel.dart';

/// The browser view before its first sync: sign in, then wait until the
/// notebooks have arrived. Openote itself starts once there is one.
class WebFirstSignIn extends StatelessWidget {
  const WebFirstSignIn({super.key, required this.sync});

  final SyncService sync;

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(OnoteSpace.x7),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const AppText('Openote', style: OnoteType.title),
                  const SizedBox(height: OnoteSpace.x4),
                  const AppText(
                      'Your notebooks are on their way from the server. The browser view only reads: changes are made in the Openote app.'),
                  const SizedBox(height: OnoteSpace.x6),
                  SyncSettingsPanel(sync: sync, compact: true),
                  ListenableBuilder(
                    listenable: sync,
                    builder: (context, _) =>
                        sync.signedIn && sync.status == SyncStatus.idle
                            ? const Padding(
                                padding: EdgeInsets.only(top: OnoteSpace.x6),
                                child: AppText(
                                    'There are no notebooks on this server yet. Sign in with the Openote app first and sync your notes.'),
                              )
                            : const SizedBox.shrink(),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
}
