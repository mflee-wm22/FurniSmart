import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/settings/app_settings.dart';
import '../../l10n/l10n.dart';

/// The four photo tips, with icons.
class PhotoTips extends StatelessWidget {
  const PhotoTips({super.key});

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final tips = [
      (Icons.door_front_door_outlined, t.guide1),
      (Icons.stay_current_landscape, t.guide2),
      (Icons.vertical_align_bottom, t.guide3),
      (Icons.light_mode_outlined, t.guide4),
    ];
    return Column(children: [
      for (final (icon, text) in tips)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CircleAvatar(
              radius: 18,
              backgroundColor: scheme.primaryContainer,
              foregroundColor: scheme.onPrimaryContainer,
              child: Icon(icon, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(child: Padding(padding: const EdgeInsets.only(top: 8), child: Text(text))),
          ]),
        ),
    ]);
  }
}

/// Tips shown on the empty Room screen.
class PhotoTipsCard extends StatelessWidget {
  const PhotoTipsCard({super.key});

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(context.l10n.guideTitle, style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 4),
            const PhotoTips(),
          ]),
        ),
      );
}

/// Before opening the camera: the tips, "Open camera" and "Don't show this again".
/// Returns true to go on to the camera.
Future<bool> showPhotoGuide(BuildContext context, WidgetRef ref, {required String hideKey}) async {
  final open = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _GuideSheet(hideKey: hideKey),
  );
  return open ?? false;
}

class _GuideSheet extends ConsumerStatefulWidget {
  const _GuideSheet({required this.hideKey});
  final String hideKey;

  @override
  ConsumerState<_GuideSheet> createState() => _GuideSheetState();
}

class _GuideSheetState extends ConsumerState<_GuideSheet> {
  bool _hide = false;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          Text(t.guideTitle, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          const PhotoTips(),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: _hide,
            onChanged: (v) => setState(() => _hide = v ?? false),
            title: Text(t.guideDontShow),
          ),
          FilledButton.icon(
            onPressed: () async {
              if (_hide) await ref.read(sharedPreferencesProvider).setBool(widget.hideKey, true);
              if (context.mounted) Navigator.pop(context, true);
            },
            icon: const Icon(Icons.photo_camera_outlined),
            label: Text(t.guideOpenCamera),
          ),
        ]),
      ),
    );
  }
}
