// Dialog to create or change a flow: name, number of cards, sources (any
// folders, card sets and single cards of any notebook), renewal schedule and
// study direction.
import 'package:flutter/material.dart';

import '../../l10n/app_strings.dart';
import '../../state/app_state.dart';
import '../../theme/tokens.dart';
import '../../ui/roomy_buttons.dart';
import '../../ui/text_context_menu.dart';
import '../flashcard_store.dart';
import '../flow_schedule.dart';
import '../flow_selection.dart';
import '../flow_store.dart';
import '../learning.dart';

/// Opens the editor; true when a flow was saved.
Future<bool> showFlowEditor(BuildContext context, AppState app,
    {StudyFlow? flow}) async {
  final saved = await showRoomyDialog<bool>(
      context: context, builder: (_) => FlowEditor(app: app, flow: flow));
  return saved == true;
}

class FlowEditor extends StatefulWidget {
  const FlowEditor({super.key, required this.app, this.flow});
  final AppState app;
  final StudyFlow? flow;
  @override
  State<FlowEditor> createState() => _FlowEditorState();
}

const _weekdays = [
  'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'
];

class _FlowEditorState extends State<FlowEditor> {
  late final _name = TextEditingController(text: widget.flow?.name ?? '');
  late final _count =
      TextEditingController(text: '${widget.flow?.count ?? 20}');
  late List<FlowSource> _sources = [...?widget.flow?.sources];
  late FlowSchedule? _schedule = widget.flow?.schedule;
  late StudyDirection _direction = StudySettings.fromJson(
          widget.flow?.settings, widget.app.flashcardDefaults)
      .direction;
  String? _error;

  FlashcardStore get store => widget.app.flashcards;

  @override
  void dispose() {
    _name.dispose();
    _count.dispose();
    super.dispose();
  }

  bool _has(FlowSource s) => _sources.contains(s);

  void _toggle(FlowSource s) => setState(() {
        _error = null;
        _sources = _has(s)
            ? [for (final x in _sources) if (x != s) x]
            : [..._sources, s];
      });

  FlowSchedule _fresh(FlowFrequency f) => FlowSchedule(
      frequency: f,
      time: '09:00',
      day: 1,
      timeZone: DateTime.now().timeZoneName);

  Future<void> _pickTime() async {
    final parts = _schedule!.time.split(':');
    final t = await showTimePicker(
        context: context,
        initialTime:
            TimeOfDay(hour: int.parse(parts[0]), minute: int.parse(parts[1])));
    if (t == null || !mounted) return;
    setState(() => _schedule = _schedule!.copyWith(
        time:
            '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}'));
  }

  Future<void> _save() async {
    final count = int.tryParse(_count.text.trim());
    if (count == null || count < 1 || count > 5000) {
      setState(() => _error = 'Choose 1 to 5,000 cards.');
      return;
    }
    final old = widget.flow;
    if (old != null) {
      final ok = await showRoomyDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const AppText('Replace selection?'),
          content: const SizedBox(
              width: 360,
              child: AppText(
                  'The current card copy and all rounds of this flow will be removed. Your original cards are kept.')),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const AppText('Cancel')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const AppText('Replace')),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    final defaults = widget.app.flashcardDefaults;
    final settings = StudySettings.fromJson(old?.settings, defaults)
        .copyWith(direction: _direction)
        .overridesTo(defaults);
    try {
      final flows = widget.app.flows;
      if (old == null) {
        flows.create(
            name: _name.text,
            count: count,
            sources: _sources,
            schedule: _schedule,
            settings: settings);
      } else {
        flows.update(old,
            name: _name.text,
            count: count,
            sources: _sources,
            schedule: _schedule,
            settings: settings);
      }
      if (mounted) Navigator.pop(context, true);
    } on StudyException catch (e) {
      if (mounted) setState(() => _error = e.localized((s) => s));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.surfaces;
    final pool = widget.app.flows.pool(_sources).length;
    return AlertDialog(
      title: AppText(widget.flow == null ? 'Create flow' : 'Edit flow',
          style: OnoteType.headline),
      content: SizedBox(
        width: OnoteSize.dialogFormWidth + OnoteSpace.x9,
        child: SingleChildScrollView(
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  key: const ValueKey('flow-name'),
                  contextMenuBuilder: onoteDefaultTextContextMenu,
                  controller: _name,
                  autofocus: true,
                  maxLength: 120,
                  decoration: InputDecoration(labelText: tr(context, 'Name')),
                ),
                const SizedBox(height: OnoteSpace.x6),
                TextField(
                  key: const ValueKey('flow-count'),
                  contextMenuBuilder: onoteDefaultTextContextMenu,
                  controller: _count,
                  keyboardType: TextInputType.number,
                  decoration:
                      InputDecoration(labelText: tr(context, 'Number of cards')),
                ),
                const SizedBox(height: OnoteSpace.x8),
                Text(
                    tr(context, 'Sources · {n} cards')
                        .replaceAll('{n}', '$pool'),
                    style: OnoteType.uiStrong),
                const SizedBox(height: OnoteSpace.x5),
                Container(
                  constraints: const BoxConstraints(maxHeight: 260),
                  decoration: BoxDecoration(
                      border: Border.all(color: s.border),
                      borderRadius: OnoteRadius.lgAll),
                  child: SingleChildScrollView(
                    child: Column(children: [
                      for (final nb in widget.app.notebooks)
                        _book(context, nb.id, nb.title),
                    ]),
                  ),
                ),
                const SizedBox(height: OnoteSpace.x8),
                _scheduleFields(context),
                const SizedBox(height: OnoteSpace.x6),
                DropdownButtonFormField<StudyDirection>(
                  initialValue: _direction,
                  isExpanded: true,
                  decoration:
                      InputDecoration(labelText: tr(context, 'Study direction')),
                  items: [
                    for (final (d, label) in [
                      (StudyDirection.front, 'Front → back'),
                      (StudyDirection.back, 'Back → front'),
                      (StudyDirection.random, 'Both directions mixed'),
                    ])
                      DropdownMenuItem(value: d, child: AppText(label)),
                  ],
                  onChanged: (d) =>
                      setState(() => _direction = d ?? _direction),
                ),
                if (_error != null) ...[
                  const SizedBox(height: OnoteSpace.x5),
                  Text(tr(context, _error!),
                      key: const ValueKey('flow-error'),
                      style: OnoteType.small
                          .copyWith(color: Theme.of(context).colorScheme.error)),
                ],
              ]),
        ),
      ),
      actionsPadding: const EdgeInsets.fromLTRB(
          OnoteSpace.x9, OnoteSpace.x3, OnoteSpace.x9, OnoteSpace.x8),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const AppText('Cancel')),
        FilledButton(
            key: const ValueKey('flow-save'),
            onPressed: _save,
            child: const AppText('Save')),
      ],
    );
  }

  Widget _scheduleFields(BuildContext context) {
    final s = context.surfaces;
    final plan = _schedule;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      DropdownButtonFormField<String>(
        key: const ValueKey('flow-renewal'),
        initialValue: plan?.frequency.name ?? 'manual',
        isExpanded: true,
        decoration: InputDecoration(labelText: tr(context, 'Renewal')),
        items: [
          for (final (v, label) in [
            ('manual', 'Manual only'),
            ('daily', 'Daily'),
            ('weekly', 'Weekly'),
            ('monthly', 'Monthly'),
          ])
            DropdownMenuItem(value: v, child: AppText(label)),
        ],
        onChanged: (v) => setState(() {
          if (v == null || v == 'manual') {
            _schedule = null;
          } else {
            final f = FlowFrequency.values.firstWhere((f) => f.name == v);
            _schedule = plan == null
                ? _fresh(f)
                : plan.copyWith(frequency: f, day: 1);
          }
        }),
      ),
      if (plan != null) ...[
        const SizedBox(height: OnoteSpace.x6),
        Row(children: [
          OutlinedButton.icon(
              icon: const Icon(Icons.schedule, size: OnoteIcon.md),
              label: Text('${tr(context, 'Time')}: ${plan.time}'),
              onPressed: _pickTime),
          const SizedBox(width: OnoteSpace.x5),
          if (plan.frequency == FlowFrequency.weekly)
            Expanded(
              child: DropdownButtonFormField<int>(
                initialValue: plan.day,
                isExpanded: true,
                decoration: InputDecoration(labelText: tr(context, 'Weekday')),
                items: [
                  for (var i = 0; i < 7; i++)
                    DropdownMenuItem(value: i + 1, child: AppText(_weekdays[i])),
                ],
                onChanged: (d) => setState(
                    () => _schedule = plan.copyWith(day: d ?? plan.day)),
              ),
            ),
          if (plan.frequency == FlowFrequency.monthly)
            Expanded(
              child: DropdownButtonFormField<int>(
                initialValue: plan.day,
                isExpanded: true,
                decoration:
                    InputDecoration(labelText: tr(context, 'Day of month')),
                items: [
                  for (var d = 1; d <= 31; d++)
                    DropdownMenuItem(value: d, child: Text('$d')),
                ],
                onChanged: (d) => setState(
                    () => _schedule = plan.copyWith(day: d ?? plan.day)),
              ),
            ),
        ]),
        const SizedBox(height: OnoteSpace.x2),
        Text('${tr(context, 'Time zone')}: ${plan.timeZone}',
            style: OnoteType.caption.copyWith(color: s.textSecondary)),
      ],
    ]);
  }

  // ── Source tree ───────────────────────────────────────────────────────

  Widget _book(BuildContext context, String nb, String title) {
    final items = store.all(nb);
    final byId = {for (final i in items) i.id: i};
    String path(FlashcardItem i) {
      final names = <String>[];
      String? cur = i.id;
      final seen = <String>{};
      while (cur != null && seen.add(cur)) {
        final it = byId[cur];
        if (it == null) break;
        names.insert(0, it.name);
        cur = it.parentId;
      }
      return names.join(' / ');
    }

    final folders = items.where((i) => i.isFolder).toList();
    final decks = items.where((i) => !i.isFolder).toList();
    FlowSource src(FlowSourceKind k, String id, {String? deck}) => FlowSource(
        kind: k, notebookId: nb, itemId: id, deckId: deck);
    return ExpansionTile(
      key: PageStorageKey('flow-book-$nb'),
      maintainState: false,
      leading: const Icon(Icons.menu_book_outlined, size: OnoteIcon.md),
      title: Text(title, style: OnoteType.ui),
      children: [
        for (final f in folders)
          CheckboxListTile(
            dense: true,
            controlAffinity: ListTileControlAffinity.leading,
            value: _has(src(FlowSourceKind.folder, f.id)),
            onChanged: (_) => _toggle(src(FlowSourceKind.folder, f.id)),
            title: Text(
                tr(context, '{path} (with subfolders)')
                    .replaceAll('{path}', path(f)),
                style: OnoteType.ui),
          ),
        for (final d in decks)
          ExpansionTile(
            key: PageStorageKey('flow-deck-${d.id}'),
            maintainState: false,
            tilePadding: const EdgeInsets.only(left: OnoteSpace.x7),
            title: Text(
                '${path(d)} · ${tr(context, '{n} cards').replaceAll('{n}', '${d.cards.length}')}',
                style: OnoteType.ui),
            children: [
              CheckboxListTile(
                dense: true,
                controlAffinity: ListTileControlAffinity.leading,
                value: _has(src(FlowSourceKind.deck, d.id)),
                onChanged: (_) => _toggle(src(FlowSourceKind.deck, d.id)),
                title: const AppText('Whole deck'),
              ),
              for (final c in d.cards)
                CheckboxListTile(
                  dense: true,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: _has(src(FlowSourceKind.card, c.id, deck: d.id)),
                  onChanged: (_) =>
                      _toggle(src(FlowSourceKind.card, c.id, deck: d.id)),
                  title: Text('${c.front} → ${c.back}',
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
            ],
          ),
      ],
    );
  }
}
