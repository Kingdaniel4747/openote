import 'package:flutter/material.dart';

import '../theme/tokens.dart';
import 'onote_dialog.dart';

/// Taller buttons with more inner padding for everything below it (the
/// flashcards page and settings). Keeps each button's own colours and shape.
class RoomyButtons extends StatelessWidget {
  const RoomyButtons({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    const roomy = ButtonStyle(
      minimumSize: WidgetStatePropertyAll(Size(0, OnoteSize.buttonRoomy)),
      padding: WidgetStatePropertyAll(OnoteSpace.controlRoomy),
    );
    return Theme(
      data: theme.copyWith(
        filledButtonTheme: FilledButtonThemeData(
            style: roomy.merge(theme.filledButtonTheme.style)),
        outlinedButtonTheme: OutlinedButtonThemeData(
            style: roomy.merge(theme.outlinedButtonTheme.style)),
        textButtonTheme: TextButtonThemeData(
            style: roomy.merge(theme.textButtonTheme.style)),
      ),
      child: child,
    );
  }
}

/// [showOnoteDialog] with [RoomyButtons] around the dialog.
Future<T?> showRoomyDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
}) =>
    showOnoteDialog<T>(
        context: context,
        barrierDismissible: barrierDismissible,
        builder: (ctx) => RoomyButtons(child: builder(ctx)));
