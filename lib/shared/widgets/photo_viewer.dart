import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';

/// Opens [builder]'s content full screen so the user can pinch to zoom, drag to
/// move and double-tap to zoom in or out. [builder] receives whether boxes
/// should be shown; the toggle only appears when [hasBoxes] is true.
Future<void> showPhotoViewer(
  BuildContext context, {
  required Widget Function(BuildContext context, bool showBoxes) builder,
  bool hasBoxes = false,
  String? title,
}) {
  return Navigator.of(context).push(MaterialPageRoute<void>(
    fullscreenDialog: true,
    builder: (_) => PhotoViewerScreen(builder: builder, hasBoxes: hasBoxes, title: title),
  ));
}

/// A photo that opens the viewer when tapped, with a small zoom icon as a hint.
class TapToZoom extends StatelessWidget {
  const TapToZoom({super.key, required this.child, required this.onOpen});

  final Widget child;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return Semantics(
      button: true,
      label: t.zoomTooltip,
      child: GestureDetector(
        onTap: onOpen,
        child: Stack(
          children: [
            child,
            Positioned(
              right: 8,
              bottom: 8,
              child: DecoratedBox(
                decoration: const BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
                child: const Padding(
                  padding: EdgeInsets.all(6),
                  child: Icon(Icons.zoom_out_map, size: 18, color: Colors.white),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class PhotoViewerScreen extends StatefulWidget {
  const PhotoViewerScreen({super.key, required this.builder, required this.hasBoxes, this.title});

  final Widget Function(BuildContext context, bool showBoxes) builder;
  final bool hasBoxes;
  final String? title;

  @override
  State<PhotoViewerScreen> createState() => _PhotoViewerScreenState();
}

class _PhotoViewerScreenState extends State<PhotoViewerScreen> {
  static const _doubleTapScale = 2.5;

  final _controller = TransformationController();
  Offset _doubleTapAt = Offset.zero;
  bool _showBoxes = true;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _toggleZoom() {
    final zoomedIn = _controller.value.getMaxScaleOnAxis() > 1.01;
    if (zoomedIn) {
      _controller.value = Matrix4.identity();
    } else {
      // Zoom towards the tapped point.
      final p = _doubleTapAt;
      _controller.value = Matrix4.identity()
        ..translateByDouble(-p.dx * (_doubleTapScale - 1), -p.dy * (_doubleTapScale - 1), 0, 1)
        ..scaleByDouble(_doubleTapScale, _doubleTapScale, 1, 1);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(widget.title ?? '', style: const TextStyle(color: Colors.white)),
        leading: IconButton(
          tooltip: t.actionClose,
          icon: const Icon(Icons.close),
          onPressed: () => Navigator.pop(context),
        ),
        actions: [
          if (widget.hasBoxes)
            Row(children: [
              Text(t.zoomBoxes, style: const TextStyle(color: Colors.white)),
              Switch(value: _showBoxes, onChanged: (v) => setState(() => _showBoxes = v)),
            ]),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: GestureDetector(
              onDoubleTapDown: (d) => _doubleTapAt = d.localPosition,
              onDoubleTap: _toggleZoom,
              child: InteractiveViewer(
                transformationController: _controller,
                minScale: 1,
                maxScale: 6,
                child: Center(child: widget.builder(context, _showBoxes)),
              ),
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(t.zoomHint, style: const TextStyle(color: Colors.white70)),
            ),
          ),
        ],
      ),
    );
  }
}
