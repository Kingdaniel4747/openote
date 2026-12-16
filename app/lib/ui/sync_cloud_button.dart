import 'package:flutter/material.dart';

import '../l10n/app_strings.dart';
import '../state/app_state.dart';
import '../sync/sync_service.dart';
import '../theme/tokens.dart';
import 'settings_dialog.dart';

/// Sync state at a glance, beside search and the calendar. Hidden while not
/// signed in to a server: Openote works fully without one.
class SyncCloudButton extends StatelessWidget {
  const SyncCloudButton({super.key, required this.app});
  final AppState app;

  @override
  Widget build(BuildContext context) {
    final sync = app.sync;
    if (sync == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: sync,
      builder: (context, _) {
        if (sync.status == SyncStatus.off) return const SizedBox.shrink();
        final scheme = Theme.of(context).colorScheme;
        final (icon, color, label) = switch (sync.status) {
          SyncStatus.syncing => (Icons.cloud_sync_outlined, null, 'Syncing…'),
          SyncStatus.offline => (Icons.cloud_off_outlined, null, 'Offline: changes stay here until the server is reachable'),
          SyncStatus.error => (Icons.sync_problem, scheme.error, sync.message ?? 'Sync failed'),
          _ => (Icons.cloud_done_outlined, null, 'Everything synced'),
        };
        return IconButton(
          icon: Icon(icon, size: OnoteIcon.md, color: color),
          tooltip: tr(context, label),
          visualDensity: VisualDensity.compact,
          onPressed: () => showSettingsDialog(context, app, category: 'Sync server'),
        );
      },
    );
  }
}
