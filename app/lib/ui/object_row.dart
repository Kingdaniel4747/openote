/// Contextual controls for the object currently being edited.
///
/// Ordinary page controls live in the View tab, so this row is absent during
/// normal writing and only appears while an equation needs its own controls.
///
/// ## Hard rules for anything added here
///
///  * **No `Spacer`, `Expanded` or `Flexible` children.** A flex child under
///    the unbounded constraint a horizontal scroll view offers is a hard
///    layout assertion — it is what once killed the entire Draw row. Push
///    things apart with a `SizedBox`.
///  * **Nothing may reach through `FocusManager`.** Every control here acts on
///    something the student is in the middle of writing; taking the caret
///    away to run a command is the bug this release opened with.
///  * **Opacity only when the face changes.** A slide says "a new thing
///    arrived from elsewhere"; a fade says "this row is now about that".
library;

import 'package:flutter/material.dart';
import '../l10n/app_strings.dart';

import '../math/active_math.dart';
import '../math/evaluate.dart';
import '../model/models.dart';
import '../state/app_state.dart';
import '../theme/tokens.dart';
import 'command_button.dart';
import 'math_bar.dart';
import 'object_face.dart';
import 'page_word_count.dart';
import 'fixed_toolbar.dart';

/// The row's height, everywhere. `OnoteSize.button` plus two above and below.
const double kObjectRowHeight = OnoteSize.ribbon;

class ObjectRow extends StatefulWidget {
  const ObjectRow({super.key, required this.app});
  final AppState app;

  @override
  State<ObjectRow> createState() => _ObjectRowState();
}

class _ObjectRowState extends State<ObjectRow> {
  AppState get app => widget.app;
  Object? _lastInputs;
  Widget? _cachedRow;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _cachedRow = null;
  }

  @override
  Widget build(BuildContext context) {
    final math = app.activeMath;
    final inputs = (app, objectFaceOf(app), math?.owner, math?.latexMode,
      math?.latexAvailable, math?.drawGraph != null, math?.evaluateAtValue != null,
      app.angleMode, app.recentMathIds.join(','));
    final cached = _cachedRow;
    if (cached != null && _lastInputs == inputs) return cached;
    _lastInputs = inputs;
    return _cachedRow = _buildRow(context);
  }

  Widget _buildRow(BuildContext context) {
    final s = context.surfaces;
    final face = objectFaceOf(app);
    // Page controls live under View. Keep this contextual strip only while an
    // equation needs it, so ordinary writing gets the space back.
    if (face == ObjectFace.page) return const SizedBox.shrink();
    return LayoutBuilder(builder: (context, constraints) {
      final labels = constraints.maxWidth >= OnoteSize.ribbonLabelWidth;
      return RibbonLabels(
        visible: labels,
        child: Container(
          height: labels ? kObjectRowHeight : OnoteSize.ribbonCompact,
          decoration: BoxDecoration(
            color: s.chrome2,
            border: Border(top: BorderSide(color: s.border)),
          ),
          child: _face(context, face),
        ),
      );
    });
  }

  Widget _face(BuildContext context, ObjectFace face) {
    switch (face) {
      case ObjectFace.equation:
        final m = app.activeMath;
        // One frame at most: the face is derived from `editingBlockId`, which
        // is true before the equation editor has built and registered itself.
        // Empty, NEVER the page face — falling back would flash the page
        // controls for a frame every time an equation opened.
        if (m == null) return const SizedBox(height: kObjectRowHeight);
        return EquationFace(
          math: ActiveMathEditor(
            owner: m.owner,
            insert: (item) => app.activeMath?.insert(item),
            latexMode: m.latexMode,
            latexAvailable: m.latexAvailable,
            toggleLatex: () => app.activeMath?.toggleLatex(),
          ),
          onDrawGraph: m.drawGraph == null ? null : () => app.activeMath?.drawGraph?.call(),
          onEvaluateAtValue: m.evaluateAtValue == null
              ? null
              : () => app.activeMath?.evaluateAtValue?.call(),
          angleMode: app.angleMode,
          onToggleAngleMode: () {
            // The open equation and its neighbours are worked out by
            // `setAngleMode` itself — every route to it behaves the same,
            // and only it knows which mode the page was written in.
            app.setAngleMode(app.angleMode == AngleMode.degrees
                ? AngleMode.radians
                : AngleMode.degrees);
          },
          recentIds: app.recentMathIds,
        );
      case ObjectFace.page:
        return PageFace(app: app);
    }
  }
}

/// The palette, while an equation is being written.
///
/// **The parity rule, made mechanical.** This takes an [ActiveMathEditor] and
/// primitives — no `AppState`, no `Block`, no `BlockType`, no block id, no
/// placement. A standalone equation and one inside a sentence therefore
/// produce the same row in the same pixels, because nothing here is given
/// anything it could tell them apart with. The owner: *"A regular user is not
/// going to think a standalone maths box is any different to one in a text
/// box, so they must have exact feature and behaviour parrody."*
///
/// Keeping that a compile error rather than a review catch is the point;
/// `EquationPlacement` exists two files away, and discipline is what wore out
/// last time.
class EquationFace extends StatelessWidget {
  const EquationFace({
    super.key,
    required this.math,
    required this.angleMode,
    required this.onToggleAngleMode,
    this.onDrawGraph,
    this.onEvaluateAtValue,
    this.recentIds = const [],
  });

  final ActiveMathEditor math;

  /// Draw this equation, or null when it cannot be drawn from here.
  final VoidCallback? onDrawGraph;

  /// Plug a value into this equation, or null when it cannot be from here.
  final VoidCallback? onEvaluateAtValue;
  final AngleMode angleMode;
  final VoidCallback onToggleAngleMode;
  final List<String> recentIds;

  @override
  Widget build(BuildContext context) => MathBar(
        onInsert: math.insert,
        onDrawGraph: onDrawGraph,
        onEvaluateAtValue: onEvaluateAtValue,
        latexMode: math.latexMode,
        latexAvailable: math.latexAvailable,
        onToggleLatex: math.toggleLatex,
        angleMode: angleMode,
        onToggleAngleMode: onToggleAngleMode,
        recentIds: recentIds,
      );
}

/// The page's own controls, when nothing else is being written.
///
/// These controls sit in the View tab because they change the current page.
class PageFace extends StatelessWidget {
  const PageFace({super.key, required this.app, this.showOverview = false});

  final AppState app;
  final bool showOverview;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    Widget bg(String value, IconData icon, String name) => CommandButton(
      icon: icon, label: name, tooltip: 'Background: $value',
      selected: app.pageProps.background == value,
      onPressed: () => app.setBackground(value),
    );
    final paged = app.pageProps.isPaged;
    final canArrange = app.blocks
            .where((b) =>
                app.selectedIds.contains(b.id) && b.type == BlockType.image)
            .length >
        1;
    return FixedToolbar(children: [
      if (showOverview && app.pageId != null) ...[
        CommandButton(
          icon: Icons.toc,
          label: 'Page overview',
          selected: AppState.pageOverviewViews.contains(app.openPanel),
          onPressed: app.togglePageOverview,
        ),
        PageWordCount(app: app, compact: true),
        const _Sep(),
      ],
      bg('blank', Icons.crop_din, 'Blank'),
      bg('grid', Icons.grid_4x4, 'Grid'),
      bg('dotted', Icons.apps, 'Dotted'),
      bg('ruled', Icons.notes, 'Ruled'),
      const _Sep(),
      CommandButton(
        key: const ValueKey('split-screen'),
        icon: app.splitViewEnabled
            ? Icons.view_agenda_outlined : Icons.vertical_split_outlined,
        label: app.splitViewEnabled ? 'Close split screen' : 'Split screen',
        selected: app.splitViewEnabled,
        onPressed: app.toggleSplitView,
      ),
      if (app.hasPdfSlideContent)
        CommandButton(
          key: const ValueKey('pdf-view-toggle'),
          icon: Icons.picture_as_pdf_outlined,
          label: app.pageProps.pdfOnly ? 'PDF slides' : 'PDF editor',
          selected: app.pageProps.pdfOnly,
          onPressed: () => app.setPdfEditorView(!app.pageProps.pdfOnly),
        ),
      PopupMenuButton<bool>(
        tooltip: tr(context, 'Arrange selected images and PDFs'),
        onSelected: (horizontal) =>
            app.arrangeSelectedMedia(horizontal: horizontal),
        itemBuilder: (_) => [
          if (!canArrange)
            const PopupMenuItem<bool>(
              enabled: false,
              child: AppText('Select at least two images or PDFs'),
            ),
          PopupMenuItem<bool>(
            value: false,
            enabled: canArrange,
            child: const Row(children: [
              Icon(Icons.view_agenda_outlined, size: 18),
              SizedBox(width: 9),
              Flexible(child: AppText('Arrange vertically')),
            ]),
          ),
          PopupMenuItem<bool>(
            value: true,
            enabled: canArrange,
            child: const Row(children: [
              Icon(Icons.view_week_outlined, size: 18),
              SizedBox(width: 9),
              Flexible(child: AppText('Arrange horizontally')),
            ]),
          ),
        ],
        child: const Padding(
          padding: EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.align_vertical_bottom_outlined, size: 18),
            SizedBox(width: 5),
            AppText('Arrange'),
          ]),
        ),
      ),
      const _Sep(),
      // Canvas or paper. Per page, not per notebook: one notebook holds the
      // lecture you scribble on and the essay you hand in, and making you
      // choose once for both is why people keep two apps.
      if (!app.pageProps.pdfOnly)
        CommandButton(
          icon: paged ? Icons.description_outlined : Icons.open_in_full,
          label: paged ? 'Pages' : 'Canvas',
          tooltip: paged
              ? 'Page mode: ${app.pageProps.paper.name}'
                  '${app.pageProps.landscape ? ' landscape' : ''} — click for canvas'
              : 'Canvas mode: boundless — click for pages',
          selected: paged,
          onPressed: () => app.setPageLayout(paged ? 'canvas' : 'paged'),
        ),
      // At the END of its group, so its arrival displaces nothing.
      if (paged)
        PopupMenuButton<String>(
          tooltip: 'Paper size',
          icon: const Icon(Icons.aspect_ratio, size: OnoteIcon.md),
          onSelected: (v) => v == '_rotate'
              ? app.setPageLayout('paged', landscape: !app.pageProps.landscape)
              : app.setPageLayout('paged', paper: v),
          itemBuilder: (_) => [
            for (final p in PaperSize.all)
              CheckedPopupMenuItem(
                value: p.name,
                checked: app.pageProps.paperSize == p.name,
                child: Text(p.name),
              ),
            const PopupMenuDivider(),
            CheckedPopupMenuItem(
              value: '_rotate',
              checked: app.pageProps.landscape,
              child: const Text('Landscape'),
            ),
          ],
        ),
      const _Sep(),
      CommandButton(
        icon: app.snapToGrid ? Icons.grid_goldenratio : Icons.grid_off,
        label: 'Snap to grid',
        tooltip: app.snapToGrid
            ? 'Snap to grid: ON (grid shows while dragging)'
            : 'Snap to grid: OFF — free placement',
        selected: app.snapToGrid,
        onPressed: app.toggleSnap,
      ),
      const _Sep(),
      CommandButton(
        icon: dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
        label: dark ? 'Light' : 'Dark',
        tooltip: dark ? 'Switch to light mode' : 'Switch to dark mode',
        onPressed: () => app.setThemeMode(dark ? ThemeMode.light : ThemeMode.dark),
      ),
      const _Sep(),
      CommandButton(
        icon: Icons.remove,
        label: 'Zoom out',
        tooltip: 'Zoom out  (Ctrl+-)',
        onPressed: () => app.canvas.setZoom(app.canvas.scale / 1.2),
      ),
      // **A button, and it says so before you press it.** It was the only
      // control on this row with no tooltip, sitting between a minus and a
      // plus, reading as the number those two were changing — and pressing
      // it resets the OFFSET as well as the scale, so somebody at the bottom
      // of a long page was thrown back to the top with no warning.
      Tooltip(
        message: 'Back to 100% and the top of the page  (Ctrl+0)',
        child: AnimatedBuilder(
          animation: app.canvas,
          builder: (context, _) => TextButton(
            onPressed: app.canvas.reset,
            child: Text('${(app.canvas.scale * 100).round()}%',
                style: OnoteType.small),
          ),
        ),
      ),
      CommandButton(
        icon: Icons.add,
        label: 'Zoom in',
        tooltip: 'Zoom in  (Ctrl+=)',
        onPressed: () => app.canvas.setZoom(app.canvas.scale * 1.2),
      ),
      CommandButton(
        icon: Icons.fit_screen_outlined,
        label: 'Zoom to fit content',
        tooltip: 'Zoom to fit content',
        onPressed: () => app.canvas.fitTo(app.contentBounds().inflate(24)),
      ),
      const SizedBox(width: 4),
    ]);
  }
}

class _Sep extends StatelessWidget {
  const _Sep();
  @override
  Widget build(BuildContext context) => Container(
        width: 1,
        height: 20,
        margin: const EdgeInsets.symmetric(horizontal: 6),
        color: context.surfaces.border,
      );
}
