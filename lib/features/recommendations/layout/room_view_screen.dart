import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/providers.dart';
import '../../../data/models/recommendations.dart';
import '../../../l10n/l10n.dart';
import '../../../shared/widgets/feedback.dart';
import '../../../shared/widgets/photo_viewer.dart';

/// "3D view" (v1.23): the whole plan drawn as a room from the front, left or right corner, in the
/// photo's wall and floor colours (server: room_view.py). Unlike the photo view it always shows
/// the plan exactly: moved, removed and new pieces alike.
class RoomViewScreen extends ConsumerStatefulWidget {
  const RoomViewScreen({super.key, required this.analysisId, required this.plan});

  final String analysisId;
  final LayoutPlan plan;

  static const views = ['front', 'left', 'right'];

  /// The last pictures (per plan and side), so switching sides back and forth is instant.
  static final _cache = <String, Uint8List>{};

  static Future<void> open(BuildContext context, {required String analysisId, required LayoutPlan plan}) =>
      Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => RoomViewScreen(analysisId: analysisId, plan: plan),
      ));

  @override
  ConsumerState<RoomViewScreen> createState() => _RoomViewScreenState();
}

class _RoomViewScreenState extends ConsumerState<RoomViewScreen> {
  String _view = 'front';
  Uint8List? _image;
  String? _error;

  late final String _planKey = '${widget.analysisId}|${jsonEncode(widget.plan.toJson())}';
  String _key(String view) => '$_planKey|$view';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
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

  String _label(AppLocalizations t, String view) => switch (view) {
        'left' => t.roomViewLeft,
        'right' => t.roomViewRight,
        _ => t.roomViewFront,
      };

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final theme = Theme.of(context);
    final image = _image;
    return Scaffold(
      appBar: AppBar(title: Text(t.roomViewTitle)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SegmentedButton<String>(
            segments: [
              for (final v in RoomViewScreen.views) ButtonSegment(value: v, label: Text(_label(t, v))),
            ],
            selected: {_view},
            showSelectedIcon: false,
            onSelectionChanged: (s) {
              setState(() => _view = s.first);
              _load();
            },
          ),
          const SizedBox(height: 12),
          AspectRatio(
            aspectRatio: 1280 / 900,
            child: _error != null
                ? MessageView(icon: Icons.cloud_off, message: _error!, actionLabel: t.actionRetry, onAction: _load)
                : image == null
                    ? Center(
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                          const CircularProgressIndicator(),
                          const SizedBox(height: 12),
                          Text(t.roomViewBusy),
                        ]),
                      )
                    : TapToZoom(
                        onOpen: () => showPhotoViewer(context,
                            title: t.roomViewTitle, builder: (_, _) => Image.memory(image, fit: BoxFit.contain)),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: Image.memory(image, fit: BoxFit.contain, gaplessPlayback: true),
                        ),
                      ),
          ),
          const SizedBox(height: 12),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(Icons.info_outline, size: 18, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(width: 8),
            Expanded(child: Text(t.roomViewNote, style: theme.textTheme.bodySmall)),
          ]),
        ],
      ),
    );
  }
}
