// The study screen of Vokora (Study.jsx): flashcards, writing, multiple
// choice and the vocabulary test, with progress, restart, hand-in and result.
// All learning rules come from learning.dart; this file only shows and
// saves the state. Progress is saved after every rating / choice / question
// change and shortly after the typing stops, not only on leaving.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/app_strings.dart';
import '../../theme/onote_theme.dart' show OnoteColors;
import '../../theme/tokens.dart';
import '../../ui/onote_dialog.dart';
import '../../ui/text_context_menu.dart';
import '../flashcard_store.dart';
import '../learning.dart';
import '../study_source.dart';
import 'study_modes.dart';

class StudyView extends StatefulWidget {
  const StudyView({
    super.key,
    required this.store,
    required this.session,
    required this.saved,
    required this.persist,
    required this.onExit,
    required this.onRestart,
  });
  final FlashcardStore store;
  final StudySession session;

  /// The stored round of [session], null when nothing is stored (browser).
  final SavedSession? saved;

  /// false: learn without saving (read-only app).
  final bool persist;
  final VoidCallback onExit;

  /// Start a new round of the same source and mode (replaces this one).
  final VoidCallback onRestart;

  @override
  State<StudyView> createState() => _StudyViewState();
}

class _StudyViewState extends State<StudyView> {
  late StudySession _s = widget.session;
  late SavedSession? _saved = widget.saved;
  final _focus = FocusNode();
  Timer? _timer;
  bool _dirty = false, _ended = false, _complete = false, _saveError = false;
  TestResult? _result;
  int _rated = 0;
  final _options = <int, List<String>>{};

  @override
  void dispose() {
    _timer?.cancel();
    _flush();
    _focus.dispose();
    super.dispose();
  }

  // ── Saving ────────────────────────────────────────────────────────────

  void _change(StudySession next, {bool typing = false}) {
    setState(() => _s = next);
    _dirty = true;
    if (typing) {
      _timer?.cancel();
      _timer = Timer(const Duration(milliseconds: 500), _flush);
    } else {
      _flush();
    }
  }

  void _flush() {
    _timer?.cancel();
    if (!_dirty || _ended || !widget.persist) return;
    try {
      _saved = widget.store.saveSession(_s, existing: _saved);
      _dirty = false;
      if (_saveError && mounted) setState(() => _saveError = false);
    } catch (_) {
      if (mounted) setState(() => _saveError = true);
    }
  }

  /// The round is over (finished or handed in): nothing left to continue.
  void _end() {
    _ended = true;
    _timer?.cancel();
    final saved = _saved;
    if (widget.persist && saved != null) {
      try {
        widget.store.deleteSession(saved);
      } catch (_) {}
    }
  }

  void _exit() {
    _flush();
    widget.onExit();
  }

  // ── Actions ───────────────────────────────────────────────────────────

  void _flip() {
    _change(_s.copyWith(revealed: !_s.revealed));
    _focus.requestFocus();
  }

  void _rate(bool correct) {
    final next = rateCard(_s, correct);
    _rated++;
    if (next.queue.isEmpty) {
      _s = next;
      _end();
      setState(() => _complete = true);
    } else {
      _change(next);
    }
    _focus.requestFocus();
  }

  void _finishRound() {
    _end();
    setState(() => _complete = true);
  }

  void _submitTest() {
    final result = gradeTest(_s);
    _end();
    setState(() => _result = result);
  }

  Future<void> _confirmSubmit() async {
    final empty = _s.cards.length - _s.progress;
    final ok = await _confirm(
      title: 'Hand in test?',
      body: empty > 0
          ? tr(context,
                  '{n} questions are still unanswered and will count as wrong.')
              .replaceAll('{n}', '$empty')
          : tr(context, 'All questions are answered. Ready for your results?'),
      note: 'After handing in, you can no longer change your answers.',
      cancel: 'Keep working',
      ok: 'Hand in & score',
    );
    if (ok) _submitTest();
  }

  Future<void> _confirmRestart() async {
    final ok = await _confirm(
      title: 'Restart this round?',
      body: tr(context,
          'The current session in this mode will be replaced. Your other sessions are kept.'),
      cancel: 'Cancel',
      ok: 'Restart',
    );
    if (ok) {
      _ended = true;
      widget.onRestart();
    }
  }

  Future<bool> _confirm(
      {required String title,
      required String body,
      String? note,
      required String cancel,
      required String ok}) async {
    final s = context.surfaces;
    final r = await showOnoteDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: AppText(title),
        content: SizedBox(
          width: 380,
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(body),
                if (note != null) ...[
                  const SizedBox(height: OnoteSpace.x4),
                  AppText(note,
                      style: OnoteType.small.copyWith(color: s.textSecondary)),
                ],
              ]),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false), child: AppText(cancel)),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true), child: AppText(ok)),
        ],
      ),
    );
    return r == true;
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent ||
        _s.mode != StudyMode.cards ||
        _complete ||
        _result != null ||
        _s.currentIndex == null) {
      return KeyEventResult.ignored;
    }
    final k = event.logicalKey;
    if (k == LogicalKeyboardKey.space) {
      _flip();
    } else if (k == LogicalKeyboardKey.arrowLeft) {
      _rate(false);
    } else if (k == LogicalKeyboardKey.arrowRight) {
      _rate(true);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  // ── Build ─────────────────────────────────────────────────────────────

  String _title(BuildContext context) {
    final src = StudySource.tryFromJson(_s.source);
    if (src?.title != null) return src!.title!;
    final n = src?.deckCount ?? 0;
    return tr(context, n == 1 ? '{n} deck' : '{n} decks')
        .replaceAll('{n}', '$n');
  }

  @override
  Widget build(BuildContext context) {
    final s = context.surfaces;
    if (_result != null) return _page(context, _resultPage(context));
    if (_complete) return _page(context, _completePage(context));
    final total = _s.cards.length;
    final answered = _s.progress;
    final isTest = _s.mode == StudyMode.test;
    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: _key,
      child: ColoredBox(
        color: s.canvas,
        child: LayoutBuilder(builder: (context, c) {
          final wide = c.maxWidth >= 760;
          final workspace = _workspace(context, answered, total, isTest, wide);
          return Column(children: [
            _header(context, wide),
            Expanded(
              child: wide
                  ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      _sidebar(context, answered, total, isTest),
                      Expanded(child: workspace),
                    ])
                  : workspace,
            ),
          ]);
        }),
      ),
    );
  }

  Widget _page(BuildContext context, Widget child) => ColoredBox(
        color: context.surfaces.canvas,
        child: Column(children: [
          _header(context, true, minimal: true),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(OnoteSpace.x9),
              children: [
                Center(
                    child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 720),
                        child: child)),
              ],
            ),
          ),
        ]),
      );

  Widget _header(BuildContext context, bool wide, {bool minimal = false}) {
    final s = context.surfaces;
    return Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: OnoteSpace.x5),
      decoration: BoxDecoration(
          color: s.chrome, border: Border(bottom: BorderSide(color: s.border))),
      child: Row(children: [
        TextButton.icon(
            icon: const Icon(Icons.arrow_back, size: OnoteIcon.md),
            label: const AppText('Back'),
            onPressed: _exit),
        const SizedBox(width: OnoteSpace.x4),
        Expanded(
            child: Text(_title(context),
                style: OnoteType.uiStrong,
                maxLines: 1,
                overflow: TextOverflow.ellipsis)),
        if (!minimal && !wide)
          IconButton(
              tooltip: tr(context, 'Restart'),
              icon: const Icon(Icons.restart_alt, size: OnoteIcon.lg),
              onPressed: _confirmRestart),
      ]),
    );
  }

  Widget _sidebar(BuildContext context, int answered, int total, bool isTest) {
    final s = context.surfaces;
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: 240,
      padding: const EdgeInsets.all(OnoteSpace.x8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(studyModeIcons[_s.mode]!, size: OnoteIcon.lg, color: scheme.primary),
          const SizedBox(width: OnoteSpace.x4),
          Expanded(
              child: AppText(studyModeLabels[_s.mode]!,
                  style: OnoteType.uiStrong)),
        ]),
        const SizedBox(height: OnoteSpace.x8),
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text('$answered', style: OnoteType.display),
          Text(' / $total',
              style: OnoteType.title.copyWith(color: s.textSecondary)),
        ]),
        AppText(isTest ? 'answered' : 'completed correctly',
            style: OnoteType.small.copyWith(color: s.textSecondary)),
        const SizedBox(height: OnoteSpace.x6),
        AppText(
            isTest
                ? 'You get your results after you hand in.'
                : 'Wrong answers come back.',
            style: OnoteType.small.copyWith(color: s.textSecondary)),
        const SizedBox(height: OnoteSpace.x6),
        TextButton.icon(
            icon: const Icon(Icons.restart_alt, size: OnoteIcon.md),
            label: const AppText('Restart'),
            onPressed: _confirmRestart),
      ]),
    );
  }

  Widget _workspace(
      BuildContext context, int answered, int total, bool isTest, bool wide) {
    final s = context.surfaces;
    final scheme = Theme.of(context).colorScheme;
    final cur = _s.currentIndex;
    return ListView(
      padding: EdgeInsets.all(wide ? OnoteSpace.x8 : OnoteSpace.x6),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(children: [
                    Expanded(
                      child: isTest
                          ? Text(
                              tr(context, 'Question {n} of {total}')
                                  .replaceAll('{n}', '${_s.index + 1}')
                                  .replaceAll('{total}', '$total'),
                              style: OnoteType.small
                                  .copyWith(color: s.textSecondary))
                          : AppText('Your progress',
                              style: OnoteType.small
                                  .copyWith(color: s.textSecondary)),
                    ),
                    Text('$answered / $total', style: OnoteType.uiStrong),
                  ]),
                  const SizedBox(height: OnoteSpace.x3),
                  Semantics(
                    label: tr(
                        context,
                        isTest
                            ? 'Answered test questions'
                            : 'Cards completed correctly'),
                    value: '$answered',
                    child: ClipRRect(
                      borderRadius: OnoteRadius.smAll,
                      child: LinearProgressIndicator(
                          key: const ValueKey('study-progress'),
                          value: total == 0 ? 0 : answered / total,
                          minHeight: 6,
                          color: scheme.primary,
                          backgroundColor: s.chrome2),
                    ),
                  ),
                  if (_saveError) ...[
                    const SizedBox(height: OnoteSpace.x5),
                    Row(children: [
                      Icon(Icons.error_outline,
                          size: OnoteIcon.sm, color: scheme.error),
                      const SizedBox(width: OnoteSpace.x3),
                      const Expanded(
                          child: AppText('Progress could not be saved.',
                              style: OnoteType.small)),
                      TextButton(
                          onPressed: () {
                            _dirty = true;
                            _flush();
                          },
                          child: const AppText('Save again')),
                    ]),
                  ],
                  const SizedBox(height: OnoteSpace.x7),
                  if (cur == null)
                    _panel(context, [
                      const AppText('All cards done', style: OnoteType.headline),
                      const SizedBox(height: OnoteSpace.x6),
                      FilledButton(
                          onPressed: _finishRound,
                          child: const AppText('Finish round')),
                    ])
                  else
                    switch (_s.mode) {
                      StudyMode.cards => _cardsMode(context, cur),
                      StudyMode.choice => _choiceMode(context, cur),
                      StudyMode.write => _writeMode(context, cur),
                      StudyMode.test => _testMode(context, cur),
                    },
                ]),
          ),
        ),
      ],
    );
  }

  Widget _panel(BuildContext context, List<Widget> children,
      {CrossAxisAlignment align = CrossAxisAlignment.center}) {
    final s = context.surfaces;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(OnoteSpace.x9),
      decoration: BoxDecoration(
          color: s.raised,
          borderRadius: OnoteRadius.xlAll,
          border: Border.all(color: s.border)),
      child: Column(crossAxisAlignment: align, children: children),
    );
  }

  Widget _side(BuildContext context, String label) => AppText(label,
      style: OnoteType.overline.copyWith(color: context.surfaces.textSecondary));

  Widget _word(String text) => Padding(
        padding: const EdgeInsets.symmetric(vertical: OnoteSpace.x6),
        child: SelectableText(text,
            textAlign: TextAlign.center, style: OnoteType.display),
      );

  Widget _ratingButtons({bool enabled = true}) => Row(children: [
        Expanded(
          child: OutlinedButton.icon(
            key: const ValueKey('rate-wrong'),
            style: OutlinedButton.styleFrom(
                foregroundColor: OnoteColors.danger,
                side: const BorderSide(color: OnoteColors.danger),
                minimumSize: const Size(0, 44)),
            icon: const Icon(Icons.close, size: OnoteIcon.md),
            label: const AppText('Wrong'),
            onPressed: enabled ? () => _rate(false) : null,
          ),
        ),
        const SizedBox(width: OnoteSpace.x5),
        Expanded(
          child: FilledButton.icon(
            key: const ValueKey('rate-right'),
            style: FilledButton.styleFrom(
                backgroundColor: OnoteColors.success,
                foregroundColor: Colors.white,
                minimumSize: const Size(0, 44)),
            icon: const Icon(Icons.check, size: OnoteIcon.md),
            label: const AppText('Correct'),
            onPressed: enabled ? () => _rate(true) : null,
          ),
        ),
      ]);

  // ── Flashcards ────────────────────────────────────────────────────────

  Widget _cardsMode(BuildContext context, int cur) {
    final s = context.surfaces;
    final card = _s.cards[cur];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _FlipCard(
        key: ValueKey('flip-$_rated-$cur'),
        question: card.question,
        answer: card.answer,
        revealed: _s.revealed,
        onTap: _flip,
      ),
      const SizedBox(height: OnoteSpace.x7),
      _ratingButtons(),
      const SizedBox(height: OnoteSpace.x6),
      Wrap(
          alignment: WrapAlignment.center,
          spacing: OnoteSpace.x6,
          children: [
            for (final t in ['Space: flip', '← Wrong', 'Correct →'])
              AppText(t,
                  style: OnoteType.caption.copyWith(color: s.textSecondary)),
          ]),
    ]);
  }

  // ── Multiple choice ───────────────────────────────────────────────────

  Widget _choiceMode(BuildContext context, int cur) {
    final card = _s.cards[cur];
    final options = _options.putIfAbsent(cur, () => choiceOptions(_s, cur));
    final picked = _s.selected;
    final right = picked == card.answer;
    return _panel(context, [
      _side(context, 'CHOOSE THE RIGHT ANSWER'),
      _word(card.question),
      for (final (i, answer) in options.indexed)
        Padding(
          padding: const EdgeInsets.only(bottom: OnoteSpace.x4),
          child: _ChoiceButton(
            number: i + 1,
            text: answer,
            state: !_s.revealed
                ? _ChoiceState.open
                : answer == card.answer
                    ? _ChoiceState.right
                    : (picked == answer
                        ? _ChoiceState.wrong
                        : _ChoiceState.open),
            enabled: !_s.revealed,
            onTap: () => _change(_s.copyWith(selected: answer, revealed: true)),
          ),
        ),
      if (_s.revealed) ...[
        const SizedBox(height: OnoteSpace.x4),
        AppText(right ? 'Correct!' : 'Not quite. This card comes back.',
            style: OnoteType.uiStrong.copyWith(
                color: right ? OnoteColors.success : OnoteColors.danger)),
        const SizedBox(height: OnoteSpace.x5),
        FilledButton.icon(
            icon: const Icon(Icons.arrow_forward, size: OnoteIcon.md),
            label: const AppText('Next'),
            onPressed: () => _rate(right)),
      ],
    ]);
  }

  // ── Writing ───────────────────────────────────────────────────────────

  Widget _writeMode(BuildContext context, int cur) {
    final card = _s.cards[cur];
    return _panel(context, [
      _side(context, 'WHAT IS THE TRANSLATION?'),
      _word(card.question),
      if (_s.revealed) ...[
        _compare(context, card),
        const SizedBox(height: OnoteSpace.x6),
        _ratingButtons(),
      ] else ...[
        _AnswerField(
          key: ValueKey('answer-$_rated-$cur'),
          initial: _s.input,
          onChanged: (t) => _change(_s.copyWith(input: t), typing: true),
          onSubmit: () => _change(_s.copyWith(revealed: true)),
        ),
        const SizedBox(height: OnoteSpace.x5),
        FilledButton.icon(
            icon: const Icon(Icons.arrow_forward, size: OnoteIcon.md),
            label: const AppText('Show answer'),
            onPressed: () => _change(_s.copyWith(revealed: true))),
      ],
    ], align: CrossAxisAlignment.stretch);
  }

  Widget _compare(BuildContext context, SessionCard card) {
    final s = context.surfaces;
    final input = _s.input;
    final label = OnoteType.caption.copyWith(color: s.textSecondary);
    final spans = <InlineSpan>[];
    if (input.isNotEmpty) {
      for (final part in characterDiff(card.answer, input)) {
        spans.add(switch (part.kind) {
          DiffKind.same => TextSpan(text: part.char),
          DiffKind.wrong => TextSpan(
              text: part.char,
              style: TextStyle(
                  color: OnoteColors.danger,
                  backgroundColor:
                      OnoteColors.danger.withValues(alpha: OnoteAlpha.drag))),
          DiffKind.extra => TextSpan(
              text: part.char,
              style: const TextStyle(
                  color: OnoteColors.danger,
                  decoration: TextDecoration.lineThrough)),
          DiffKind.missing => TextSpan(
              text: '＿',
              semanticsLabel: tr(context, 'Missing here: {char}')
                  .replaceAll('{char}', part.char),
              style: TextStyle(
                  color: OnoteColors.danger,
                  backgroundColor:
                      OnoteColors.danger.withValues(alpha: OnoteAlpha.drag))),
        });
      }
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      AppText('Correct answer', style: label),
      const SizedBox(height: OnoteSpace.x2),
      SelectableText(card.answer,
          key: const ValueKey('expected-answer'),
          style: OnoteType.headline.copyWith(color: OnoteColors.success)),
      const SizedBox(height: OnoteSpace.x6),
      AppText('Your answer', style: label),
      const SizedBox(height: OnoteSpace.x2),
      input.isEmpty
          ? AppText('No answer',
              key: const ValueKey('diff-answer'),
              style: OnoteType.headline.copyWith(color: OnoteColors.danger))
          : Text.rich(
              TextSpan(children: spans),
              key: const ValueKey('diff-answer'),
              style: OnoteType.headline,
            ),
      const SizedBox(height: OnoteSpace.x4),
      AppText('You decide whether to practise this card again.', style: label),
    ]);
  }

  // ── Vocabulary test ───────────────────────────────────────────────────

  Widget _testMode(BuildContext context, int cur) {
    final s = context.surfaces;
    final scheme = Theme.of(context).colorScheme;
    final card = _s.cards[cur];
    final last = _s.index == _s.cards.length - 1;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _panel(context, [
        _side(context, 'VOCABULARY TEST'),
        _word(card.question),
        _AnswerField(
          key: ValueKey('test-answer-$cur'),
          initial: _s.answers[cur] ?? '',
          onChanged: (t) => _change(_s.setAnswer(cur, t), typing: true),
          onSubmit: () => _change(_s.goTo(_s.index + 1)),
        ),
      ], align: CrossAxisAlignment.stretch),
      const SizedBox(height: OnoteSpace.x6),
      Row(children: [
        OutlinedButton.icon(
            icon: const Icon(Icons.arrow_back, size: OnoteIcon.md),
            label: const AppText('Back'),
            onPressed: _s.index == 0 ? null : () => _change(_s.goTo(_s.index - 1))),
        const Spacer(),
        if (!last)
          FilledButton.icon(
              icon: const Icon(Icons.arrow_forward, size: OnoteIcon.md),
              label: const AppText('Next question'),
              onPressed: () => _change(_s.goTo(_s.index + 1)))
        else
          FilledButton.icon(
              icon: const Icon(Icons.check, size: OnoteIcon.md),
              label: const AppText('Hand in test'),
              onPressed: _confirmSubmit),
      ]),
      const SizedBox(height: OnoteSpace.x6),
      Semantics(
        label: tr(context, 'Test questions'),
        child: Wrap(spacing: OnoteSpace.x3, runSpacing: OnoteSpace.x3, children: [
          for (var i = 0; i < _s.cards.length; i++)
            InkWell(
              key: ValueKey('question-$i'),
              borderRadius: OnoteRadius.mdAll,
              onTap: () => _change(_s.goTo(i)),
              child: Container(
                width: 34,
                height: 34,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  borderRadius: OnoteRadius.mdAll,
                  color: i == _s.index
                      ? scheme.primary
                      : ((_s.answers[i] ?? '').trim().isNotEmpty
                          ? scheme.primary
                              .withValues(alpha: OnoteAlpha.selectedStrong)
                          : s.chrome2),
                ),
                child: Text('${i + 1}',
                    style: OnoteType.small.copyWith(
                        color: i == _s.index
                            ? scheme.onPrimary
                            : s.textPrimary)),
              ),
            ),
        ]),
      ),
    ]);
  }

  // ── Done ──────────────────────────────────────────────────────────────

  Widget _completePage(BuildContext context) {
    final s = context.surfaces;
    return Column(children: [
      const Icon(Icons.check_circle_outline,
          size: 48, color: OnoteColors.success),
      const SizedBox(height: OnoteSpace.x6),
      Text(
          tr(context, '{n} cards completed')
              .replaceAll('{n}', '${_s.cards.length}'),
          style: OnoteType.display,
          textAlign: TextAlign.center),
      const SizedBox(height: OnoteSpace.x3),
      Text(_title(context),
          style: OnoteType.ui.copyWith(color: s.textSecondary)),
      const SizedBox(height: OnoteSpace.x8),
      Wrap(spacing: OnoteSpace.x5, runSpacing: OnoteSpace.x5, children: [
        OutlinedButton.icon(
            icon: const Icon(Icons.arrow_back, size: OnoteIcon.md),
            label: const AppText('To collection'),
            onPressed: widget.onExit),
        FilledButton.icon(
            icon: const Icon(Icons.restart_alt, size: OnoteIcon.md),
            label: const AppText('Study again'),
            onPressed: widget.onRestart),
      ]),
    ]);
  }

  Widget _resultPage(BuildContext context) {
    final s = context.surfaces;
    final scheme = Theme.of(context).colorScheme;
    final result = _result!;
    final n = result.items.length;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(
          tr(context, '{count} of {n} correct.')
              .replaceAll('{count}', '${result.correct}')
              .replaceAll('{n}', '$n'),
          key: const ValueKey('test-result'),
          style: OnoteType.display,
          textAlign: TextAlign.center),
      const SizedBox(height: OnoteSpace.x3),
      Text('${_title(context)} · ${tr(context, 'Here is an overview of your answers.')}',
          style: OnoteType.small.copyWith(color: s.textSecondary),
          textAlign: TextAlign.center),
      const SizedBox(height: OnoteSpace.x6),
      ClipRRect(
        borderRadius: OnoteRadius.smAll,
        child: LinearProgressIndicator(
            value: n == 0 ? 0 : result.correct / n,
            minHeight: 8,
            color: OnoteColors.success,
            backgroundColor: s.chrome2),
      ),
      const SizedBox(height: OnoteSpace.x8),
      for (final (i, item) in result.items.indexed)
        Container(
          margin: const EdgeInsets.only(bottom: OnoteSpace.x5),
          padding: const EdgeInsets.all(OnoteSpace.x6),
          decoration: BoxDecoration(
              color: s.raised,
              borderRadius: OnoteRadius.xlAll,
              border: Border.all(
                  color: (item.correct ? OnoteColors.success : OnoteColors.danger)
                      .withValues(alpha: OnoteAlpha.borderOnTint))),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(item.correct ? Icons.check_circle : Icons.cancel,
                size: OnoteIcon.lg,
                color: item.correct ? OnoteColors.success : OnoteColors.danger),
            const SizedBox(width: OnoteSpace.x5),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                        tr(context, 'Question {n}').replaceAll('{n}', '${i + 1}'),
                        style: OnoteType.caption
                            .copyWith(color: s.textSecondary)),
                    Text(item.question, style: OnoteType.title),
                    const SizedBox(height: OnoteSpace.x4),
                    AppText('Your answer',
                        style: OnoteType.caption
                            .copyWith(color: s.textSecondary)),
                    item.given.isEmpty
                        ? const AppText('No answer', style: OnoteType.ui)
                        : Text(item.given, style: OnoteType.ui),
                    if (!item.correct) ...[
                      const SizedBox(height: OnoteSpace.x4),
                      AppText('Correct answer',
                          style: OnoteType.caption
                              .copyWith(color: s.textSecondary)),
                      Text(item.answer, style: OnoteType.ui),
                    ],
                  ]),
            ),
            AppText(item.correct ? 'Correct' : 'Wrong',
                style: OnoteType.uiStrong.copyWith(
                    color: item.correct
                        ? OnoteColors.success
                        : OnoteColors.danger)),
          ]),
        ),
      const SizedBox(height: OnoteSpace.x6),
      Wrap(alignment: WrapAlignment.center, spacing: OnoteSpace.x5, children: [
        OutlinedButton.icon(
            icon: const Icon(Icons.arrow_back, size: OnoteIcon.md),
            label: const AppText('To collection'),
            onPressed: widget.onExit),
        FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: scheme.primary),
            icon: const Icon(Icons.restart_alt, size: OnoteIcon.md),
            label: const AppText('Start new test'),
            onPressed: widget.onRestart),
      ]),
    ]);
  }
}

// ── Pieces ──────────────────────────────────────────────────────────────

/// Answer box: Enter submits, Shift+Enter breaks the line (like Vokora).
class _AnswerField extends StatefulWidget {
  const _AnswerField(
      {super.key,
      required this.initial,
      required this.onChanged,
      required this.onSubmit});
  final String initial;
  final ValueChanged<String> onChanged;
  final VoidCallback onSubmit;
  @override
  State<_AnswerField> createState() => _AnswerFieldState();
}

class _AnswerFieldState extends State<_AnswerField> {
  late final _ctl = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(
        onKeyEvent: (node, e) {
          if (e is KeyDownEvent &&
              e.logicalKey == LogicalKeyboardKey.enter &&
              !HardwareKeyboard.instance.isShiftPressed &&
              !_ctl.value.composing.isValid) {
            widget.onSubmit();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: TextField(
          key: const ValueKey('answer-field'),
          contextMenuBuilder: onoteDefaultTextContextMenu,
          controller: _ctl,
          autofocus: true,
          minLines: 2,
          maxLines: 4,
          autocorrect: false,
          enableSuggestions: false,
          spellCheckConfiguration: const SpellCheckConfiguration.disabled(),
          textCapitalization: TextCapitalization.none,
          decoration: InputDecoration(
              labelText: tr(context, 'Your answer'),
              hintText: tr(context, 'Type the translation …')),
          onChanged: widget.onChanged,
        ),
      );
}

enum _ChoiceState { open, right, wrong }

class _ChoiceButton extends StatelessWidget {
  const _ChoiceButton(
      {required this.number,
      required this.text,
      required this.state,
      required this.enabled,
      required this.onTap});
  final int number;
  final String text;
  final _ChoiceState state;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = context.surfaces;
    final color = switch (state) {
      _ChoiceState.right => OnoteColors.success,
      _ChoiceState.wrong => OnoteColors.danger,
      _ChoiceState.open => null,
    };
    return Material(
      color: color?.withValues(alpha: OnoteAlpha.selectedStrong) ?? s.raised,
      shape: RoundedRectangleBorder(
          borderRadius: OnoteRadius.lgAll,
          side: BorderSide(color: color ?? s.border)),
      child: InkWell(
        borderRadius: OnoteRadius.lgAll,
        onTap: enabled ? onTap : null,
        child: Padding(
          padding: const EdgeInsets.all(OnoteSpace.x5),
          child: Row(children: [
            Container(
              width: 24,
              height: 24,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                  color: s.chrome2, borderRadius: OnoteRadius.smAll),
              child: Text('$number', style: OnoteType.caption),
            ),
            const SizedBox(width: OnoteSpace.x5),
            Expanded(child: Text(text, style: OnoteType.ui)),
            if (state == _ChoiceState.right)
              const Icon(Icons.check,
                  size: OnoteIcon.md, color: OnoteColors.success),
          ]),
        ),
      ),
    );
  }
}

/// A card that turns around its vertical axis when [revealed] changes.
class _FlipCard extends StatefulWidget {
  const _FlipCard(
      {super.key,
      required this.question,
      required this.answer,
      required this.revealed,
      required this.onTap});
  final String question, answer;
  final bool revealed;
  final VoidCallback onTap;
  @override
  State<_FlipCard> createState() => _FlipCardState();
}

class _FlipCardState extends State<_FlipCard>
    with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 360),
      value: widget.revealed ? 1 : 0);

  @override
  void didUpdateWidget(_FlipCard old) {
    super.didUpdateWidget(old);
    if (old.revealed != widget.revealed) {
      widget.revealed ? _c.forward() : _c.reverse();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  Widget _face(BuildContext context, String label, String text, String hint) {
    final s = context.surfaces;
    return Container(
      constraints: const BoxConstraints(minHeight: 260),
      width: double.infinity,
      padding: const EdgeInsets.all(OnoteSpace.x8),
      decoration: BoxDecoration(
          color: s.raised,
          borderRadius: OnoteRadius.xlAll,
          border: Border.all(color: s.border)),
      child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            AppText(label,
                style: OnoteType.overline.copyWith(color: s.textSecondary)),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: OnoteSpace.x7),
              child: Text(text,
                  textAlign: TextAlign.center, style: OnoteType.display),
            ),
            Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.style_outlined,
                  size: OnoteIcon.sm, color: s.textSecondary),
              const SizedBox(width: OnoteSpace.x3),
              AppText(hint,
                  style: OnoteType.caption.copyWith(color: s.textSecondary)),
            ]),
          ]),
    );
  }

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: tr(context,
            widget.revealed ? 'Show front' : 'Flip card and show answer'),
        child: GestureDetector(
          key: const ValueKey('flip-card'),
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedBuilder(
            animation: _c,
            builder: (context, _) {
              final angle = _c.value * math.pi;
              final back = angle > math.pi / 2;
              return Transform(
                alignment: Alignment.center,
                transform: Matrix4.identity()
                  ..setEntry(3, 2, 0.001)
                  ..rotateY(angle),
                child: back
                    ? Transform(
                        alignment: Alignment.center,
                        transform: Matrix4.rotationY(math.pi),
                        child: _face(context, 'ANSWER', widget.answer,
                            'Back to question'))
                    : _face(context, 'QUESTION', widget.question,
                        'Tap to flip'),
              );
            },
          ),
        ),
      );
}
