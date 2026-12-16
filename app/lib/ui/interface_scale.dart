import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

String interfaceScaleLabel(double scale) => '${(scale * 100).round()}%';

class InterfaceScale extends StatelessWidget {
  const InterfaceScale({super.key, required this.scale, required this.child});

  final ValueListenable<double> scale;
  final Widget child;

  static double actualOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_AppliedScale>()?.value ?? 1;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<double>(
        valueListenable: scale,
        child: child,
        builder: (context, preferred, child) => LayoutBuilder(
          builder: (context, constraints) {
            final window = constraints.biggest;
            if (window.isEmpty || !window.isFinite) return child!;
            final fit = math.min(window.width / 720, window.height / 520);
            final actual = math.min(preferred, math.max(1.0, fit));
            final logical = window / actual;
            return _AppliedScale(
              value: actual,
              child: MediaQuery(
                data: MediaQuery.of(context).copyWith(size: logical),
                child: FittedBox(
                  fit: BoxFit.fill,
                  alignment: Alignment.topLeft,
                  child: SizedBox.fromSize(size: logical, child: child),
                ),
              ),
            );
          },
        ),
      );
}

class _AppliedScale extends InheritedWidget {
  const _AppliedScale({required this.value, required super.child});
  final double value;

  @override
  bool updateShouldNotify(_AppliedScale oldWidget) => value != oldWidget.value;
}
