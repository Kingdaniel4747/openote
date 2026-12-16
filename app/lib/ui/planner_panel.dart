/// Calendar overview, day lists and inline homework editing in the right panel.
library;

import 'text_context_menu.dart';
import 'package:flutter/material.dart';

import '../planner/agenda.dart';
import '../planner/alerts.dart';
import '../planner/reminders.dart';
import '../planner/undated_entry.dart';
import '../l10n/app_strings.dart';
import '../state/app_state.dart';
import '../state/planner_state.dart';
import '../theme/onote_theme.dart';
import 'month_grid.dart';
import 'side_panel.dart';
import 'planner_format.dart';
import '../theme/tokens.dart';
import 'onote_dialog.dart';
import 'planner_entry_editor.dart';

class PlannerPanel extends StatefulWidget {
  const PlannerPanel({super.key, required this.app});
  final AppState app;

  @override
  State<PlannerPanel> createState() => _PlannerPanelState();
}

class _PlannerPanelState extends State<PlannerPanel> {
  AppState get app => widget.app;
  PlannerState get planner => app.planner;

  /// Which day the grid has selected, if any. Null means "no day picked" and
  /// the agenda below shows everything.
  DateTime? _pickedDay;
  int _calendarReset = 0;
  Offset? _rowPressPosition;
  final _drafts = <String, PlannerEntryDraft>{};
  PlannerEntryDraft? _draft;
  Reminder? _editing;
  bool _showForm = false;
  int _entryRevision = 0;

  void _beginEntry(DateTime day, {Reminder? editing}) {
    final key = '${day.year}-${day.month}-${day.day}';
    setState(() {
      _pickedDay = DateUtils.dateOnly(day);
      _editing = editing;
      _showForm = true;
      _entryRevision++;
      if (editing == null) {
        _draft = _drafts.putIfAbsent(
            key,
            () => PlannerEntryDraft(
                notebookId: app.notebookId, pageId: app.pageId));
      } else {
        final separator = editing.text.indexOf(' — ');
        _draft = _drafts.putIfAbsent(
            'entry:${editing.id}',
            () => PlannerEntryDraft(
                  title: separator < 0
                      ? editing.text
                      : editing.text.substring(0, separator),
                  notes: separator < 0
                      ? ''
                      : editing.text.substring(separator + 3),
                  category: editing.category,
                  color: editing.color ?? 'purple',
                  linkPage: editing.pageId != null,
                  notebookId: editing.notebookId ??
                      (editing.pageId == null ? app.notebookId : null),
                  pageId: editing.pageId ?? app.pageId,
                ));
      }
    });
  }

  void _saveEntry() {
    final draft = _draft!;
    if (draft.title.trim().isEmpty || _pickedDay == null) return;
    final text = draft.notes.trim().isEmpty
        ? draft.title.trim()
        : '${draft.title.trim()} — ${draft.notes.trim()}';
    final editing = _editing;
    if (editing == null) {
      planner.reminders.add(
          text: text,
          at: _pickedDay!,
          allDay: true,
          category: draft.category,
          color: draft.color,
          notebookId: draft.linkPage ? draft.notebookId : null,
          pageId: draft.linkPage ? draft.pageId : null);
      final day = _pickedDay!;
      _drafts.remove('${day.year}-${day.month}-${day.day}');
    } else {
      planner.reminders.update(editing.id,
          text: text,
          at: editing.at,
          allDay: editing.allDay,
          category: draft.category,
          color: draft.color,
          notebookId: draft.linkPage ? draft.notebookId : null,
          pageId: draft.linkPage ? draft.pageId : null);
      _drafts.remove('entry:${editing.id}');
    }
    setState(() {
      _showForm = false;
      _editing = null;
      _draft = null;
    });
  }

  void _cancelEntry() {
    final day = _pickedDay;
    if (_editing == null && day != null) {
      _drafts.remove('${day.year}-${day.month}-${day.day}');
    }
    if (_editing != null) _drafts.remove('entry:${_editing!.id}');
    setState(() {
      _showForm = false;
      _editing = null;
      _draft = null;
    });
  }

  void _resetCalendar() {
    setState(() {
      _pickedDay = null;
      _showForm = false;
      _calendarReset++;
    });
  }

  void _pickCalendarDay(DateTime day) => _beginEntry(day);

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final sections = planner.sections(now: now);

    return TapRegion(
      onTapOutside: (event) {
        final render = app.canvasKey.currentContext?.findRenderObject();
        if (render is! RenderBox) return;
        final local = render.globalToLocal(event.position);
        if ((Offset.zero & render.size).contains(local)) _resetCalendar();
      },
      child: SidePanel(
        title: tr(context, SidePanelKind.planner.label),
        icon: Icons.event_note_outlined,
        onClose: app.closePanel,
        actions: [
          IconButton(
              icon: const Icon(Icons.today_outlined, size: OnoteIcon.sm),
              tooltip: tr(context, 'Current month'),
              onPressed: _resetCalendar)
        ],
        // The alerts sit in the banner slot, above the scroll region, because a
        // reminder you have to scroll to find has not reminded you.
        banner: _pickedDay == null && planner.pendingAlerts.isNotEmpty
            ? _alerts(context)
            : null,
        footer: !_showForm
            ? null
            : Padding(
                padding: const EdgeInsets.all(OnoteSpace.x5),
                child: Row(children: [
                  Expanded(
                      child: TextButton(
                          style: TextButton.styleFrom(
                              minimumSize: const Size(0, 44)),
                          onPressed: _cancelEntry,
                          child: const AppText('Cancel'))),
                  const SizedBox(width: OnoteSpace.x5),
                  Expanded(
                      child: FilledButton(
                          style: FilledButton.styleFrom(
                              minimumSize: const Size(0, 44)),
                          onPressed: _draft?.title.trim().isNotEmpty == true
                              ? _saveEntry
                              : null,
                          child: const AppText('Save'))),
                ]),
              ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            MonthGrid(
              key: ValueKey(_calendarReset),
              planner: planner,
              now: now,
              selected: _pickedDay,
              onPick: _pickCalendarDay,
            ),
            const Divider(height: 1),
            Expanded(
              child: _pickedDay != null
                  ? _dayList(context, _pickedDay!, now)
                  : _agendaList(context, sections, now),
            ),
          ],
        ),
      ),
    );
  }

  // ── The catch-up list (v0.5 §1) ──────────────────────────────────────
  //
  // A desktop app that is not running cannot interrupt you. Pretending
  // otherwise is the worst outcome — a student who trusts a reminder that never
  // arrives is worse off than one who never set it — so a reminder that came
  // due while Openote was closed is a first-class state, said out loud.

  Widget _alerts(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final alerts = planner.pendingAlerts;
    final away = planner.alertsWereMissed;
    return Container(
      margin: const EdgeInsets.fromLTRB(10, 4, 10, 8),
      padding: const EdgeInsets.fromLTRB(10, 8, 6, 8),
      decoration: BoxDecoration(
        color: scheme.primary.withValues(alpha: .10),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: scheme.primary.withValues(alpha: .35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(Icons.notifications_active_outlined,
                size: 16, color: scheme.primary),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                away
                    ? '${alerts.length} reminder${alerts.length == 1 ? '' : 's'} '
                        'while you were away'
                    : alerts.length == 1
                        ? 'Reminder'
                        : '${alerts.length} reminders',
                style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: scheme.primary),
              ),
            ),
            IconButton(
              icon: const Icon(Icons.done_all, size: 16),
              visualDensity: VisualDensity.compact,
              tooltip: 'Done with all of these',
              // **Dismisses, rather than merely hiding.** This button used to
              // call `clearAlerts`, which emptied the on-screen list and left
              // every reminder live — so the badge stayed lit, the row stayed
              // in the agenda below, and the button read as broken.
              onPressed: planner.dismissAllAlerts,
            ),
          ]),
          for (final r in alerts)
            Padding(
              padding: const EdgeInsets.only(top: 4, right: 4),
              child:
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(
                  child: Text(
                      planner.reminders.byId(r.id)?.allDay == true
                          ? r.title.split(' — ').first
                          : '${r.title}  ·  ${formatClock(r.at)}',
                      style: const TextStyle(fontSize: 12, height: 1.35)),
                ),
                if (r.source == AlertSource.reminder &&
                    planner.reminders.byId(r.id)?.allDay != true)
                  _SnoozeButton(
                    // Measured from now, not from the reminder's own time —
                    // snoozing something that came due yesterday "by ten
                    // minutes" must land ten minutes from now, or it fires
                    // again on the next tick and Snooze appears broken.
                    onSnooze: (d) => planner.snoozeAlert(r.id, d),
                  ),
                IconButton(
                  icon: const Icon(Icons.done, size: 16),
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                      minWidth: OnoteSize.hitTarget,
                      minHeight: OnoteSize.hitTarget),
                  tooltip: 'Done',
                  onPressed: () => planner.dismissAlert(r.id),
                ),
              ]),
            ),
        ],
      ),
    );
  }

  // ── The agenda ───────────────────────────────────────────────────────

  Widget _agendaList(
      BuildContext context, List<AgendaSection> sections, DateTime now) {
    if (sections.isEmpty && planner.undatedEntries.isEmpty) {
      return _empty(context, now);
    }
    return ListView(
      padding: const EdgeInsets.only(bottom: 10),
      children: [
        if (planner.undatedEntries.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
            child: AppText('Without a date',
                style: TextStyle(
                    fontSize: 11, color: context.surfaces.textSecondary)),
          ),
          for (final entry in planner.undatedEntries)
            Material(
              type: MaterialType.transparency,
              child: ListTile(
                key: ValueKey(entry.id),
                dense: true,
                contentPadding: const EdgeInsets.only(left: 4, right: 4),
                leading: entry.category == 'exam'
                    ? const Icon(Icons.flag_outlined)
                    : Checkbox(
                        value: entry.done,
                        onChanged: (done) =>
                            planner.updateUndatedEntry(entry.id, done: done),
                      ),
                title: Text(entry.text.split(' — ').first,
                    style: TextStyle(
                        fontSize: 13,
                        decoration:
                            entry.done ? TextDecoration.lineThrough : null)),
                onTap: () => _editUndatedEntry(entry),
                trailing: IconButton(
                  icon: const Icon(Icons.delete_outline, size: 16),
                  tooltip: tr(context, 'Delete'),
                  onPressed: () => planner.removeUndatedEntry(entry.id),
                ),
              ),
            ),
          const Divider(height: 1),
        ],
        for (final it in [
          for (final section in sections) ...section.items,
        ])
          if (!_isPastDay(it.when, now)) _row(context, it, now),
      ],
    );
  }

  Widget _dayList(BuildContext context, DateTime day, DateTime now) {
    final items = planner.itemsOn(day, now: now);
    final draft = _draft;
    return Column(children: [
      Padding(
          padding: const EdgeInsets.symmetric(horizontal: OnoteSpace.x5),
          child: Row(children: [
            Expanded(
                child: Text(
                    MaterialLocalizations.of(context).formatMediumDate(day),
                    style: OnoteType.uiStrong)),
            TextButton(
                onPressed: () => setState(() {
                      _pickedDay = null;
                      _showForm = false;
                    }),
                child: const AppText('Show all')),
          ])),
      Expanded(
          child: ListView(
        key: ValueKey('planner-day-${day.toIso8601String()}-$_entryRevision'),
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
        children: [
          const SizedBox(height: OnoteSpace.x5),
          const AppText('Entries for this day', style: OnoteType.uiStrong),
          const SizedBox(height: OnoteSpace.x4),
          if (items.isEmpty)
            const AppText('Nothing planned for this day.',
                style: OnoteType.small),
          if (_editing == null || !_showForm)
            for (final item in items) _row(context, item, now),
          if (_showForm && draft != null)
            PlannerEntryEditor(
              key: ObjectKey(draft),
              draft: draft,
              editing: _editing != null,
              autofocus: _editing == null && items.isEmpty,
              pageTitle: app.node(draft.pageId)?.title,
              onOpenPage: () async {
                final problem = await app.openPlannerTarget(
                    targetNotebookId: draft.notebookId,
                    targetPageId: draft.pageId);
                if (problem != null && context.mounted) {
                  ScaffoldMessenger.of(context)
                      .showSnackBar(SnackBar(content: Text(problem)));
                }
              },
              onSave: _saveEntry,
              onChanged: () => setState(() {}),
            )
          else
            OutlinedButton.icon(
                onPressed: () => _beginEntry(day),
                icon: const Icon(Icons.add, size: 16),
                label: const AppText('New homework')),
        ],
      )),
    ]);
  }

  bool _isPastDay(DateTime day, DateTime now) =>
      DateTime(day.year, day.month, day.day)
          .isBefore(DateTime(now.year, now.month, now.day));

  Widget _row(BuildContext context, DatedItem it, DateTime now) {
    return InkWell(
      onTap: () {
        final reminder =
            planner.reminders.byId(PlannerState.reminderIdOf(it) ?? '');
        if (reminder != null) {
          _beginEntry(it.when, editing: reminder);
        } else {
          _open(it);
        }
      },
      onTapDown: (details) => _rowPressPosition = details.globalPosition,
      onLongPress: () =>
          _rowMenu(it, _rowPressPosition ?? Offset.zero, DateTime.now()),
      onSecondaryTapDown: (d) => _rowMenu(it, d.globalPosition, now),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 5, 10, 5),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _leading(it),
          const SizedBox(width: 7),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                    it.kind == DatedKind.reminder
                        ? it.title.split(' — ').first
                        : it.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 13,
                        height: 1.3,
                        decoration: it.done ? TextDecoration.lineThrough : null,
                        color:
                            it.done ? context.surfaces.textSecondary : null)),
              ],
            ),
          ),
          // A visible way to be finished with a reminder.
          //
          // Delete has always been on the right-click menu, and that was not
          // enough: nobody right-clicks a list they have just been shown, so
          // the honest report was "there is no way to dismiss one". A task has
          // its checkbox and an exam has a date managed in the calendar;
          // a reminder had neither, which made it the one row
          // type you could not get rid of without knowing a secret.
          if (it.kind == DatedKind.reminder)
            Padding(
              padding: const EdgeInsets.only(left: 2),
              child: IconButton(
                icon: const Icon(Icons.check, size: OnoteIcon.sm),
                tooltip: 'Done with this reminder',
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(
                    minWidth: OnoteSize.hitTarget,
                    minHeight: OnoteSize.hitTarget),
                onPressed: () {
                  final id = PlannerState.reminderIdOf(it);
                  if (id != null) planner.reminders.dismiss(id);
                },
              ),
            ),
        ]),
      ),
    );
  }

  /// The leading control: a real checkbox for a task (ticking it here must tick
  /// it in the note — the agenda is a lens, so there is only one truth), an
  /// icon for everything else.
  Widget _leading(DatedItem it) {
    if (it.kind == DatedKind.task) {
      return SizedBox(
        width: 16,
        height: 18,
        child: Checkbox(
          value: it.done,
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          // Ticks in place, on whatever page the task lives on. Navigating
          // there first would yank the reader away for a checkbox — and worse,
          // `selectPage` reloads the block list, so the tick made in the same
          // turn was discarded by the load that followed it.
          onChanged: (v) {
            if (it.pageId == null || it.blockId == null || it.line == null) {
              return;
            }
            app.setTagCheckedOn(it.pageId!, it.blockId!, it.line!, v ?? false);
          },
        ),
      );
    }
    final (icon, colour) = switch (it.kind) {
      DatedKind.exam => (Icons.flag_outlined, OnoteColors.ink500),
      DatedKind.reminder => (
          switch (planner.reminders
              .byId(PlannerState.reminderIdOf(it) ?? '')
              ?.category) {
            'homework' => Icons.menu_book_outlined,
            'exam' => Icons.flag_outlined,
            _ => Icons.add_task_outlined,
          },
          OnoteColors.ink500
        ),
      DatedKind.event => (Icons.schedule, context.surfaces.textSecondary),
      DatedKind.task => (
          Icons.check_box_outline_blank,
          context.surfaces.textSecondary
        ),
    };
    final reminder =
        planner.reminders.byId(PlannerState.reminderIdOf(it) ?? '');
    return Padding(
      padding: const EdgeInsets.only(top: 1),
      child: Icon(icon,
          size: 16, color: plannerEntryColors[reminder?.color] ?? colour),
    );
  }

  Widget _empty(BuildContext context, DateTime now) => const SizedBox.shrink();

  // ── Footer ───────────────────────────────────────────────────────────

  // ── Actions ──────────────────────────────────────────────────────────

  Future<void> _open(DatedItem it) async {
    try {
      final problem = await app.openPlannerTarget(
        targetNotebookId: it.notebookId,
        targetPageId: it.pageId,
        targetSectionId: PlannerState.examSectionOf(it),
      );
      if (problem != null && mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(problem)));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text(
              'The linked notebook could not be opened. Check that its file is available.'),
        ));
      }
    }
  }

  Future<void> _edit(DatedItem it, DateTime now) async {
    if (it.kind == DatedKind.reminder) {
      final reminder =
          planner.reminders.byId(PlannerState.reminderIdOf(it) ?? '');
      if (reminder != null) _beginEntry(it.when, editing: reminder);
    } else if (it.kind == DatedKind.exam) {
      final section = PlannerState.examSectionOf(it);
      if (section != null) {
        final day = await showDatePicker(
          context: context,
          initialDate: it.when,
          firstDate: DateTime(1900),
          lastDate: DateTime(DateTime.now().year + 5, 12, 31),
        );
        if (day != null) {
          app.study.setExamDate(section, day);
          app.study.setExamTime(section, null);
        }
      }
    } else if (it.kind == DatedKind.task) {
      _open(it);
    }
  }

  /// The row's context menu. Anchored on the tap point, so it opens where the
  /// pointer is rather than where the panel is.
  ///
  /// Uses the State's own `context` throughout — paired with `mounted`, which
  /// is the State's flag. Passing a captured `BuildContext` across the await
  /// and then checking `mounted` checks the wrong thing.
  Future<void> _rowMenu(DatedItem it, Offset at, DateTime now) async {
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
          at & const Size(1, 1), Offset.zero & overlay.size),
      items: [
        if (planner.canRedate(it)) ...[
          const PopupMenuItem(value: 'edit', child: Text('Edit')),
          const PopupMenuItem(value: 'delete', child: Text('Delete')),
        ] else
          // Said, not hidden. A calendar row with no menu at all reads as a
          // bug; a menu that explains why it cannot be edited is the answer to
          // "Openote never writes to anyone's calendar".
          const PopupMenuItem(
            enabled: false,
            child: Text('From your calendar — read-only',
                style: TextStyle(fontSize: 12)),
          ),
      ],
    );
    if (choice == null || !mounted) return;
    switch (choice) {
      case 'edit':
        await _edit(it, now);
      case 'delete':
        planner.redate(it, null);
    }
  }

  Future<void> _editUndatedEntry(UndatedEntry entry) async {
    await _addReminder(DateTime.now(),
        withoutDate: true,
        homework: entry.category == 'homework',
        exam: entry.category == 'exam',
        undatedEditing: entry);
  }

  Future<void> _addReminder(
    DateTime now, {
    DateTime? initialDay,
    bool homework = false,
    bool exam = false,
    Reminder? editing,
    bool withoutDate = false,
    UndatedEntry? undatedEditing,
  }) async {
    final r = await showOnoteDialog<
        ({String text, String subject, DateTime at, bool openPage})>(
      context: context,
      builder: (ctx) => _ReminderDialog(
        now: now,
        initialDay: initialDay,
        homework: homework,
        exam: exam,
        editing: editing,
        withoutDate: withoutDate,
        undatedEditing: undatedEditing,
      ),
    );
    if (r == null || !mounted) return;
    final page = app.nodes.where((n) => n.id == app.pageId).firstOrNull;
    // Attached to the open page when there is one, free-standing when there
    // isn't. v0.5 §7 left that an open decision; allowing it is the resolution,
    // because "call the tutor at 3" belongs to no page and refusing it means
    // the student simply loses the reminder rather than filing it better.
    final title = r.subject.isEmpty
        ? r.text
        : r.text.isEmpty
            ? r.subject
            : '${r.subject} — ${r.text}';
    if (undatedEditing != null) {
      planner.updateUndatedEntry(undatedEditing.id, text: title);
      _resetCalendar();
      return;
    }
    if (editing != null) {
      planner.reminders.update(editing.id,
          text: title,
          at: r.at,
          category: editing.category,
          allDay: true,
          notebookId: r.openPage
              ? (editing.pageId != null ? editing.notebookId : app.notebookId)
              : null,
          pageId: r.openPage ? (editing.pageId ?? page?.id) : null);
    } else {
      planner.reminders.add(
        text: title,
        at: r.at,
        allDay: true,
        category: exam
            ? 'exam'
            : homework
                ? 'homework'
                : 'todo',
        notebookId: r.openPage && page != null ? app.notebookId : null,
        pageId: r.openPage ? page?.id : null,
      );
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Entry saved for ${formatDayFull(r.at)}.')));
  }
}

/// Snooze, offered on the alert itself.
///
/// A nudge you cannot postpone is one you dismiss and forget, which is the
/// failure mode that makes people turn reminders off.
class _SnoozeButton extends StatelessWidget {
  const _SnoozeButton({required this.onSnooze});
  final void Function(Duration) onSnooze;

  @override
  Widget build(BuildContext context) => PopupMenuButton<int>(
        tooltip: 'Snooze',
        padding: EdgeInsets.zero,
        iconSize: 14,
        icon: const Icon(Icons.snooze, size: 16),
        onSelected: (m) => onSnooze(Duration(minutes: m)),
        itemBuilder: (_) => const [
          PopupMenuItem(value: 10, child: Text('10 minutes')),
          PopupMenuItem(value: 60, child: Text('An hour')),
          PopupMenuItem(value: 60 * 3, child: Text('This evening (3 hours)')),
          PopupMenuItem(value: 60 * 24, child: Text('Tomorrow')),
        ],
      );
}

/// Edit a calendar date and title, retaining descriptions and legacy entries.
class _ReminderDialog extends StatefulWidget {
  const _ReminderDialog({
    required this.now,
    this.initialDay,
    this.homework = false,
    this.exam = false,
    this.editing,
    this.withoutDate = false,
    this.undatedEditing,
  });
  final DateTime now;
  final DateTime? initialDay;
  final bool homework;
  final bool exam;
  final Reminder? editing;
  final bool withoutDate;
  final UndatedEntry? undatedEditing;

  @override
  State<_ReminderDialog> createState() => _ReminderDialogState();
}

class _ReminderDialogState extends State<_ReminderDialog> {
  final _subject = TextEditingController();
  final _text = TextEditingController();
  bool _openPage = true;
  late DateTime _at =
      DateUtils.dateOnly(widget.editing?.at ?? widget.initialDay ?? widget.now);
  @override
  void initState() {
    super.initState();
    final editing = widget.editing;
    final initialText = editing?.text ?? widget.undatedEditing?.text;
    if (initialText == null) return;
    final separator = initialText.indexOf(' — ');
    if (separator >= 0) {
      _subject.text = initialText.substring(0, separator);
      _text.text = initialText.substring(separator + 3);
    } else {
      _subject.text = initialText;
    }
    _openPage = editing?.pageId != null;
  }

  @override
  void dispose() {
    _subject.dispose();
    _text.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final today = DateTime(widget.now.year, widget.now.month, widget.now.day);
    final d = await showDatePicker(
      context: context,
      initialDate: _at.isBefore(today) ? today : _at,
      firstDate: today,
      lastDate: DateTime(today.year + 5, today.month, today.day),
    );
    if (d == null || !mounted) return;
    setState(() => _at = DateTime(d.year, d.month, d.day));
  }

  @override
  Widget build(BuildContext context) {
    final when = DatedItem(
        id: '', kind: DatedKind.reminder, title: '', when: _at, allDay: true);
    // Only the title is required; the notes below it can stay empty.
    void submit() {
      final t = _text.text.trim();
      if (_subject.text.trim().isEmpty) return;
      Navigator.pop(context, (
        text: t,
        subject: _subject.text.trim(),
        at: _at,
        openPage: _openPage
      ));
    }

    return AlertDialog(
      title: AppText(
          widget.editing != null || widget.undatedEditing != null
              ? 'Edit ${widget.editing?.category ?? widget.undatedEditing!.category}'
              : widget.exam
                  ? 'Add exam'
                  : widget.homework
                      ? 'Add homework'
                      : widget.withoutDate
                          ? 'Add to-do'
                          : 'Add reminder',
          style: const TextStyle(fontSize: 15)),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
            child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              contextMenuBuilder: onoteDefaultTextContextMenu,
              controller: _subject,
              autofocus: true,
              style: const TextStyle(fontSize: 13),
              decoration: InputDecoration(
                hintText: widget.homework || widget.exam
                    ? 'Subject, for example Mathematics'
                    : 'Title',
                isDense: true,
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 10),
            TextField(
              contextMenuBuilder: onoteDefaultTextContextMenu,
              controller: _text,
              minLines: 5,
              maxLines: 10,
              keyboardType: TextInputType.multiline,
              textInputAction: TextInputAction.newline,
              style: const TextStyle(fontSize: 13),
              decoration: InputDecoration(
                hintText: widget.exam
                    ? 'Comment or notes'
                    : widget.homework
                        ? 'What needs to be done?\nYou can use several lines.'
                        : 'Description or checklist\nYou can use several lines.',
                alignLabelWithHint: true,
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            if (!widget.withoutDate) ...[
              Row(children: [
                TextButton.icon(
                  icon: const Icon(Icons.event, size: 16),
                  label: Text(relativeWhen(when, widget.now),
                      style: const TextStyle(fontSize: 12)),
                  onPressed: _pickDate,
                ),
              ]),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                value: _openPage,
                onChanged: (value) => setState(() => _openPage = value),
                title: const Text('Open the linked page',
                    style: TextStyle(fontSize: 12)),
                subtitle: const Text(
                    'Turn off for a task that belongs to no page.',
                    style: TextStyle(fontSize: 11)),
              ),
              const SizedBox(height: 4),
            ],
          ],
        )),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel')),
        FilledButton(
          onPressed: _subject.text.trim().isEmpty ? null : submit,
          child: const Text('Save'),
        ),
      ],
    );
  }
}
