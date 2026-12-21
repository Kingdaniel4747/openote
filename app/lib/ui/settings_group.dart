import 'package:flutter/material.dart';

import '../l10n/app_strings.dart';
import '../theme/tokens.dart';

/// A titled block of settings: heading, then one bordered card whose rows are
/// separated by hairlines. Shared by the settings dialog and its panels (sync,
/// MCP), so they read as one family.
class SettingsGroup extends StatelessWidget {
  const SettingsGroup(
      {super.key,
      this.title,
      required this.children,
      this.gap = OnoteSpace.x9});
  final String? title;

  /// Space below the card, before the next group.
  final double gap;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.only(bottom: gap),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (title != null)
          Padding(
            padding: const EdgeInsets.only(bottom: OnoteSpace.x5),
            child: AppText(title!, style: OnoteType.title),
          ),
        Material(
          color: scheme.surfaceContainerLow,
          shape: RoundedRectangleBorder(
            borderRadius: OnoteRadius.xlAll,
            side: BorderSide(color: context.surfaces.border),
          ),
          clipBehavior: Clip.antiAlias,
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0) const Divider(height: 1),
              children[i],
            ],
          ]),
        ),
      ]),
    );
  }
}

/// Row title with its help line: the two text levels inside a settings card.
class SettingsLabel extends StatelessWidget {
  const SettingsLabel(this.title, {super.key, this.help});
  final String title;
  final String? help;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppText(title, style: OnoteType.uiStrong),
          if (help != null) ...[
            const SizedBox(height: OnoteSpace.x2),
            AppText(help!,
                style: OnoteType.small
                    .copyWith(color: context.surfaces.textSecondary)),
          ],
        ],
      );
}
