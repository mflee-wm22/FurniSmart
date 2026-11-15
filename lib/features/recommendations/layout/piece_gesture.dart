import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

/// Touch handling for a piece on the plan (also used to draw a box on a photo).
///
/// A normal pan gesture loses to the page's vertical scroll when the finger
/// moves up or down first (the scroll view needs a shorter movement to win).
/// This recogniser instead claims the touch the moment a finger lands on a
/// piece, so dragging a piece never scrolls the page. Touches on empty floor
/// still scroll as usual.
class PieceGesture extends StatelessWidget {
  const PieceGesture({
    super.key,
    required this.onTouch,
    required this.onMove,
    required this.onRelease,
    required this.child,
  });

  /// A finger landed at this position (local to [child]).
  final ValueChanged<Offset> onTouch;

  /// The finger moved by this many logical pixels.
  final ValueChanged<Offset> onMove;

  /// The finger lifted or the touch was cancelled.
  final VoidCallback onRelease;

  final Widget child;

  @override
  Widget build(BuildContext context) => RawGestureDetector(
        behavior: HitTestBehavior.opaque,
        gestures: {
          _EagerDrag: GestureRecognizerFactoryWithHandlers<_EagerDrag>(
            _EagerDrag.new,
            (r) {
              r.onTouch = onTouch;
              r.onMove = onMove;
              r.onRelease = onRelease;
            },
          ),
        },
        child: child,
      );
}

class _EagerDrag extends OneSequenceGestureRecognizer {
  ValueChanged<Offset>? onTouch;
  ValueChanged<Offset>? onMove;
  VoidCallback? onRelease;
  int? _pointer;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    if (_pointer != null) return; // one finger per piece
    _pointer = event.pointer;
    startTrackingPointer(event.pointer, event.transform);
    resolve(GestureDisposition.accepted);
    onTouch?.call(event.localPosition);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event.pointer != _pointer) return;
    if (event is PointerMoveEvent) {
      onMove?.call(event.localDelta);
    } else if (event is PointerUpEvent || event is PointerCancelEvent) {
      stopTrackingPointer(event.pointer);
      _pointer = null;
      onRelease?.call();
    }
  }

  @override
  void didStopTrackingLastPointer(int pointer) => _pointer = null;

  @override
  String get debugDescription => 'piece drag';
}
