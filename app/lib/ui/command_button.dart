/// The labelled command button — style guide §7a.5.
///
/// **Why this exists.** The command bar had two kinds of control that looked
/// like two different applications. Home, Draw and View are `IconButton`s,
/// which take their foreground from `onSurface` — neutral, the same ink as the
/// rest of the chrome. Insert was built from `TextButton.icon`, and Material 3
/// colours a `TextButton` with `colorScheme.primary`. So every command on the
/// Insert tab rendered in the accent colour while every command on every other
/// tab rendered in ink, and switching tabs changed the palette of the toolbar.
///
/// That is not a colour choice, it is an unmade one: the accent is reserved for
/// *state* (§3.5 — selection, focus, the active tool), and spending it on "this
/// is a button" leaves nothing to say "this one is on". Insert's commands are
/// not more important than Home's; they merely needed labels, because
/// `Icons.functions` does not read as "equation" the way `B` reads as bold.
///
/// So the rule this widget encodes: **a label does not change a command's
/// colour.** Icon-only and icon-plus-label commands are the same control at
/// two widths.
library;

import 'package:flutter/material.dart';
import '../l10n/app_strings.dart';

import '../theme/tokens.dart';

/// A command-bar button with an icon and a text label.
///
/// Use wherever an `IconButton` would be used but the icon alone is not
/// self-explanatory. Disabled when [onPressed] is null, and disabled looks the
/// same here as it does on an `IconButton` — one greyed vocabulary across the
/// bar, per §7a.2.
class RibbonLabels extends InheritedWidget {
  const RibbonLabels({
    super.key,
    required this.visible,
    this.compact = false,
    required super.child,
  });
  final bool visible;
  final bool compact;

  static double heightOf(BuildContext context) {
    final labels = context.dependOnInheritedWidgetOfExactType<RibbonLabels>();
    return labels != null && labels.visible && !labels.compact
        ? OnoteSize.ribbon
        : OnoteSize.ribbonCompact;
  }

  static bool? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<RibbonLabels>()?.visible;

  @override
  bool updateShouldNotify(RibbonLabels oldWidget) =>
      oldWidget.visible != visible || oldWidget.compact != compact;
}

class CommandButton extends StatelessWidget {
  const CommandButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.tooltip,
    this.selected = false,
    this.swatch,
    this.dropdown = false,
  });

  final IconData icon;
  final bool selected;
  final bool dropdown;
  final Color? swatch;
  final String label;
  final VoidCallback? onPressed;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final s = context.surfaces;
    final enabled = onPressed != null;
    final labels = RibbonLabels.of(context);
    if (labels != null) {
      final primary = Theme.of(context).colorScheme.primary;
      final glyph = Column(mainAxisSize: MainAxisSize.min, children: [
        Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: OnoteIcon.md),
          if (dropdown) const Icon(Icons.arrow_drop_down, size: OnoteIcon.sm),
        ]),
        if (swatch case final color?)
          SizedBox(
            width: OnoteIcon.md,
            height: OnoteSpace.x1,
            child: ColoredBox(color: enabled ? color : s.textDisabled),
          ),
      ]);
      return Semantics(
        label: labels ? null : tr(context, label),
        selected: selected ? true : null,
        child: Tooltip(
          message: tr(context, tooltip ?? label),
          child: TextButton(
            onPressed: onPressed,
            style: TextButton.styleFrom(
              minimumSize: Size(0, RibbonLabels.heightOf(context)),
              padding: const EdgeInsets.symmetric(horizontal: OnoteSpace.x3),
              enabledMouseCursor: SystemMouseCursors.click,
              foregroundColor: selected ? primary : s.textPrimary,
              disabledForegroundColor: s.textDisabled,
              backgroundColor: enabled && selected
                  ? primary.withValues(alpha: OnoteAlpha.selected)
                  : null,
              visualDensity: VisualDensity.standard,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: labels
                ? Column(mainAxisSize: MainAxisSize.min, children: [
                    glyph,
                    const SizedBox(height: OnoteSpace.x1),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 140),
                      child: AppText(label, style: OnoteType.small,
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                  ])
                : glyph,
          ),
        ),
      );
    }
    final button = TextButton.icon(
      icon: Icon(icon, size: OnoteIcon.sm),
      label: AppText(label),
      onPressed: onPressed,
      style: TextButton.styleFrom(
        // The whole point: ink, not accent.
        foregroundColor: s.textPrimary,
        disabledForegroundColor: s.textDisabled,
        textStyle: OnoteType.small,
        visualDensity: VisualDensity.compact,
        minimumSize: const Size(0, OnoteSize.button),
        padding: const EdgeInsets.symmetric(horizontal: OnoteSpace.x4),
      ),
    );
    final tip = tooltip;
    if (tip == null || !enabled) return button;
    return Tooltip(message: tr(context, tip), child: button);
  }
}

/// A command-bar button whose "icon" is a short word — `H2`, `H3`.
///
/// Same colours and same metrics as [CommandButton]; it exists because two
/// characters of bold text is a better glyph for a heading level than any icon
/// in the set, not because it is a different kind of control.
class CommandTextButton extends StatelessWidget {
  const CommandTextButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.tooltip,
  });

  final String label;
  final VoidCallback? onPressed;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final s = context.surfaces;
    final button = TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: s.textPrimary,
        disabledForegroundColor: s.textDisabled,
        textStyle: OnoteType.uiStrong,
        visualDensity: VisualDensity.compact,
        minimumSize: const Size(30, OnoteSize.button),
        padding: const EdgeInsets.symmetric(horizontal: OnoteSpace.x3),
      ),
      child: AppText(label),
    );
    final tip = tooltip;
    if (tip == null || onPressed == null) return button;
    return Tooltip(message: tr(context, tip), child: button);
  }
}
