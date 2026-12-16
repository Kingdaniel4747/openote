/// Short notifications with a shared duration limit.
library;

import 'package:flutter/material.dart';

/// The longest any notice stays up.
const Duration kToastMax = Duration(seconds: 5);

extension OnoteToast on ScaffoldMessengerState {
  /// [showSnackBar] with a ceiling on how long it stays.
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason> showToast(
      SnackBar bar) {
    final duration = bar.duration > kToastMax ? kToastMax : bar.duration;
    return showSnackBar(SnackBar(
      key: bar.key,
      content: bar.content,
      backgroundColor: bar.backgroundColor,
      elevation: bar.elevation,
      margin: bar.margin,
      padding: bar.padding,
      width: bar.width,
      shape: bar.shape,
      hitTestBehavior: bar.hitTestBehavior,
      behavior: bar.behavior,
      action: bar.action,
      showCloseIcon: bar.showCloseIcon,
      closeIconColor: bar.closeIconColor,
      duration: duration,
      persist: MediaQuery.maybeAccessibleNavigationOf(context) ?? false,
      animation: bar.animation,
      onVisible: bar.onVisible,
      dismissDirection: bar.dismissDirection,
      clipBehavior: bar.clipBehavior,
    ));

  }
}
