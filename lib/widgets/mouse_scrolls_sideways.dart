import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// Lets a mouse reach the end of a row that scrolls sideways.
///
/// A finger drags such a row without being told. A mouse does not drag a list,
/// and its wheel moves a sideways one only with Shift held, which nobody
/// guesses: in a narrow window the last tabs would be out of reach. Around a
/// row with one scrolling thing in it.
class MouseScrollsSideways extends StatelessWidget {
  const MouseScrollsSideways({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerSignal: (event) {
        if (event is! PointerScrollEvent || event.scrollDelta.dy == 0) return;
        final position = _positionUnder(context);
        if (position == null) return;
        final target = (position.pixels + event.scrollDelta.dy)
            .clamp(position.minScrollExtent, position.maxScrollExtent);
        if (target == position.pixels) return;
        GestureBinding.instance.pointerSignalResolver
            .register(event, (_) => position.jumpTo(target));
      },
      child: ScrollConfiguration(
        behavior: ScrollConfiguration.of(context)
            .copyWith(dragDevices: PointerDeviceKind.values.toSet()),
        child: child,
      ),
    );
  }

  ScrollPosition? _positionUnder(BuildContext context) {
    ScrollPosition? found;
    void look(Element element) {
      if (found != null) return;
      if (element case StatefulElement(state: final ScrollableState scrollable)) {
        found = scrollable.position;
        return;
      }
      element.visitChildren(look);
    }

    context.visitChildElements(look);
    return found?.hasContentDimensions ?? false ? found : null;
  }
}
