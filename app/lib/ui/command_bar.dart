import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import '../l10n/app_strings.dart';
import 'package:flutter/services.dart';

import '../editor/list_editing.dart';
import '../canvas/media_drop.dart';

import '../markdown/md_syntax.dart';
import '../model/tags.dart';
import '../markdown/md_render.dart' show inlineHighlightColour;
import '../state/app_state.dart';
import '../platform/screen_capture.dart';
import '../theme/onote_theme.dart';
import 'color_picker.dart';
import 'command_button.dart';
import 'compacting_toolbar.dart';
import 'fixed_toolbar.dart';
import 'font_picker.dart';
import 'insert_catalog.dart';
import 'object_face.dart';
import 'object_row.dart';
import 'onote_switch.dart';
import 'settings_dialog.dart';
import 'sync_cloud_button.dart';
import 'handwriting_dialog.dart';
import 'scanner_pairing_dialog.dart';
import 'update_dialog.dart';
import '../theme/tokens.dart';
import 'windows_window_frame.dart';

class _InkSizeIndicator extends SliderComponentShape {
  const _InkSizeIndicator(this.width, {this.maxWidth = 24});
  final double width;
  final double maxWidth;

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) => const Size(32, 32);

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {
    final at = center + const Offset(0, -35);
    final scale = activationAnimation.value;
    context.canvas.drawCircle(at, 16 * scale,
        Paint()..color = sliderTheme.valueIndicatorColor ?? Colors.black);
    context.canvas.drawCircle(
        at,
        width / maxWidth * 12 * scale,
        Paint()
          ..color = sliderTheme.valueIndicatorTextStyle?.color ?? Colors.white);
  }
}

/// The tabbed command bar (style guide §7 revised): Home · Insert · Draw ·
/// View. OneNote's few-clicks accessibility in Openote's calm language — a
/// slim tab row over a single command row of grouped icon buttons.
class CommandBar extends StatefulWidget {
  const CommandBar({
    super.key,
    required this.app,
    this.titlebarOnly = false,
    this.drawOnly = false,
    this.verticalDrawOnly = false,
  });
  final AppState app;
  final bool titlebarOnly;
  final bool drawOnly;
  final bool verticalDrawOnly;

  @override
  State<CommandBar> createState() => _CommandBarState();
}

/// The planner is a to-do inbox, so its toolbar entry shows the same compact
/// count as the month grid. A number is more useful than a generic calendar
/// glyph when the student has just opened the app to see what is waiting.
class _PlannerButton extends StatelessWidget {
  const _PlannerButton({required this.app});
  final AppState app;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([app, app.planner, app.study]),
    builder: _buildButton,
  );

  Widget _buildButton(BuildContext context, Widget? child) {
    final (:count, :overdue) = app.planner.badge();
    final scheme = Theme.of(context).colorScheme;
    return Stack(clipBehavior: Clip.none, children: [
      IconButton(
        icon: const Icon(Icons.calendar_month_outlined, size: 18),
        tooltip: tr(context,
            'Due today or overdue: tasks and exams, plus waiting reminders'),
        isSelected: app.showPlannerPanel,
        visualDensity: VisualDensity.compact,
        onPressed: app.togglePlannerPanel,
      ),
      if (count > 0)
        Positioned(
          right: 3,
          top: 3,
          child: IgnorePointer(
            child: Container(
              constraints: const BoxConstraints(minWidth: 14),
              padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 1),
              decoration: BoxDecoration(
                color: overdue ? scheme.error : scheme.primary,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(count > 9 ? '9+' : '$count',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      fontSize: 9,
                      height: 1,
                      fontWeight: FontWeight.w700,
                      color: overdue ? scheme.onError : scheme.onPrimary)),
            ),
          ),
        ),
    ]);
  }
}

class _CommandBarState extends State<CommandBar> {
  /// The tab the user last chose among the permanent ones.
  int _tab = 0;
  late int _drawRequest;

  @override
  void initState() {
    super.initState();
    _drawRequest = app.drawTabRequest;
    app.addListener(_followDrawing);
  }

  void _followDrawing() {
    if (_drawRequest == app.drawTabRequest) return;
    _drawRequest = app.drawTabRequest;
    if (mounted && _tab != 2) setState(() => _tab = 2);
  }

  @override
  void didUpdateWidget(CommandBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.app != app) {
      oldWidget.app.removeListener(_followDrawing);
      _drawRequest = app.drawTabRequest;
      app.addListener(_followDrawing);
    }
  }

  @override
  void dispose() {
    app.removeListener(_followDrawing);
    super.dispose();
  }

  /// Home is write and format, Insert is add, Draw is ink, and View owns page
  /// appearance and zoom. Actual stylus drawing opens Draw; hover does not.
  static const _tabs = ['Home', 'Insert', 'Draw', 'Page'];

  AppState get app => widget.app;

  Future<void> _insertScreenRegion(BuildContext context) async {
    Uint8List? bytes;
    try {
      bytes = await ScreenCapture.selectRegion();
    } on PlatformException catch (_) {
      // A cancelled or interrupted native overlay is equivalent to cancelling
      // the picker. Crucially, no stale selection is kept for the next use.
      return;
    }
    if (bytes == null || bytes.isEmpty || !context.mounted) return;
    ui.Codec? codec;
    ui.FrameInfo? frame;
    double? naturalWidth;
    double? naturalHeight;
    try {
      codec = await ui.instantiateImageCodec(bytes);
      frame = await codec.getNextFrame();
      naturalWidth = frame.image.width.toDouble();
      naturalHeight = frame.image.height.toDouble();
    } catch (_) {
      // The native selector always sends PNG, but retaining the insertion path
      // keeps a captured file useful even if a future encoder changes.
    } finally {
      frame?.image.dispose();
      codec?.dispose();
    }
    if (!context.mounted) return;
    final at = app.canvas.screenToPage(
      Offset(app.canvas.viewport.width / 2, app.canvas.viewport.height / 2),
    );
    final width = naturalWidth == null
        ? 480.0
        : naturalWidth.clamp(160.0, 720.0).toDouble();
    final height = naturalHeight != null && naturalWidth != null
        ? width * naturalHeight / naturalWidth
        : null;
    insertImageBytes(
      app,
      bytes,
      'image/png',
      at,
      width: width,
      height: height,
      naturalWidth: naturalWidth,
      naturalHeight: naturalHeight,
    );
  }

  List<Widget> _utilityControls(BuildContext context, ColorScheme scheme) => [
        // The trailing cluster COMPACTS rather than scrolling.
        //
        // Reported: "it doesnt handle resizing well (menus should
        // either compact as required or become sliding, again i
        // belive the former is cleaner)." A `Row` that overflows is
        // CLIPPED, and clipped pixels do not hit-test — so on a
        // narrow window (laptop + navigator open) the rightmost
        // buttons used to stop responding, and the horizontal-scroll
        // fix that followed traded that for "responds, but you can't
        // see it without scrolling first." `CompactingToolbar` folds
        // whatever does not fit into one "More" menu instead —
        // `alignment: end` keeps it flush against the window edge,
        // the one thing the scrolling version got right.
        Expanded(
          child: CompactingToolbar(
            alignment: MainAxisAlignment.end,
            fillAvailable: true,
            controls: [
              // Update-through-app: the "little update button" of
              // the original update feature request. Exists only when launch found a newer
              // release, and leads with the version so the tooltip
              // answers "to what?" before the click.
              if (app.updateAvailable != null)
                ToolbarControl(
                  width: 40,
                  icon: Icons.system_update_alt,
                  label: 'Update to ${app.updateAvailable!.version}…',
                  onPressed: () => showUpdateDialog(context, app),
                  inline: IconButton(
                    icon: Icon(
                      Icons.system_update_alt,
                      size: 18,
                      color: scheme.primary,
                    ),
                    tooltip: 'Update to ${app.updateAvailable!.version}…',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => showUpdateDialog(context, app),
                  ),
                ),
              ToolbarControl(
                width: 40,
                icon: Icons.search,
                label: 'Find on page',
                selected: app.findOpen,
                onPressed: app.toggleFind,
                inline: IconButton(
                  icon: const Icon(Icons.search, size: 18),
                  tooltip: tr(context, 'Find on page  (Ctrl+F)'),
                  isSelected: app.findOpen,
                  visualDensity: VisualDensity.compact,
                  onPressed: app.toggleFind,
                ),
              ),
            ],
          ),
        ),
        SyncCloudButton(app: app),
        // The calendar and handwriting stay on the device (not synced).
        if (!app.readOnly) ...[
          _PlannerButton(app: app),
          HandwritingButton(app: app),
        ],
        IconButton(
          icon: const Icon(Icons.settings_outlined, size: 18),
          tooltip: tr(context, 'Settings…'),
          visualDensity: VisualDensity.compact,
          onPressed: () => showSettingsDialog(context, app),
        ),
        const WindowsCaptionButtons(),
      ];

  List<Object?>? _lastInputs;
  Widget? _cachedBar;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _cachedBar = null;
  }

  @override
  Widget build(BuildContext context) {
    final page = app.pageProps;
    final drawing = widget.drawOnly || _tab == 2;
    final formatting = !widget.drawOnly && !widget.titlebarOnly && _tab == 0;
    final inputs = [
      app, widget.titlebarOnly, widget.drawOnly, widget.verticalDrawOnly, _tab,
      app.openPanel, app.updateAvailable, app.findOpen,
      app.pageId, objectFaceOf(app), app.canUndo, app.canRedo,
      if (formatting) ...[
        app.canFormatText, app.activeBlockFontSize, app.paragraphStyleAtCaret,
        app.activeEditor?.block.content['font'],
        app.lastColor, app.lastHighlight, ...app.marksAtCaret(),
      ],
      if (drawing) ...[
        app.tool, app.penSize, app.eraserSize, app.eraserMode, app.rulerVisible,
        app.shapeRecognition, app.hasInkSelection, app.inkEyedropperActive,
        for (final brush in [Tool.pen, Tool.ballpoint, Tool.highlighter]) ...[
          app.inkColorFor(brush), app.customInkColorFor(brush),
          app.toolbarInkColorsFor(brush).join(','),
        ],
        app.hiddenPenPresets.join(','), app.hiddenHighlighterPresets.join(','),
      ],
      if (_tab == 3 && !widget.titlebarOnly && !widget.drawOnly) ...[
        page.layout, page.paperSize, page.landscape, page.background,
        app.hasPdfSlideContent, app.splitViewEnabled,
        for (final id in app.selectedIds)
          (id, app.blocks.where((block) => block.id == id).firstOrNull?.type),
      ],
    ];
    final cached = _cachedBar;
    if (cached != null && listEquals(_lastInputs, inputs)) return cached;
    _lastInputs = inputs;
    return _cachedBar = _buildBar(context);
  }

  Widget _buildBar(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (widget.drawOnly) {
      return Material(
        color: scheme.surface,
        child: RibbonLabels(
          visible: true,
          compact: true,
          child: SingleChildScrollView(
            child: _drawRow(context, vertical: widget.verticalDrawOnly),
          ),
        ),
      );
    }
    if (widget.titlebarOnly) {
      final window = WindowsWindowFrame.of(context);
      return Material(
        color: scheme.surface,
        child: SizedBox(
          height: 36,
          child: Row(children: [
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanStart: (_) => window?.beginDrag(),
                onDoubleTap: window?.maximize,
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 12),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: AppText('Openote'),
                  ),
                ),
              ),
            ),
            SyncCloudButton(app: app),
            _PlannerButton(app: app),
            if (!app.flashcardsOpen) HandwritingButton(app: app),
            IconButton(
              icon: const Icon(Icons.settings_outlined, size: 18),
              tooltip: tr(context, 'Settings…'),
              visualDensity: VisualDensity.compact,
              onPressed: () => showSettingsDialog(context, app),
            ),
            const WindowsCaptionButtons(),
          ]),
        ),
      );
    }
    if (app.readOnly) {
      // The browser view: nothing to edit, so only find, sync and settings.
      return Container(
        height: 40,
        decoration: BoxDecoration(
          color: scheme.surface,
          border: Border(
            bottom: BorderSide(color: Theme.of(context).dividerColor),
          ),
        ),
        child: Row(children: _utilityControls(context, scheme)),
      );
    }
    return Container(
      decoration: BoxDecoration(
        color: scheme.surface,
        border: Border(
          bottom: BorderSide(color: Theme.of(context).dividerColor),
        ),
      ),
      child: Column(
        children: [
          // ── Tab row ──
          SizedBox(
            height: 32,
            child: LayoutBuilder(builder: (context, constraints) {
              final compactTabRow = constraints.maxWidth < 700;
              return Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.fullscreen, size: 18),
                    tooltip: tr(context, 'Writing mode'),
                    visualDensity: VisualDensity.compact,
                    constraints: compactTabRow
                        ? const BoxConstraints.tightFor(width: 36, height: 32)
                        : null,
                    padding: compactTabRow ? EdgeInsets.zero : null,
                    onPressed: () => app.setWritingMode(true),
                  ),
                  IconButton(
                    icon: const Icon(Icons.undo, size: 18),
                    tooltip: tr(context, 'Undo  (Ctrl+Z)'),
                    visualDensity: VisualDensity.compact,
                    constraints: compactTabRow
                        ? const BoxConstraints.tightFor(width: 36, height: 32)
                        : null,
                    padding: compactTabRow ? EdgeInsets.zero : null,
                    onPressed: app.canUndo ? app.undo : null,
                  ),
                  IconButton(
                    icon: const Icon(Icons.redo, size: 18),
                    tooltip: tr(context, 'Redo  (Ctrl+Y)'),
                    visualDensity: VisualDensity.compact,
                    constraints: compactTabRow
                        ? const BoxConstraints.tightFor(width: 36, height: 32)
                        : null,
                    padding: compactTabRow ? EdgeInsets.zero : null,
                    onPressed: app.canRedo ? app.redo : null,
                  ),
                  const SizedBox(width: 4),
                  // **No leading gutter.** A fixed chrome region runs to the edge
                  // of the region it owns (§7d); the first control's own padding
                  // is the optical margin. An extra 6px here made the toolbar
                  // look inset from the window — a floating strip rather than
                  // part of the frame — and cost hit area at the screen edge,
                  // which is the one place a pointer can be thrown at infinitely
                  // fast (Fitts's law) and always land.
                  for (var i = 0; i < _tabs.length; i++)
                    _tabButton(scheme, i, _tabs[i], compact: compactTabRow),
                  // **A badge, not a tab.** It says what the row below is
                  // about and it cannot be pressed, so there is nothing here to
                  // be moved onto and nothing to be moved back from. It sits
                  // where the old Maths tab sat, deliberately: same place,
                  // opposite kind.
                  if (objectFaceOf(app) == ObjectFace.equation)
                    const _SubjectBadge(
                        icon: Icons.functions, label: 'Equation'),
                  const Spacer(),
                  if (WindowsWindowFrame.of(context)?.customChrome != true)
                    ..._utilityControls(context, scheme),
                ],
              );
            }),
          ),
          // ── Command row ──
          // Horizontally scrollable so a narrow window scrolls the controls
          // instead of throwing a RenderFlex overflow (style guide §7).
          LayoutBuilder(builder: (context, constraints) {
            final labels = constraints.maxWidth >= OnoteSize.ribbonLabelWidth;
            return RibbonLabels(
              visible: labels,
              child: Container(
            height: labels ? OnoteSize.ribbon : OnoteSize.ribbonCompact,
            // Flush left for the same reason as the tab row above it, so the
            // two rows share an edge instead of being inset by different
            // amounts. `IconButton` brings its own 8px, which is the margin.
            alignment: Alignment.centerLeft,
            // Tab switches animate (PLANNING "Consistency/UX": "animation
            // switching between menus"): the outgoing row fades as the new
            // one fades in with a small upward drift — same 150ms register
            // as the dialog transition, so the app has ONE sense of motion.
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 150),
              switchInCurve: Curves.easeOut,
              switchOutCurve: Curves.easeIn,
              transitionBuilder: (child, anim) => FadeTransition(
                opacity: anim,
                child: SlideTransition(
                  position: Tween<Offset>(
                    begin: const Offset(0, 0.15),
                    end: Offset.zero,
                  ).animate(anim),
                  child: child,
                ),
              ),
              layoutBuilder: (current, previous) => Stack(
                alignment: Alignment.centerLeft,
                children: [...previous, if (current != null) current],
              ),
              child: KeyedSubtree(
                key: ValueKey(_tab),
                child: _tab == 1
                    ? _insertRow(context)
                    : _tab == 2
                        ? _drawRow(context)
                        : _tab == 3
                            ? PageFace(app: app)
                            : _homeRow(context),
              ),
            ),
          ),
            );
          }),
        ],
      ),
    );
  }

  /// Home after the original's ribbon: style, font and size as fields, the
  /// marks as plain glyphs, colours as split buttons, the kinds of line, and
  /// Tag at the end. Every command keeps its place and greys out with no
  /// text box, so the row never changes shape under the pointer.
  Widget _homeRow(BuildContext context) {
    final canFormat = app.canFormatText;
    final why = tr(context, 'Click into a text box first');
    final active = app.marksAtCaret();
    Widget glyph(IconData icon, String name, VoidCallback fn,
            [MdInline? mark]) =>
        _HomeGlyph(
          icon: icon,
          tooltip: canFormat ? tr(context, name) : why,
          selected: mark != null && active.contains(mark),
          onPressed: canFormat ? fn : null,
        );
    final dark = Theme.of(context).brightness == Brightness.dark;
    final currentColor =
        onoteColorFromHex(app.lastColor) ?? context.surfaces.textPrimary;
    final currentHighlight = inlineHighlightColour(app.lastHighlight, dark);
    Future<void> pickColour() async {
      final value = await showOnoteColorPicker(context, app,
          initial: app.lastColor, title: tr(context, 'Text colour'));
      if (value != null) app.applyTextColor(value);
    }

    Future<void> pickHighlight() async {
      final value = await showOnoteColorPicker(context, app,
          initial: app.lastHighlight, title: tr(context, 'Highlight'));
      if (value != null) app.applyHighlightColor(value);
    }

    return FixedToolbar(children: [
      _StyleField(app: app, enabled: canFormat),
      _FontField(app: app, enabled: canFormat),
      _FontSizeField(app: app, enabled: canFormat),
      const _Div(),
      glyph(Icons.format_bold, 'Bold  (Ctrl+B)', () => app.wrapSelection('**'),
          MdInline.bold),
      glyph(Icons.format_italic, 'Italic  (Ctrl+I)',
          () => app.wrapSelection('*'), MdInline.italic),
      glyph(Icons.format_underlined, 'Underline  (Ctrl+U)',
          () => app.wrapSelection('++'), MdInline.underline),
      glyph(Icons.strikethrough_s, 'Strikethrough',
          () => app.wrapSelection('~~'), MdInline.strike),
      glyph(Icons.subscript, 'Subscript', () => app.wrapSelection('~'),
          MdInline.subscript),
      glyph(Icons.superscript, 'Superscript', () => app.wrapSelection('^'),
          MdInline.superscript),
      const _Div(),
      _ColourSplit(
        icon: Icons.format_color_text,
        tooltip: canFormat ? tr(context, 'Text colour') : why,
        colour: currentColor,
        onApply: canFormat ? () => app.applyTextColor(app.lastColor) : null,
        onPick: canFormat ? pickColour : null,
      ),
      _ColourSplit(
        icon: Icons.border_color,
        tooltip: canFormat ? tr(context, 'Highlight') : why,
        colour: currentHighlight,
        lit: active.contains(MdInline.highlight) ||
            active.contains(MdInline.highlightColour),
        onApply: canFormat ? app.toggleHighlight : null,
        onPick: canFormat ? pickHighlight : null,
      ),
      glyph(Icons.cleaning_services_outlined, 'Clear formatting',
          app.clearInlineFormatting),
      const _Div(),
      glyph(Icons.format_list_bulleted, 'Bullet list',
          () => app.toggleList(ListKind.bullet)),
      glyph(Icons.format_list_numbered, 'Numbered list',
          () => app.toggleList(ListKind.numbered)),
      glyph(Icons.check_box_outlined, 'Checkbox',
          () => app.toggleList(ListKind.checkbox)),
      glyph(Icons.horizontal_rule, 'Horizontal line', app.insertRuleBelow),
      const _Div(),
      _TagButton(app: app, enabled: canFormat, why: why),
    ]);
  }

  // ── INSERT ────────────────────────────────────────────────────────────

  Widget _tabButton(ColorScheme scheme, int i, String label,
      {bool compact = false}) {
    final on = _tab == i;
    return InkWell(
      borderRadius: OnoteRadius.mdAll,
      mouseCursor: WidgetStateMouseCursor.clickable,
      // **The one thing that writes `_tab`.** Nothing else in the app may,
      // which is the whole of the answer to "don't force any navigation".
      onTap: () => setState(() => _tab = i),
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: compact ? 4 : 12),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              width: 2,
              color: on ? scheme.primary : Colors.transparent,
            ),
          ),
        ),
        child: AppText(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: on ? FontWeight.w600 : FontWeight.w400,
            color: on ? scheme.primary : null,
          ),
        ),
      ),
    );
  }

  /// **Insert renders the catalog** — the same list the canvas's right-click
  /// menu renders, so the two cannot say different things.
  ///
  /// Three groups separated by the bar's own hairline. No printed captions:
  /// only this tab would need them, and a command row that is taller on one
  /// tab than the others moves the layout under your pointer as you switch.
  /// **One row, thirteen buttons, each with its word** — the shape this row
  /// has always had, restored at the owner's request after a release that
  /// split it into three groups and took the words off four of them.
  ///
  /// The grouping did not go away: it is what the right-click menu shows as
  /// three short columns, which is a shape a menu can carry and a row cannot.
  /// [kRibbonOrder] is the row's own order, and a test pins it against the
  /// catalog so the two cannot drift.
  /// The width one [InsertItem] needs inline — measured, not guessed, the
  /// same rule `CompactingToolbar`'s own doc comment sets out: a
  /// `CommandButton` costs 40px plus 12px per character of its label (its
  /// fixed padding and icon against `OnoteType.small`'s own metrics — see
  /// `compacting_toolbar_test.dart`'s width-guard test for how these
  /// constants get caught if a theme change ever moves them), a label-less
  /// entry is the same 40px every compact `IconButton` in this app
  /// measures, +22 for the split button's own dropdown arrow when the item
  /// has [InsertItem.extras], +2 for `_InsertButton`'s own trailing gap.
  static double _insertItemWidth(InsertItem item) {
    // Matches the actual compact TextButton metric (18px icon, 8px icon/text
    // gap and 2 × 16px padding). The old 12px-per-character estimate reserved
    // almost twice the room a small-label glyph occupies, which is why Page
    // Link, Page Window and Template were folded despite blank ribbon space.
    final base = item.showLabel ? 52 + item.label.length * 6.8 : 40;
    return base + (item.extras.isEmpty ? 0 : 22) + 2;
  }

  Widget _insertRow(BuildContext context) {
    final controls = <ToolbarControl>[
      // These two are deliberately first: they are physical input routes,
      // not an occasional insert variant, so they remain visible on a
      // laptop-width ribbon before lower-frequency catalogue commands fold.
      ToolbarControl(
        id: 'screen-clip',
        width: 92,
        icon: Icons.screenshot_monitor_outlined,
        label: 'Screen clip',
        inline: CommandButton(
          icon: Icons.screenshot_monitor_outlined,
          label: 'Screen',
          onPressed: () => _insertScreenRegion(context),
        ),
        onPressed: () => _insertScreenRegion(context),
      ),
      ToolbarControl(
        id: 'scan-from-phone',
        width: 88,
        icon: Icons.document_scanner_outlined,
        label: 'Scan from phone',
        inline: CommandButton(
          icon: Icons.document_scanner_outlined,
          label: 'Phone',
          onPressed: () => showScannerPairingDialog(context, app),
        ),
        onPressed: () => showScannerPairingDialog(context, app),
      ),
      // Keep page links beside the everyday input
      // controls. They are not optional overflow: people use them to build
      // a page, and the corrected width calculation above lets them stay
      // visible whenever the physical ribbon has room.
      for (final item in kInsertRibbon.where(
        (item) => const {
          'pagelink',
        }.contains(item.id),
      ))
        _insertToolbarControl(context, item),
      for (final item in kInsertRibbon.where(
        (item) => !const {
          'pagelink',
        }.contains(item.id),
      ))
        _insertToolbarControl(context, item),
    ];
    const creation = {'equation', 'table', 'code', 'board'};
    return FixedToolbar(children: [
      for (final control in controls)
        if (control.id == 'screen-clip' || control.id == 'scan-from-phone' ||
            control.id == 'pagelink' || control.id == 'text')
          control.inline,
      const _Div(),
      for (final control in controls)
        if (creation.contains(control.id)) control.inline,
      const _Div(),
      for (final control in controls)
        if (control.id != 'screen-clip' && control.id != 'scan-from-phone' &&
            control.id != 'pagelink' && control.id != 'text' &&
            !creation.contains(control.id))
          control.inline,
    ]);
  }

  ToolbarControl _insertToolbarControl(BuildContext context, InsertItem item) =>
      ToolbarControl(
        id: item.id,
        width: _insertItemWidth(item),
        icon: item.icon,
        label: item.label,
        inline: _InsertButton(app: app, item: item),
        onPressed: () => item.run(context, app, insertAnchor(app, item)),
        submenu: item.extras.isEmpty
            ? null
            : [
                // The split button's own MAIN half, first — folding
                // must not cost the item the one action it already
                // had before it grew a dropdown arrow.
                ToolbarSubmenuItem(
                  icon: item.icon,
                  label: item.label,
                  onPressed: () =>
                      item.run(context, app, insertAnchor(app, item)),
                ),
                for (final extra in item.extras)
                  ToolbarSubmenuItem(
                    icon: extra.icon,
                    label: extra.label,
                    onPressed: () =>
                        extra.run(context, app, insertAnchor(app, extra)),
                  ),
              ],
      );

  RelativeRect _colourMenuPosition(
      BuildContext context, Offset globalPosition) {
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    return RelativeRect.fromRect(
      Rect.fromLTWH(globalPosition.dx, globalPosition.dy + 18, 1, 1),
      Offset.zero & overlay.size,
    );
  }

  Future<void> _showToolbarColourMenu(
    BuildContext context,
    Offset globalPosition,
    Tool brush,
    String hex,
  ) async {
    final action = await showMenu<String>(
      context: context,
      position: _colourMenuPosition(context, globalPosition),
      items: const [
        PopupMenuItem(
          value: 'edit',
          child: Row(
            children: [
              Icon(Icons.palette_outlined, size: 18),
              SizedBox(width: 9),
              AppText('Edit colour'),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'remove',
          child: Row(
            children: [
              Icon(Icons.delete_outline, size: 18),
              SizedBox(width: 9),
              AppText('Remove from toolbar'),
            ],
          ),
        ),
      ],
    );
    if (!context.mounted || action == null) return;
    switch (action) {
      case 'edit':
        final edited = await showOnoteColorPicker(
          context,
          app,
          initial: hex,
          title: brush == Tool.highlighter
              ? tr(context, 'Highlighter colour')
              : tr(context, 'Pen colour'),
        );
        if (!mounted || edited == null) return;
        app.removeToolbarInkColor(hex, brush);
        app.addToolbarInkColor(edited, brush);
      case 'remove':
        app.removeToolbarInkColor(hex, brush);
    }
  }

  /// The pinned-colour target is deliberately a little larger than the dot.
  /// Apart from making it easier to right-click with a pen, the generous hit
  /// target keeps a dragged dot from being dropped in the tiny gap between two
  /// colours instead of on the colour it should precede.
  Widget _toolbarColourDot(
    Color color, {
    required bool active,
    required bool target,
    required ColorScheme scheme,
  }) =>
      AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
        width: 24,
        height: 24,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: target ? scheme.primary.withValues(alpha: .12) : null,
        ),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          width: target ? 20 : 18,
          height: target ? 20 : 18,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            border: Border.all(
              color: target || active ? scheme.primary : Colors.transparent,
              width: target ? 2.5 : 2,
            ),
          ),
        ),
      );

  Widget _drawRow(BuildContext context, {bool vertical = false}) {
    final scheme = Theme.of(context).colorScheme;
    final writingLabels = widget.drawOnly;
    Widget toolButton(Tool t, IconData icon, String tip, {String? shortLabel}) =>
        CommandButton(
          icon: icon,
          label: writingLabels && shortLabel != null
              ? shortLabel
              : tip.split(RegExp(r'  \(| — ')).first,
          tooltip: tip,
          selected: app.tool == t,
          onPressed: () => app.setTool(t),
        );
    Widget drawToggle(IconData icon, String label, String tip, bool selected,
        VoidCallback onPressed, {Key? key}) {
      if (writingLabels) {
        return CommandButton(
          key: key,
          icon: icon,
          label: label,
          tooltip: tip,
          selected: selected,
          onPressed: onPressed,
        );
      }
      return IconButton(
        key: key,
        icon: Icon(icon, size: OnoteIcon.sm),
        tooltip: tr(context, tip),
        isSelected: selected,
        style: IconButton.styleFrom(
          backgroundColor: selected
              ? scheme.primary.withValues(alpha: OnoteAlpha.selected)
              : null,
          foregroundColor: selected ? scheme.primary : null,
        ),
        visualDensity: VisualDensity.compact,
        onPressed: onPressed,
      );
    }
    // The swatches also appear with ink selected, so a lassoed diagram can be
    // recoloured without first re-picking the pen.
    final inkActive = app.tool == Tool.pen ||
        app.tool == Tool.ballpoint ||
        app.tool == Tool.highlighter ||
        app.tool == Tool.shape ||
        app.hasInkSelection;
    final colors = OnoteColors.drawingColors(
      dark: Theme.of(context).brightness == Brightness.dark,
      highlighter: app.tool == Tool.highlighter,
    );
    final colourTool =
        app.tool == Tool.highlighter ? Tool.highlighter : Tool.pen;
    final activeColour = app.inkColorFor(colourTool);
    final activeCustomColour = app.customInkColorFor(colourTool);
    Widget gap([double size = 4]) =>
        SizedBox(width: vertical ? 0 : size, height: vertical ? size : 0);
    Widget sizeSlider({required Key key, bool eraser = false}) {
      final sizes = eraser
          ? const [4.0, 12.0, 24.0, 48.0, 80.0]
          : const [0.5, 1.5, 2.5, 6.0, 10.0];
      final width = eraser ? app.eraserSize : app.penSize;
      var closest = 0;
      for (var i = 1; i < sizes.length; i++) {
        if ((sizes[i] - width).abs() < (sizes[closest] - width).abs()) {
          closest = i;
        }
      }
      final slider = SliderTheme(
        data: SliderTheme.of(context).copyWith(
          trackHeight: 4,
          thumbShape: const RoundSliderThumbShape(
              enabledThumbRadius: 7, elevation: 1, pressedElevation: 2),
          activeTrackColor: scheme.primary,
          inactiveTrackColor: scheme.outlineVariant,
          activeTickMarkColor: scheme.onPrimary,
          inactiveTickMarkColor: scheme.outline,
          valueIndicatorShape:
              _InkSizeIndicator(width, maxWidth: eraser ? 80 : 24),
        ),
        child: Slider(
          key: key,
          value: closest.toDouble(),
          min: 0,
          max: (sizes.length - 1).toDouble(),
          divisions: sizes.length - 1,
          label: '${width.toStringAsFixed(1)} px',
          semanticFormatterCallback: (value) => '${sizes[value.round()]} px',
          onChanged: (value) => eraser
              ? app.setEraserSize(sizes[value.round()])
              : app.setInkSize(sizes[value.round()]),
        ),
      );
      return SizedBox(
        width: vertical ? OnoteSize.writingRail : OnoteSize.inkSizeControl,
        child: writingLabels
            ? Column(mainAxisSize: MainAxisSize.min, children: [
                slider,
                AppText(eraser ? 'Eraser size' : 'Pen width',
                    style: OnoteType.small),
              ])
            : slider,
      );
    }

    void useCustomColour(String value) {
      final opaque = value.replaceFirst('#', '').substring(0, 6).toUpperCase();
      app.setCustomInkColor(opaque);
      if (app.hasInkSelection) app.recolorSelectedInk('#$opaque');
    }

    Future<void> pickCustomColour() async {
      final preset = colors[activeColour % colors.length];
      final initial = activeCustomColour ??
          (preset.toARGB32() & 0xFFFFFF)
              .toRadixString(16)
              .padLeft(6, '0')
              .toUpperCase();
      final picked = await showOnoteColorPicker(
        context,
        app,
        initial: initial,
        title: app.tool == Tool.highlighter
            ? tr(context, 'Highlighter colour')
            : tr(context, 'Pen colour'),
        onChanged: useCustomColour,
        onAddToToolbar: (hex) => app.addToolbarInkColor(hex, colourTool),
      );
      if (picked != null) useCustomColour(picked);
    }

    final swatches = <Widget>[
      for (final (i, c) in colors.indexed
          .where((entry) => app.toolbarPresetVisible(colourTool, entry.$1)))
        Padding(
          padding: vertical
              ? const EdgeInsets.all(OnoteSpace.x1)
              : const EdgeInsets.symmetric(horizontal: OnoteSpace.x1),
          child: InkWell(
            key: ValueKey('ink-preset-$i'),
            borderRadius: BorderRadius.circular(99),
            onSecondaryTapDown: (details) async {
              final remove = await showMenu<bool>(
                context: context,
                position:
                    _colourMenuPosition(context, details.globalPosition),
                items: const [
                  PopupMenuItem(value: true, child: AppText('Remove colour'))
                ],
              );
              if (remove == true) app.hideToolbarPreset(colourTool, i);
            },
            onTap: () {
              app.setInkColor(i);
              // With ink selected (typically just lassoed), a colour click
              // recolours it rather than only arming the next stroke —
              // recolouring after the fact is most of why you lasso a
              // diagram (INK-7).
              if (app.hasInkSelection) {
                app.recolorSelectedInk(
                  '#'
                  '${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}',
                );
              } else {
                app.refresh();
              }
            },
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  key: ValueKey('pen-swatch-$i'),
                  width: 18,
                  height: 18,
                  decoration: BoxDecoration(
                    color: c,
                    shape: BoxShape.circle,
                    border: Border.all(
                      width: 2,
                      color: activeCustomColour == null && activeColour == i
                          ? scheme.primary
                          : i == 0 && colourTool != Tool.highlighter
                              ? scheme.outline
                              : Colors.transparent,
                    ),
                  ),
                ),
                if (i == 0 && colourTool != Tool.highlighter)
                  Positioned(
                    right: -3,
                    bottom: -3,
                    child: Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: scheme.surface,
                        shape: BoxShape.circle,
                        border: Border.all(color: scheme.outline, width: 1),
                      ),
                      child: Icon(
                        Icons.auto_awesome,
                        size: 5,
                        color: scheme.onSurface,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      // Pinned colours are explicitly added from the picker. Recent
      // colours never appear here merely because they were sampled.
      for (final hex in app.toolbarInkColorsFor(colourTool))
        if (onoteColorFromHex(hex) case final custom?)
          Padding(
            padding: vertical
                ? const EdgeInsets.all(OnoteSpace.x1)
                : const EdgeInsets.symmetric(horizontal: OnoteSpace.x1),
            child: Tooltip(
              message: 'Use colour / right-click to remove',
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => useCustomColour(hex),
                onSecondaryTapDown: (details) => _showToolbarColourMenu(
                    context, details.globalPosition, colourTool, hex),
                child: _toolbarColourDot(custom,
                    active: activeCustomColour == hex,
                    target: false,
                    scheme: scheme),
              ),
            ),
          ),
    ];

    final tools = <Widget>[
      toolButton(Tool.select, Icons.near_me_outlined, 'Select / move  (V)',
          shortLabel: 'Select'),
      toolButton(Tool.pen, Icons.brush_outlined, 'Pen  (P)'),
      toolButton(Tool.ballpoint, Icons.edit, 'Ballpoint — constant width'),
      toolButton(
        Tool.highlighter,
        Icons.border_color_outlined,
        'Highlighter  (H)',
      ),
      toolButton(
        Tool.eraser,
        Icons.cleaning_services_outlined,
        'Eraser  (E)',
      ),
      toolButton(Tool.lasso, Icons.gesture_outlined, 'Lasso-select ink',
          shortLabel: 'Lasso'),
      drawToggle(
        Icons.category_outlined,
        'Shapes',
        'Shape recognition — draw with the pen and hold',
        app.shapeRecognition,
        () => app.setShapeRecognition(!app.shapeRecognition),
      ),
      drawToggle(
        Icons.straighten_outlined,
        'Ruler',
        'Ruler — drag the grip, pinch to resize or rotate',
        app.rulerVisible,
        () => app.setRulerVisible(!app.rulerVisible),
      ),
    ];
    final options = <Widget>[
      if (inkActive) ...[
        if (vertical)
          for (var i = 0; i < swatches.length; i += 3)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: swatches.skip(i).take(3).toList(),
            )
        else if (writingLabels)
          Wrap(alignment: WrapAlignment.center, children: swatches)
        else
          ...swatches,
        gap(writingLabels ? OnoteSpace.x2 : OnoteSpace.x7),
        Container(
          padding: const EdgeInsets.all(2),
          decoration: vertical
              ? null
              : BoxDecoration(
                  color: scheme.primary.withValues(alpha: .055),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: scheme.outline.withValues(alpha: .22)),
                ),
          child: Flex(
            direction: vertical ? Axis.vertical : Axis.horizontal,
            mainAxisSize: MainAxisSize.min,
            children: [
              InkWell(
                key: const ValueKey('pen-active-colour'),
                borderRadius: BorderRadius.circular(99),
                onTap: pickCustomColour,
                child: Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    color: activeCustomColour == null
                        ? colors[activeColour % colors.length]
                        : onoteColorFromHex(activeCustomColour),
                    shape: BoxShape.circle,
                    border: Border.all(color: scheme.primary, width: 2),
                  ),
                ),
              ),
              drawToggle(
                Icons.colorize_outlined,
                'Sample',
                app.inkEyedropperActive
                    ? 'Cancel colour sampler'
                    : 'Pick a colour from the page',
                app.inkEyedropperActive,
                () => app.setInkEyedropperActive(!app.inkEyedropperActive),
                key: const ValueKey('pen-eyedropper'),
              ),
              drawToggle(
                Icons.palette_outlined,
                'Mix',
                'Mix a custom colour',
                false,
                pickCustomColour,
                key: const ValueKey('pen-colour-picker'),
              ),
            ],
          ),
        ),
        gap(6),
        sizeSlider(key: const ValueKey('ink-size')),
      ] else if (app.tool == Tool.eraser) ...[
        if (vertical) ...[
          drawToggle(Icons.crop_free, 'Area', 'Area',
              app.eraserMode == EraserMode.area,
              () => app.setEraserMode(EraserMode.area)),
          drawToggle(Icons.gesture_outlined, 'Whole stroke', 'Whole stroke',
              app.eraserMode == EraserMode.stroke,
              () => app.setEraserMode(EraserMode.stroke)),
        ] else
          SizedBox(
            height: OnoteSize.ribbon,
            child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  InkWell(
                    hoverColor: Colors.transparent,
                    onTap: () => app.setEraserMode(EraserMode.area),
                    child: SizedBox(
                      width: 48,
                      height: 44,
                      child: Center(
                          child: AnimatedDefaultTextStyle(
                        duration: MediaQuery.disableAnimationsOf(context)
                            ? Duration.zero
                            : const Duration(milliseconds: 160),
                        style: OnoteType.uiStrong.copyWith(
                          fontSize: app.eraserMode == EraserMode.area ? 14 : 13,
                          height: app.eraserMode == EraserMode.area
                              ? 18 / 14
                              : 18 / 13,
                          color: app.eraserMode == EraserMode.area
                              ? scheme.primary
                              : scheme.onSurfaceVariant,
                        ),
                        child: const AppText('Area'),
                      )),
                    ),
                  ),
                  OnoteSwitch(
                    key: const ValueKey('eraser-mode'),
                    compact: true,
                    value: app.eraserMode == EraserMode.stroke,
                    onChanged: (value) => app.setEraserMode(
                        value ? EraserMode.stroke : EraserMode.area),
                  ),
                  InkWell(
                    hoverColor: Colors.transparent,
                    onTap: () => app.setEraserMode(EraserMode.stroke),
                    child: SizedBox(
                      width: 106,
                      height: 44,
                      child: Center(
                          child: AnimatedDefaultTextStyle(
                        duration: MediaQuery.disableAnimationsOf(context)
                            ? Duration.zero
                            : const Duration(milliseconds: 160),
                        style: OnoteType.uiStrong.copyWith(
                          fontSize: app.eraserMode == EraserMode.stroke ? 14 : 13,
                          height: app.eraserMode == EraserMode.stroke
                              ? 18 / 14
                              : 18 / 13,
                          color: app.eraserMode == EraserMode.stroke
                              ? scheme.primary
                              : scheme.onSurfaceVariant,
                        ),
                        child: const AppText('Whole stroke'),
                      )),
                    ),
                  ),
                ],
            ),
          ),
        sizeSlider(key: const ValueKey('eraser-size'), eraser: true),
      ],
    ];
    if (vertical) {
      return Column(mainAxisSize: MainAxisSize.min, children: [
        ...tools,
        if (options.isNotEmpty) ...[const _Div(vertical: true), ...options],
      ]);
    }
    if (writingLabels) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: OnoteSpace.x1),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Wrap(alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center, children: tools),
          if (options.isNotEmpty)
            Wrap(alignment: WrapAlignment.center,
                crossAxisAlignment: WrapCrossAlignment.center, children: options),
        ]),
      );
    }
    return FixedToolbar(children: [
      ...tools,
      const _Div(),
      ...options,
      gap(12),
      gap(),
    ]);
  }
}

/// `H2` / `H3` on the Home row.
///
/// Thin wrapper over [CommandTextButton] so the call sites keep their
/// positional shorthand; the colours and metrics come from the shared control,
/// which is what stops the two heading buttons rendering in the accent while
/// the bold/italic icons beside them render in ink.
class _Div extends StatelessWidget {
  const _Div({this.vertical = false});
  final bool vertical;
  @override
  Widget build(BuildContext context) => Container(
        width: vertical ? 22 : 1,
        height: vertical ? 1 : 22,
        margin: vertical
            ? const EdgeInsets.symmetric(vertical: 8)
            : const EdgeInsets.symmetric(horizontal: 8),
        color: Theme.of(context).dividerColor,
      );
}

/// An icon-only Home command, as the original draws it: no name under the
/// glyph, the accent and a light fill only when it is on.
class _HomeGlyph extends StatelessWidget {
  const _HomeGlyph({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.selected = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final s = context.surfaces;
    final primary = Theme.of(context).colorScheme.primary;
    final side = RibbonLabels.of(context) == true ? 36.0 : 30.0;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 1),
      child: IconButton(
        icon: Icon(icon),
        iconSize: side == 36 ? 22 : 18,
        tooltip: tooltip,
        isSelected: selected,
        onPressed: onPressed,
        style: IconButton.styleFrom(
          foregroundColor: selected ? primary : s.textPrimary,
          disabledForegroundColor: s.textDisabled,
          backgroundColor:
              selected ? primary.withValues(alpha: OnoteAlpha.selected) : null,
          fixedSize: Size(side, side),
          minimumSize: Size(side, side),
          padding: EdgeInsets.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        ),
      ),
    );
  }
}

/// A bordered field that shows a value and a ▾: Style, Font and Size.
class _ValueField extends StatelessWidget {
  const _ValueField({
    required this.width,
    required this.value,
    required this.tooltip,
    required this.onPressed,
  });

  final double width;
  final String value;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final s = context.surfaces;
    final fg = onPressed != null ? s.textPrimary : s.textDisabled;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Tooltip(
        message: tooltip,
        child: InkWell(
          mouseCursor: SystemMouseCursors.click,
          hoverColor: s.textPrimary.withValues(alpha: .06),
          borderRadius: BorderRadius.circular(6),
          onTap: onPressed,
          child: Container(
            width: width,
            height: 30,
            padding: const EdgeInsets.only(left: 8, right: 4),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: s.border),
            ),
            child: Row(children: [
              Expanded(
                child: AppText(value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: fg)),
              ),
              Icon(Icons.arrow_drop_down, size: 16, color: fg),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Opens [menu]'s anchor from a [_ValueField].
VoidCallback? _toggle(MenuController menu, bool enabled) => enabled
    ? () => menu.isOpen ? menu.close() : menu.open()
    : null;

/// **Style**: normal text, three headings and a quote in one menu, each drawn
/// as it looks with its Markdown shortcut beside it.
class _StyleField extends StatelessWidget {
  const _StyleField({required this.app, required this.enabled});
  final AppState app;
  final bool enabled;

  static const styles = [
    ('', 'Normal text'),
    ('# ', 'Heading 1'),
    ('## ', 'Heading 2'),
    ('### ', 'Heading 3'),
    ('> ', 'Quote'),
  ];

  static TextStyle _look(String prefix, BuildContext context) =>
      switch (prefix) {
        '# ' => const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
        '## ' => const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        '### ' => const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        '> ' => TextStyle(
            fontSize: 13,
            fontStyle: FontStyle.italic,
            color: context.surfaces.textSecondary),
        _ => const TextStyle(fontSize: 13),
      };

  @override
  Widget build(BuildContext context) {
    final current = enabled ? app.paragraphStyleAtCaret : '';
    final name = styles
        .firstWhere((s) => s.$1 == current, orElse: () => styles.first)
        .$2;
    return MenuAnchor(
      builder: (context, menu, _) => _ValueField(
        width: 128,
        value: tr(context, name),
        tooltip: tr(context,
            enabled ? 'Paragraph style' : 'Click into a text box first'),
        onPressed: _toggle(menu, enabled),
      ),
      menuChildren: [
        for (final (prefix, label) in styles)
          MenuItemButton(
            onPressed: () => app.setParagraphStyle(prefix),
            trailingIcon: prefix.isEmpty
                ? null
                : Text(prefix.trim(),
                    style: TextStyle(
                        fontFamily: 'JetBrains Mono',
                        fontSize: 11,
                        color: context.surfaces.textSecondary)),
            child: Container(
              constraints: const BoxConstraints(minWidth: 140),
              padding: prefix == '> '
                  ? const EdgeInsets.only(left: 8)
                  : EdgeInsets.zero,
              decoration: prefix == '> '
                  ? BoxDecoration(
                      border: Border(
                          left: BorderSide(
                              color: context.surfaces.border, width: 3)))
                  : null,
              child: AppText(label, style: _look(prefix, context)),
            ),
          ),
      ],
    );
  }
}

/// **Font**: the box's font by name.
class _FontField extends StatelessWidget {
  const _FontField({required this.app, required this.enabled});
  final AppState app;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final font = enabled
        ? app.activeEditor?.block.content['font'] as String?
        : null;
    return _ValueField(
      width: 124,
      value: font ?? OnoteType.family,
      tooltip:
          tr(context, enabled ? 'Text font…' : 'Click into a text box first'),
      onPressed: enabled
          ? () async {
              final f = await showFontPicker(context, current: font);
              if (f != null) app.setActiveBlockFont(f);
            }
          : null,
    );
  }
}

/// Font-size control for the text block being edited (TEXT-1).
///
/// A dropdown of the sizes people actually use, plus the current value shown
/// even when it came from an import — OneNote pages carry per-box sizes, and
/// before this there was no way to see or change them.
class _FontSizeField extends StatelessWidget {
  const _FontSizeField({required this.app, required this.enabled});
  final AppState app;
  final bool enabled;

  static const _sizes = <double>[
    8, 9, 10, 11, 12, 14, 16, 18, 20, 24, 28, 36, 48, //
  ];

  @override
  Widget build(BuildContext context) {
    // Stored px → pt for display; null means "the theme default".
    final px = app.activeBlockFontSize;
    final pt = px == null ? null : px * 72.0 / 120.0;
    final label = !enabled || pt == null
        ? '–'
        : '${pt % 1 == 0 ? pt.toStringAsFixed(0) : pt.toStringAsFixed(1)} pt';
    return MenuAnchor(
      builder: (context, menu, _) => _ValueField(
        width: 72,
        value: label,
        tooltip: tr(context,
            enabled ? 'Text size (points)' : 'Click into a text box first'),
        onPressed: _toggle(menu, enabled),
      ),
      menuChildren: [
        MenuItemButton(
          onPressed: () => app.setActiveBlockFontSize(null),
          child: const AppText('Default'),
        ),
        for (final s in _sizes)
          MenuItemButton(
            onPressed: () => app.setActiveBlockFontSize(s),
            child: AppText('${s.toStringAsFixed(0)} pt'),
          ),
      ],
    );
  }
}

/// A colour split button: the glyph with a bar under it in the colour it
/// applies, and an arrow that opens the picker.
class _ColourSplit extends StatelessWidget {
  const _ColourSplit({
    required this.icon,
    required this.tooltip,
    required this.colour,
    required this.onApply,
    required this.onPick,
    this.lit = false,
  });

  final IconData icon;
  final String tooltip;
  final Color colour;
  final VoidCallback? onApply;
  final VoidCallback? onPick;
  final bool lit;

  @override
  Widget build(BuildContext context) {
    final s = context.surfaces;
    final named = RibbonLabels.of(context) == true;
    final side = named ? 36.0 : 30.0;
    final enabled = onApply != null;
    final fg = !enabled
        ? s.textDisabled
        : lit
            ? Theme.of(context).colorScheme.primary
            : s.textPrimary;
    final hover = s.textPrimary.withValues(alpha: .06);
    return Tooltip(
      message: tooltip,
      child: SizedBox(
        width: named ? 50 : 42,
        height: side,
        child: Row(children: [
          InkWell(
            mouseCursor: SystemMouseCursors.click,
            hoverColor: hover,
            borderRadius:
                const BorderRadius.horizontal(left: Radius.circular(6)),
            onTap: onApply,
            child: SizedBox(
              width: named ? 34 : 28,
              height: side,
              child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(icon, size: named ? 21 : 17, color: fg),
                    Container(
                        width: named ? 19 : 16,
                        height: 3,
                        margin: const EdgeInsets.only(top: 1),
                        decoration: BoxDecoration(
                            color: enabled ? colour : s.textDisabled,
                            borderRadius: BorderRadius.circular(1))),
                  ]),
            ),
          ),
          InkWell(
            mouseCursor: SystemMouseCursors.click,
            hoverColor: hover,
            borderRadius:
                const BorderRadius.horizontal(right: Radius.circular(6)),
            onTap: onPick,
            child: SizedBox(
              width: 14,
              height: side,
              child: Icon(Icons.arrow_drop_down, size: 14, color: fg),
            ),
          ),
        ]),
      ),
    );
  }
}

/// Tag on Home: a menu of tags for the caret's line, showing which the line
/// already carries in the button itself.
class _TagButton extends StatelessWidget {
  const _TagButton(
      {required this.app, required this.enabled, required this.why});
  final AppState app;
  final bool enabled;
  final String why;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final active = enabled ? app.tagsAtCaret() : const <TagKind>{};
    final named = RibbonLabels.of(context) == true;
    final glyph = named ? 22.0 : 18.0;
    final side = named ? 36.0 : 30.0;
    final icon = active.isEmpty ? Icons.label_outline : active.first.icon;
    return MenuAnchor(
      builder: (context, menu, _) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 1),
        child: IconButton(
          tooltip: !enabled
              ? why
              : active.isEmpty
                  ? tr(context, 'Tag this line')
                  : active.map((k) => tr(context, k.label)).join(', '),
          onPressed: _toggle(menu, enabled),
          style: IconButton.styleFrom(
            foregroundColor: context.surfaces.textPrimary,
            disabledForegroundColor: context.surfaces.textDisabled,
            fixedSize: Size(side + 12, side),
            minimumSize: Size(side + 12, side),
            padding: EdgeInsets.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
          ),
          icon: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon,
                size: glyph,
                color: active.isEmpty ? null : active.first.color),
            const Icon(Icons.arrow_drop_down, size: 13),
          ]),
        ),
      ),
      menuChildren: [
        for (final k in TagKind.pickable)
          MenuItemButton(
            leadingIcon: Icon(k.icon, size: 16, color: k.color),
            trailingIcon: active.contains(k)
                ? Icon(Icons.check, size: 16, color: scheme.primary)
                : null,
            onPressed: () => app.toggleTagOnSelection(k),
            child: AppText(k.label),
          ),
      ],
    );
  }
}

class _InsertButton extends StatelessWidget {
  const _InsertButton({required this.app, required this.item});

  final AppState app;
  final InsertItem item;

  Future<void> _run(BuildContext context, InsertItem which) =>
      which.run(context, app, insertAnchor(app, which));

  /// What a hover says. A labelled command adds only what the label does not
  /// already carry; a wordless one leads with its name, so nothing on the row
  /// is nameless.
  String get _tip {
    if (item.showLabel) return item.tooltip ?? '';
    return item.tooltip == null
        ? item.label
        : '${item.label} — ${item.tooltip}';
  }

  /// The button itself.
  ///
  /// [menu] is the split button's own drop-down, and pressing the main half
  /// closes it first: a file picker opening BEHIND a menu that is still
  /// sitting on top of it reads as the button having done nothing. The
  /// hand-built PDF button this replaced closed it by hand; the generic one
  /// dropped the call, for every split item at once.
  Widget _main(BuildContext context, [MenuController? menu]) {
    void press() {
      if (menu != null && menu.isOpen) menu.close();
      _run(context, item);
    }

    return Tooltip(
      message: _tip,
      child: item.showLabel || RibbonLabels.of(context) != null
          ? CommandButton(icon: item.icon, label: item.label, onPressed: press)
          : IconButton(
              icon: Icon(item.icon, size: OnoteIcon.sm),
              visualDensity: VisualDensity.compact,
              onPressed: press,
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Two pixels, not four. The run measured 970px against the 965 a 1280
    // window leaves once the navigator is open, and five pixels is the
    // difference between "Page window" being on screen and being a scroll
    // away — which, for the least familiar entry on the row, is the
    // difference between existing and not.
    const gap = EdgeInsets.only(right: 2);
    if (item.extras.isEmpty) {
      return Padding(padding: gap, child: _main(context));
    }
    return Padding(
      padding: gap,
      child: MenuAnchor(
        builder: (context, controller, _) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _main(context, controller),
            InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: () =>
                  controller.isOpen ? controller.close() : controller.open(),
              // A bare 16px icon leaves most of the row's height as dead
              // space around it; sized to the row so the arrow is hittable.
              mouseCursor: WidgetStateMouseCursor.clickable,
              child: SizedBox(
                width: OnoteSpace.x6,
                height: RibbonLabels.heightOf(context),
                child: const Icon(Icons.arrow_drop_down, size: OnoteIcon.sm),
              ),
            ),
          ],
        ),
        menuChildren: [
          for (final extra in item.extras)
            MenuItemButton(
              leadingIcon: Icon(extra.icon, size: 16),
              onPressed: () => _run(context, extra),
              child: AppText(extra.label),
            ),
        ],
      ),
    );
  }
}

/// Lets the toolbar row be dragged and wheel-scrolled when it is wider than
/// the window. Flutter's default behaviour excludes mouse and trackpad from
/// drag scrolling, and a horizontal viewport ignores a vertical wheel.

/// **What the object row is about**, shown where the contextual tab used to
/// be — and deliberately not a tab.
///
/// A pill, because the token file reserves the full radius for badges and no
/// other control in the bar is that shape. No `InkWell`, no `onTap`, no
/// underline ever: it cannot be pressed, so it cannot be misread as a fifth
/// tab, and the ambiguity is removed by removing the behaviour rather than by
/// styling around it.
class _SubjectBadge extends StatelessWidget {
  const _SubjectBadge({required this.icon, required this.label});

  final IconData icon;

  /// Always a NOUN — the thing itself. Never a verb, never "mode", never
  /// "tools".
  final String label;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return ExcludeFocus(
      child: Padding(
        padding: const EdgeInsets.only(left: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(width: 1, height: 18, color: context.surfaces.border),
            const SizedBox(width: 6),
            Tooltip(
              message: 'Esc when you are done',
              child: Container(
                height: 22,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(OnoteRadius.full),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 14, color: accent),
                    const SizedBox(width: 4),
                    AppText(
                      label,
                      style: OnoteType.caption.copyWith(
                        fontWeight: FontWeight.w600,
                        color: accent,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
