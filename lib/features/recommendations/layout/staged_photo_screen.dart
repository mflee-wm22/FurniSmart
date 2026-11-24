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

/// "See it in my photo": the room photo with every piece of [plan] in it (v1.20). Pieces that
/// stay keep their real pixels, moved ones are cut out and put at their new place, removed ones
/// are erased, new ones are drawn as simple 3D models in their colours (server: staging.py).
class StagedPhotoScreen extends ConsumerStatefulWidget {
  const StagedPhotoScreen({super.key, required this.analysisId, required this.photoUrl, required this.plan});

  final String analysisId;
  final String photoUrl;
  final LayoutPlan plan;

  /// The last pictures, so opening the same plan again is instant.
  static final _cache = <String, (Uint8List, StagingCounts)>{};

  static Future<void> open(BuildContext context, {required String analysisId, required String photoUrl,
      required LayoutPlan plan}) =>
      Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => StagedPhotoScreen(analysisId: analysisId, photoUrl: photoUrl, plan: plan),
      ));

  @override
  ConsumerState<StagedPhotoScreen> createState() => _StagedPhotoScreenState();
}

class _StagedPhotoScreenState extends ConsumerState<StagedPhotoScreen> {
  Uint8List? _image;
  StagingCounts? _counts;
  String? _error;

  /// Where the before/after divider is: 0 = all "after", 1 = all "before".
  double _split = 0;

  /// True: the whole plan (moved and removed pieces too). False: only the new pieces are added.
  bool _moves = true;

  String get _key => '${widget.analysisId}|$_moves|${jsonEncode(widget.plan.toJson())}';

  @override
  void initState() {
    super.initState();
    final cached = StagedPhotoScreen._cache[_key];
    if (cached != null) {
      _image = cached.$1;
      _counts = cached.$2;
    } else {
      _load();
    }
  }

  Future<void> _load() async {
    final cached = StagedPhotoScreen._cache[_key];
    if (cached != null) {
      setState(() {
        _error = null;
        _image = cached.$1;
        _counts = cached.$2;
      });
      return;
    }
    setState(() {
      _error = null;
      _image = null;
    });
    final moves = _moves;
    try {
      final result =
          await ref.read(furniSmartRepositoryProvider).stagedPhoto(widget.analysisId, widget.plan, moves: moves);
      if (moves != _moves) return;                  // the user switched while it was being made
      if (StagedPhotoScreen._cache.length > 6) StagedPhotoScreen._cache.remove(StagedPhotoScreen._cache.keys.first);
      StagedPhotoScreen._cache[_key] = result;
      if (mounted) {
        setState(() {
          _image = result.$1;
          _counts = result.$2;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = context.l10n.apiError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final theme = Theme.of(context);
    final image = _image, counts = _counts;
    final mode = Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SegmentedButton<bool>(
          segments: [
            ButtonSegment(value: true, label: Text(t.stagedModeAll), icon: const Icon(Icons.open_with)),
            ButtonSegment(value: false, label: Text(t.stagedModeNew), icon: const Icon(Icons.add_box_outlined)),
          ],
          selected: {_moves},
          showSelectedIcon: false,
          onSelectionChanged: (s) {
            setState(() => _moves = s.first);
            _load();
          },
        ),
        const SizedBox(height: 4),
        Text(_moves ? t.stagedModeAllHint : t.stagedModeNewHint, style: theme.textTheme.bodySmall),
      ]),
    );
    return Scaffold(
      appBar: AppBar(title: Text(t.stagedTitle)),
      body: Column(children: [mode, Expanded(child: _body(t, theme, image, counts))]),
    );
  }

  Widget _body(AppLocalizations t, ThemeData theme, Uint8List? image, StagingCounts? counts) {
    return _error != null
          ? MessageView(icon: Icons.cloud_off, message: _error!, actionLabel: t.actionRetry, onAction: _load)
          : image == null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      const CircularProgressIndicator(),
                      const SizedBox(height: 16),
                      Text(t.stagedBusy, textAlign: TextAlign.center),
                    ]),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    TapToZoom(
                      onOpen: () => showPhotoViewer(context,
                          title: t.stagedTitle, builder: (_, _) => Image.memory(image, fit: BoxFit.contain)),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: Stack(children: [
                          Image.network(widget.photoUrl,
                              fit: BoxFit.contain,
                              errorBuilder: (_, _, _) => Image.memory(image, fit: BoxFit.contain)),
                          Positioned.fill(
                            child: ClipRect(
                              clipper: _RightOf(_split),
                              child: Image.memory(image, fit: BoxFit.contain, gaplessPlayback: true),
                            ),
                          ),
                          if (_split > 0)
                            Positioned.fill(
                              child: Align(
                                alignment: Alignment(_split * 2 - 1, 0),
                                child: Container(width: 2, color: Colors.white),
                              ),
                            ),
                        ]),
                      ),
                    ),
                    Row(children: [
                      Text(t.previewAfter, style: theme.textTheme.labelSmall),
                      Expanded(
                        child: Slider(
                          value: _split,
                          semanticFormatterCallback: (_) => t.previewCompare,
                          onChanged: (v) => setState(() => _split = v),
                        ),
                      ),
                      Text(t.previewBefore, style: theme.textTheme.labelSmall),
                    ]),
                    if (counts != null) ...[
                      Wrap(spacing: 8, runSpacing: 8, children: [
                        if (counts.drawn > 0) _chip(Icons.view_in_ar, t.stagedDrawn(counts.drawn)),
                        if (counts.moved > 0) _chip(Icons.open_with, t.stagedMoved(counts.moved)),
                        if (counts.removed > 0) _chip(Icons.remove_circle_outline, t.stagedRemoved(counts.removed)),
                        if (counts.kept > 0) _chip(Icons.check_circle_outline, t.stagedKept(counts.kept)),
                      ]),
                      if (counts.drawn + counts.moved + counts.removed == 0) ...[
                        const SizedBox(height: 8),
                        Text(t.stagedNothing),
                      ],
                      if (counts.hidden > 0) ...[
                        const SizedBox(height: 12),
                        WarningBanner(title: t.stagedHiddenTitle, message: t.stagedHidden(counts.hidden)),
                      ],
                    ],
                    const SizedBox(height: 12),
                    Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Icon(Icons.info_outline, size: 18, color: theme.colorScheme.onSurfaceVariant),
                      const SizedBox(width: 8),
                      Expanded(child: Text(t.stagedNote, style: theme.textTheme.bodySmall)),
                    ]),
                  ],
                );
  }

  Widget _chip(IconData icon, String label) => Chip(avatar: Icon(icon, size: 18), label: Text(label));
}

/// Clips to the part right of [fraction] of the width.
class _RightOf extends CustomClipper<Rect> {
  const _RightOf(this.fraction);
  final double fraction;

  @override
  Rect getClip(Size size) => Rect.fromLTRB(size.width * fraction, 0, size.width, size.height);

  @override
  bool shouldReclip(_RightOf oldClipper) => oldClipper.fraction != fraction;
}
