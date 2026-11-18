import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/network/api_exception.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/image_pick.dart';
import '../../data/models/room_analysis.dart';
import '../../l10n/l10n.dart';
import '../../shared/widgets/feedback.dart';
import 'current_analysis_controller.dart';

/// Optional photos of the other walls, shown as a little top-down room: the main photo is the
/// top wall; left, right and "behind you" can each get one photo.
class OtherWallsCard extends ConsumerStatefulWidget {
  const OtherWallsCard({super.key});

  @override
  ConsumerState<OtherWallsCard> createState() => _OtherWallsCardState();
}

class _OtherWallsCardState extends ConsumerState<OtherWallsCard> {
  String? _busyWall;

  String _label(AppLocalizations t, String wall) => switch (wall) {
        'left' => t.wallSideLeft,
        'right' => t.wallSideRight,
        _ => t.wallBehind,
      };

  Future<void> _add(String wall) async {
    final t = context.l10n;
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(title: Text(_label(t, wall), style: Theme.of(ctx).textTheme.titleMedium), subtitle: Text(t.wallsHowTo)),
          ListTile(
            leading: const Icon(Icons.photo_camera_outlined),
            title: Text(t.analysisCamera),
            onTap: () => Navigator.pop(ctx, ImageSource.camera),
          ),
          ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: Text(t.analysisGallery),
            onTap: () => Navigator.pop(ctx, ImageSource.gallery),
          ),
        ]),
      ),
    );
    if (source == null || !mounted) return;
    try {
      final img = await ImagePick.pick(source);
      if (img == null || !mounted) return;
      setState(() => _busyWall = wall);
      final warning = await ref.read(currentAnalysisProvider.notifier).addWallPhoto(wall, img.bytes, img.filename);
      if (!mounted) return;
      if (warning == 'different_room') {
        setState(() => _busyWall = null);
        // Probably another room: its furniture would land on this room's plan.
        final keep = await confirmDialog(context,
            title: t.wallDifferentTitle, message: t.wallDifferentMessage, confirmLabel: t.wallKeep, destructive: false);
        if (!keep && mounted) {
          setState(() => _busyWall = wall);
          await ref.read(currentAnalysisProvider.notifier).removeWallPhoto(wall);
          return;
        }
      }
      if (mounted) showSnack(context, t.wallAdded);
    } on ImagePickFailure catch (e) {
      if (mounted) showSnack(context, e.text(t), error: true);
    } on ApiException catch (e) {
      if (mounted) showSnack(context, t.apiError(e), error: true);
    } finally {
      if (mounted) setState(() => _busyWall = null);
    }
  }

  Future<void> _remove(String wall) async {
    final t = context.l10n;
    final ok = await confirmDialog(context,
        title: t.wallRemoveTitle, message: t.wallRemoveMessage, confirmLabel: t.wallRemove, destructive: true);
    if (!ok || !mounted) return;
    setState(() => _busyWall = wall);
    try {
      await ref.read(currentAnalysisProvider.notifier).removeWallPhoto(wall);
    } on ApiException catch (e) {
      if (mounted) showSnack(context, t.apiError(e), error: true);
    } finally {
      if (mounted) setState(() => _busyWall = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final theme = Theme.of(context);
    final analysis = ref.watch(currentAnalysisProvider)?.analysis;
    if (analysis == null) return const SizedBox.shrink();

    Widget slot(String wall) => _WallSlot(
          label: _label(t, wall),
          photo: analysis.photoOf(wall),
          busy: _busyWall == wall,
          enabled: _busyWall == null,
          onAdd: () => _add(wall),
          onRemove: () => _remove(wall),
        );

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(t.wallsTitle, style: theme.textTheme.titleSmall),
          const SizedBox(height: 4),
          Text(t.wallsHint, style: theme.textTheme.bodySmall),
          const SizedBox(height: 12),
          // The room from above: main photo on top, the others around it.
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              border: Border.all(color: theme.colorScheme.outline, width: 2),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Column(children: [
              Chip(
                avatar: const Icon(Icons.check_circle, color: StatusColours.good, size: 18),
                label: Text(t.wallMain),
              ),
              const SizedBox(height: 8),
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: slot('left')),
                const SizedBox(width: 8),
                Expanded(child: slot('right')),
              ]),
              const SizedBox(height: 8),
              Row(children: [const Spacer(), Expanded(flex: 2, child: slot('bottom')), const Spacer()]),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _WallSlot extends StatelessWidget {
  const _WallSlot({
    required this.label,
    required this.photo,
    required this.busy,
    required this.enabled,
    required this.onAdd,
    required this.onRemove,
  });

  final String label;
  final RoomPhoto? photo;
  final bool busy;
  final bool enabled;
  final VoidCallback onAdd;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final theme = Theme.of(context);
    final p = photo;
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: p == null ? theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.5) : theme.colorScheme.primaryContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(children: [
        Text(label, style: theme.textTheme.labelLarge, textAlign: TextAlign.center),
        const SizedBox(height: 6),
        if (busy)
          Padding(
            padding: const EdgeInsets.all(8),
            child: Column(children: [
              const SizedBox.square(dimension: 24, child: CircularProgressIndicator(strokeWidth: 2)),
              const SizedBox(height: 6),
              Text(t.wallBusy, style: theme.textTheme.bodySmall, textAlign: TextAlign.center),
            ]),
          )
        else if (p == null)
          FilledButton.tonalIcon(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(40)),
            onPressed: enabled ? onAdd : null,
            icon: const Icon(Icons.add_a_photo_outlined, size: 18),
            label: Text(t.wallAdd),
          )
        else ...[
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Image.network(p.imageUrl, height: 64, width: double.infinity, fit: BoxFit.cover,
                errorBuilder: (_, _, _) => const SizedBox(height: 64, child: Icon(Icons.image_outlined))),
          ),
          const SizedBox(height: 4),
          Text(
            p.detected.isEmpty ? t.wallNothing : {for (final c in p.detected) t.furniture(c)}.join(', '),
            style: theme.textTheme.bodySmall,
            textAlign: TextAlign.center,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          ),
          Wrap(alignment: WrapAlignment.center, children: [
            TextButton(onPressed: enabled ? onAdd : null, child: Text(t.wallRetake)),
            TextButton(onPressed: enabled ? onRemove : null, child: Text(t.wallRemove)),
          ]),
        ],
      ]),
    );
  }
}
