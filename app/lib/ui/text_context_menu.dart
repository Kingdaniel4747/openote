import 'package:flutter/material.dart';

import '../theme/tokens.dart';

Widget onoteDefaultTextContextMenu(
  BuildContext context, EditableTextState editable,
) => onoteTextContextMenu(context, editable, editable.contextMenuButtonItems);

Widget onoteTextContextMenu(
  BuildContext context,
  EditableTextState editable,
  List<ContextMenuButtonItem> items,
) {
  final rows = [...items];
  if (!editable.widget.readOnly &&
      !rows.any((item) => item.type == ContextMenuButtonType.paste)) {
    final afterCopy = rows.lastIndexWhere((item) =>
        item.type == ContextMenuButtonType.cut ||
        item.type == ContextMenuButtonType.copy);
    final beforeSelect =
        rows.indexWhere((item) => item.type == ContextMenuButtonType.selectAll);
    rows.insert(
      afterCopy >= 0 ? afterCopy + 1 : beforeSelect < 0 ? rows.length : beforeSelect,
      const ContextMenuButtonItem(
          type: ContextMenuButtonType.paste, onPressed: null),
    );
  }
  if (Theme.of(context).platform == TargetPlatform.iOS ||
      Theme.of(context).platform == TargetPlatform.android) {
    return AdaptiveTextSelectionToolbar.buttonItems(
      anchors: editable.contextMenuAnchors,
      buttonItems: rows,
    );
  }
  return DesktopTextSelectionToolbar(
    anchor: editable.contextMenuAnchors.primaryAnchor,
    children: [
      for (final item in rows)
        SizedBox(
          width: 240,
          height: OnoteSize.menuRow,
          child: TextButton(
            onPressed: item.onPressed,
            style: TextButton.styleFrom(
              foregroundColor: context.surfaces.textPrimary,
              disabledForegroundColor: context.surfaces.textDisabled,
              alignment: AlignmentDirectional.centerStart,
              padding: const EdgeInsets.symmetric(horizontal: OnoteSpace.x3),
            ),
            child: Row(
              children: [
                Icon(switch (item.type) {
                  ContextMenuButtonType.cut => Icons.cut_outlined,
                  ContextMenuButtonType.copy => Icons.copy_outlined,
                  ContextMenuButtonType.paste => Icons.paste_outlined,
                  ContextMenuButtonType.selectAll => Icons.select_all,
                  ContextMenuButtonType.delete => Icons.delete_outline,
                  _ => Icons.edit_outlined,
                }, size: OnoteIcon.sm),
                const SizedBox(width: OnoteSpace.x3),
                Expanded(child: Text(
                  AdaptiveTextSelectionToolbar.getButtonLabel(context, item),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                )),
              ],
            ),
          ),
        ),
    ],
  );
}
