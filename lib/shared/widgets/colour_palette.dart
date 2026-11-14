import 'package:flutter/material.dart';

import '../../core/utils/colour_utils.dart';
import '../../data/models/room_analysis.dart';

/// "Display Colour Palette (3-5 Colours)" from RSW3 UD1 step 8.
class ColourPalette extends StatelessWidget {
  const ColourPalette({super.key, required this.colours});

  final List<DominantColour> colours;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: SizedBox(
            height: 20,
            child: Row(
              children: [
                for (final c in colours)
                  Expanded(
                    flex: (c.proportionPct * 10).round().clamp(1, 1000),
                    child: ColoredBox(color: colorFromHex(c.hexCode)),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [for (final c in colours) ColourChip(hex: c.hexCode, caption: '${c.proportionPct.round()}%')],
        ),
      ],
    );
  }
}

class ColourChip extends StatelessWidget {
  const ColourChip({super.key, required this.hex, this.caption, this.size = 64});

  final String hex;
  final String? caption;
  final double size;

  @override
  Widget build(BuildContext context) {
    final colour = colorFromHex(hex);
    return Semantics(
      label: 'Colour $hex${caption != null ? ', $caption' : ''}',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              color: colour,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
            ),
            alignment: Alignment.center,
            child: caption == null
                ? null
                : Text(caption!, style: TextStyle(color: onColour(colour), fontWeight: FontWeight.w600)),
          ),
          const SizedBox(height: 4),
          Text(hex, style: Theme.of(context).textTheme.labelSmall),
        ],
      ),
    );
  }
}
