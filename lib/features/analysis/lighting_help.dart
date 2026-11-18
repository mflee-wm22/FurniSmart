import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';

/// "Why correct the colours?" with a tiny example: a white wall under a yellow lamp, and the same
/// wall corrected. Opened from the "?" next to Colour correction.
Future<void> showLightingHelp(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) {
        final t = ctx.l10n;
        final theme = Theme.of(ctx);
        Widget swatch(Color c, String label) => Column(children: [
              Container(
                width: 96,
                height: 64,
                decoration: BoxDecoration(
                  color: c,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: theme.colorScheme.outlineVariant),
                ),
              ),
              const SizedBox(height: 4),
              Text(label, style: theme.textTheme.labelMedium),
            ]);
        Widget line(IconData icon, String text) => Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(icon, size: 20, color: theme.colorScheme.primary),
                const SizedBox(width: 10),
                Expanded(child: Text(text)),
              ]),
            );
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(t.lightingWhy, style: theme.textTheme.titleLarge),
              const SizedBox(height: 8),
              Text(t.lightingWhyBody),
              const SizedBox(height: 16),
              Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                swatch(const Color(0xFFEBD9B4), t.lightingInPhoto),   // a white wall under a yellow lamp
                const Padding(padding: EdgeInsets.symmetric(horizontal: 12), child: Icon(Icons.arrow_forward)),
                swatch(const Color(0xFFF3F2EF), t.lightingCorrected),
              ]),
              const SizedBox(height: 8),
              line(Icons.auto_fix_high, t.lightingWhyAuto),
              line(Icons.touch_app_outlined, t.lightingWhyTap),
              line(Icons.block, t.lightingWhyOff),
            ]),
          ),
        );
      },
    );
