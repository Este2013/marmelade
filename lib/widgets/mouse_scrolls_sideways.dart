import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// Lets a mouse reach the end of a row that scrolls sideways.
///
/// A finger drags such a row without being told. A mouse does not drag a list,
/// and its wheel moves a sideways one only with Shift held, which nobody
/// guesses: in a narrow window the last tabs would be out of reach. Around a
/// row with one scrolling thing in it.
///
/// Given [inView], it also keeps that in sight when the row gets narrower, as
/// it does with the window. A row of tabs only follows a change of tab.
class MouseScrollsSideways extends StatefulWidget {
  const MouseScrollsSideways({super.key, required this.child, this.inView});

  final Widget child;

  /// On whatever in the row is selected now.
  final GlobalKey? inView;

  @override
  State<MouseScrollsSideways> createState() => _MouseScrollsSidewaysState();
}

class _MouseScrollsSidewaysState extends State<MouseScrollsSideways> {
  double? _width;

  void _follow(double width) {
    final changed = _width != null && _width != width;
    _width = width;
    if (!changed || widget.inView == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Only the row itself: Scrollable.ensureVisible would also move what the
      // row is in, and on a section that is out of sight that has no place for
      // it yet.
      if (!mounted) return;
      final target = widget.inView?.currentContext?.findRenderObject();
      if (target == null || !target.attached) return;
      _positionUnder(context)?.ensureVisible(target, alignment: 0.5);
    });
  }

  @override
  Widget build(BuildContext context) {
    _follow(MediaQuery.sizeOf(context).width);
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
        child: widget.child,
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
