// "Your flows" on the Start tab: one tile per flow with direct start buttons
// for flashcards, writing and multiple choice, reshuffle, edit and delete.
// Vokora: src/Flows.jsx. In the browser (read-only) flows can be studied but
// not created, changed, reshuffled or deleted.
import 'package:flutter/material.dart';

import '../../l10n/app_strings.dart';
import '../../state/app_state.dart';
import '../../theme/tokens.dart';
import '../../ui/onote_dialog.dart';
import '../../ui/toast.dart';
import '../flashcard_store.dart';
import '../flow_store.dart';
import '../learning.dart';
import 'flow_editor.dart';
import 'study_modes.dart';

/// The modes a flow offers (no vocabulary test).
const flowModes = [StudyMode.cards, StudyMode.write, StudyMode.choice];

class FlowsSection extends StatelessWidget {
  const FlowsSection(
      {super.key,
      required this.app,
      required this.flows,
      required this.rounds,
      required this.onStart,
      required this.onChanged});
  final AppState app;
  final List<StudyFlow> flows;

  /// All saved rounds (the section picks those of each flow).
  final List<SavedSession> rounds;
  final void Function(StudyFlow flow, StudyMode mode) onStart;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    if (flows.isEmpty && !app.flashcardsWritable) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: OnoteSpace.x9),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Expanded(child: AppText('Your flows', style: OnoteType.display)),
          if (app.flashcardsWritable)
            FilledButton.icon(
                key: const ValueKey('create-flow'),
                icon: const Icon(Icons.add, size: OnoteIcon.md),
                label: const AppText('Create flow'),
                onPressed: () async {
                  if (await showFlowEditor(context, app)) onChanged();
                }),
        ]),
        const SizedBox(height: OnoteSpace.x6),
        LayoutBuilder(builder: (context, c) {
          final w = c.maxWidth;
          final cols = w >= 760 ? 3 : (w >= 460 ? 2 : 1);
          final tile = (w - (cols - 1) * OnoteSpace.x7) / cols;
          return Wrap(spacing: OnoteSpace.x7, runSpacing: OnoteSpace.x7, children: [
            for (final f in flows)
              SizedBox(
                  width: tile,
                  child: _FlowTile(
                      key: ValueKey('flow-${f.id}'),
                      app: app,
                      flow: f,
                      rounds: [
                        for (final r in rounds)
                          if (r.parentId == f.id) r
                      ],
                      onStart: onStart,
                      onChanged: onChanged)),
          ]);
        }),
      ]),
    );
  }
}

class _FlowTile extends StatelessWidget {
  const _FlowTile(
      {super.key,
      required this.app,
      required this.flow,
      required this.rounds,
      required this.onStart,
      required this.onChanged});
  final AppState app;
  final StudyFlow flow;
  final List<SavedSession> rounds;
  final void Function(StudyFlow, StudyMode) onStart;
  final VoidCallback onChanged;

  void _say(BuildContext context, String key) => ScaffoldMessenger.of(context)
      .showToast(SnackBar(content: Text(tr(context, key))));

  Future<bool> _confirm(BuildContext context,
      {required String title,
      required String ok,
      bool danger = false}) async {
    final yes = await showOnoteDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: AppText(title),
        content: const SizedBox(
            width: 360,
            child: AppText(
                'The current card copy and all rounds of this flow will be removed. Your original cards are kept.')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const AppText('Cancel')),
          FilledButton(
              style: danger
                  ? FilledButton.styleFrom(
                      backgroundColor: Theme.of(ctx).colorScheme.error,
                      foregroundColor: Theme.of(ctx).colorScheme.onError)
                  : null,
              onPressed: () => Navigator.pop(ctx, true),
              child: AppText(ok)),
        ],
      ),
    );
    return yes == true;
  }

  Future<void> _reshuffle(BuildContext context) async {
    // Only a started round has progress to lose.
    if (rounds.any((r) => r.session.progress > 0)) {
      if (!await _confirm(context,
          title: 'Replace selection?', ok: 'Replace')) {
        return;
      }
    }
    if (!context.mounted) return;
    try {
      app.flows.renew(flow);
    } on StudyException catch (e) {
      _say(context, e.message);
    }
    onChanged();
  }

  Future<void> _delete(BuildContext context) async {
    if (!await _confirm(context,
        title: 'Delete flow?', ok: 'Delete', danger: true)) {
      return;
    }
    app.flows.delete(flow);
    if (context.mounted) _say(context, 'Deleted.');
    onChanged();
  }

  String _subtitle(BuildContext context) {
    final n = tr(context, '{n} cards').replaceAll('{n}', '${flow.cards.length}');
    final next = flow.nextRun;
    if (next == null) return n;
    final d = DateTime.fromMillisecondsSinceEpoch(next);
    final l = MaterialLocalizations.of(context);
    return '$n · ${l.formatShortDate(d)} ${l.formatTimeOfDay(TimeOfDay.fromDateTime(d))}';
  }

  @override
  Widget build(BuildContext context) {
    final s = context.surfaces;
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(OnoteSpace.x6),
      decoration: BoxDecoration(
          color: s.raised,
          borderRadius: OnoteRadius.xlAll,
          border: Border.all(color: s.border)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
                color: scheme.primary
                    .withValues(alpha: OnoteAlpha.selectedStrong),
                borderRadius: OnoteRadius.lgAll),
            child: Icon(Icons.shuffle, size: OnoteIcon.lg, color: scheme.primary),
          ),
          const SizedBox(width: OnoteSpace.x5),
          Expanded(
              child: Text(flow.name,
                  style: OnoteType.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis)),
          if (app.flashcardsWritable)
            IconButton(
                key: ValueKey('flow-edit-${flow.id}'),
                tooltip: tr(context, 'Edit {name}').replaceAll('{name}', flow.name),
                icon: const Icon(Icons.settings_outlined, size: OnoteIcon.lg),
                onPressed: () async {
                  if (await showFlowEditor(context, app, flow: flow)) {
                    onChanged();
                  }
                }),
        ]),
        const SizedBox(height: OnoteSpace.x4),
        Text(_subtitle(context),
            style: OnoteType.small.copyWith(color: s.textSecondary)),
        if (flow.error != null) ...[
          const SizedBox(height: OnoteSpace.x3),
          Text(tr(context, flow.error!),
              key: ValueKey('flow-error-${flow.id}'),
              style: OnoteType.small.copyWith(color: scheme.error)),
        ],
        const SizedBox(height: OnoteSpace.x5),
        Wrap(spacing: OnoteSpace.x3, runSpacing: OnoteSpace.x3, children: [
          for (final mode in flowModes)
            OutlinedButton.icon(
              key: ValueKey('flow-${flow.id}-${mode.name}'),
              icon: Icon(studyModeIcons[mode]!, size: OnoteIcon.md),
              label: AppText(studyModeLabels[mode]!),
              onPressed: flow.cards.isEmpty ? null : () => onStart(flow, mode),
            ),
        ]),
        if (app.flashcardsWritable) ...[
          const SizedBox(height: OnoteSpace.x4),
          Row(children: [
            TextButton.icon(
                key: ValueKey('flow-reshuffle-${flow.id}'),
                icon: const Icon(Icons.shuffle, size: OnoteIcon.md),
                label: const AppText('Reshuffle'),
                onPressed: () => _reshuffle(context)),
            const Spacer(),
            IconButton(
                key: ValueKey('flow-delete-${flow.id}'),
                tooltip:
                    tr(context, 'Delete {name}').replaceAll('{name}', flow.name),
                icon: const Icon(Icons.delete_outline, size: OnoteIcon.lg),
                onPressed: () => _delete(context)),
          ]),
        ],
      ]),
    );
  }
}
