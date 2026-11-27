import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/providers.dart';
import '../../../data/models/recommendations.dart';
import '../../../l10n/l10n.dart';
import '../../../shared/widgets/feedback.dart';
import '../../../shared/widgets/photo_viewer.dart';

/// "3D view": the whole plan as a room, with every piece where the plan puts it, in its colour,
/// and the photo's wall and floor colours. It always shows the plan exactly: moved, removed and
/// new pieces alike.
///
/// Since v1.26 the phone draws the room itself as real 3D (three.js in a web view,
/// assets/room3d): light and soft shadows, and the user turns it with one finger and zooms with
/// two. The backend only sends what to draw (room_scene.py). Where the phone cannot draw 3D (no
/// WebGL, or tests), the server's picture of the room is shown instead, as before (room_view.py).
class RoomViewScreen extends ConsumerStatefulWidget {
  const RoomViewScreen({super.key, required this.analysisId, required this.plan});

  final String analysisId;
  final LayoutPlan plan;

  static const views = ['front', 'left', 'right'];

  /// The last pictures (per plan and side), so switching sides back and forth is instant.
  static final _cache = <String, Uint8List>{};

  /// The last scenes (per plan), so opening the same plan again needs no server.
  static final _scenes = <String, Map<String, dynamic>>{};

  static Future<void> open(BuildContext context, {required String analysisId, required LayoutPlan plan}) =>
      Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => RoomViewScreen(analysisId: analysisId, plan: plan),
      ));

  @override
  ConsumerState<RoomViewScreen> createState() => _RoomViewScreenState();
}

class _RoomViewScreenState extends ConsumerState<RoomViewScreen> {
  String _view = 'front';
  String? _error;

  // Real 3D (web view)
  late bool _live = WebViewPlatform.instance != null;
  WebViewController? _web;
  Map<String, dynamic>? _scene;
  bool _pageLoaded = false;
  bool _shown = false;

  // Picture from the server (fallback)
  Uint8List? _image;

  late final String _planKey = '${widget.analysisId}|${jsonEncode(widget.plan.toJson())}';
  String _key(String view) => '$_planKey|$view';

  @override
  void initState() {
    super.initState();
    if (_live) {
      _startLive();
    } else {
      _loadPicture();
    }
  }

  // ---------------------------------------------------------------- real 3D

  void _startLive() {
    try {
      _web = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setBackgroundColor(const Color(0xFFF3F1ED))
        ..addJavaScriptChannel('FurniSmart', onMessageReceived: (m) => _onMessage(m.message))
        ..setNavigationDelegate(NavigationDelegate(
          onPageFinished: (_) {
            _pageLoaded = true;
            _show();
          },
          onWebResourceError: (e) {
            if (e.isForMainFrame ?? true) _fallBack();
          },
        ))
        ..loadFlutterAsset('assets/room3d/index.html');
    } catch (_) {
      _fallBack();
      return;
    }
    _loadScene();
  }

  Future<void> _loadScene() async {
    final cached = RoomViewScreen._scenes[_planKey];
    if (cached != null) {
      _scene = cached;
      _show();
      return;
    }
    setState(() => _error = null);
    try {
      final scene = await ref.read(furniSmartRepositoryProvider).roomScene(widget.analysisId, widget.plan);
      if (RoomViewScreen._scenes.length > 5) RoomViewScreen._scenes.remove(RoomViewScreen._scenes.keys.first);
      RoomViewScreen._scenes[_planKey] = scene;
      _scene = scene;
      _show();
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = context.l10n.apiError(e));
    }
  }

  /// Once both the page and the scene are there: draw the room.
  void _show() {
    final web = _web, scene = _scene;
    if (!mounted || web == null || scene == null || !_pageLoaded) return;
    web.runJavaScript('showRoom(${jsonEncode(scene)}, ${jsonEncode(_view)});').catchError((Object _) => _fallBack());
  }

  void _onMessage(String message) {
    if (!mounted) return;
    if (message == 'ready') {
      setState(() => _shown = true);
    } else if (message == 'nowebgl' || message.startsWith('error:')) {
      if (kDebugMode) debugPrint('3D view: $message');
      _fallBack();
    }
  }

  /// The phone cannot draw the room: show the server's picture instead.
  void _fallBack() {
    if (!mounted || !_live) return;
    setState(() {
      _live = false;
      _web = null;
      _error = null;
    });
    _loadPicture();
  }

  void _pick(String view) {
    setState(() => _view = view);
    if (_live) {
      _web?.runJavaScript('setView(${jsonEncode(view)});');
    } else {
      _loadPicture();
    }
  }

  // ---------------------------------------------------------------- picture (fallback)

  Future<void> _loadPicture() async {
    final view = _view;
    final cached = RoomViewScreen._cache[_key(view)];
    if (cached != null) {
      setState(() {
        _error = null;
        _image = cached;
      });
      return;
    }
    setState(() {
      _error = null;
      _image = null;
    });
    try {
      final bytes = await ref.read(furniSmartRepositoryProvider).roomView(widget.analysisId, widget.plan, view);
      if (RoomViewScreen._cache.length > 9) RoomViewScreen._cache.remove(RoomViewScreen._cache.keys.first);
      RoomViewScreen._cache[_key(view)] = bytes;
      if (mounted && view == _view) setState(() => _image = bytes);
    } on ApiException catch (e) {
      if (mounted && view == _view) setState(() => _error = context.l10n.apiError(e));
    }
  }

  // ---------------------------------------------------------------- page

  String _label(AppLocalizations t, String view) => switch (view) {
        'left' => t.roomViewLeft,
        'right' => t.roomViewRight,
        _ => t.roomViewFront,
      };

  Widget _busy(AppLocalizations t) => Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const CircularProgressIndicator(),
          const SizedBox(height: 12),
          Text(t.roomViewBusy),
        ]),
      );

  Widget _liveView(AppLocalizations t) {
    final web = _web!;
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Stack(fit: StackFit.expand, children: [
        WebViewWidget(
          controller: web,
          // The room turns under the finger; the page itself does not scroll.
          gestureRecognizers: {Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new)},
        ),
        if (!_shown)
          ColoredBox(
            color: const Color(0xFFF3F1ED),
            child: _error != null
                ? MessageView(icon: Icons.cloud_off, message: _error!, actionLabel: t.actionRetry, onAction: _loadScene)
                : _busy(t),
          ),
      ]),
    );
  }

  Widget _pictureView(AppLocalizations t) {
    final image = _image;
    return AspectRatio(
      aspectRatio: 1280 / 900,
      child: _error != null
          ? MessageView(icon: Icons.cloud_off, message: _error!, actionLabel: t.actionRetry, onAction: _loadPicture)
          : image == null
              ? _busy(t)
              : TapToZoom(
                  onOpen: () => showPhotoViewer(context,
                      title: t.roomViewTitle, builder: (_, _) => Image.memory(image, fit: BoxFit.contain)),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Image.memory(image, fit: BoxFit.contain, gaplessPlayback: true),
                  ),
                ),
    );
  }

  Widget _note(ThemeData theme, IconData icon, String text) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, size: 18, color: theme.colorScheme.onSurfaceVariant),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: theme.textTheme.bodySmall)),
      ]);

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final theme = Theme.of(context);
    final sides = SegmentedButton<String>(
      segments: [
        for (final v in RoomViewScreen.views) ButtonSegment(value: v, label: Text(_label(t, v))),
      ],
      selected: {_view},
      showSelectedIcon: false,
      onSelectionChanged: (s) => _pick(s.first),
    );
    return Scaffold(
      appBar: AppBar(title: Text(t.roomViewTitle)),
      body: _live
          ? Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                sides,
                const SizedBox(height: 12),
                Expanded(child: _liveView(t)),
                const SizedBox(height: 12),
                _note(theme, Icons.touch_app_outlined, t.roomViewHint),
                const SizedBox(height: 6),
                _note(theme, Icons.info_outline, t.roomViewNote),
              ]),
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                sides,
                const SizedBox(height: 12),
                _pictureView(t),
                const SizedBox(height: 12),
                _note(theme, Icons.info_outline, t.roomViewNote),
              ],
            ),
    );
  }
}
