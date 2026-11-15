import '../../../l10n/l10n.dart';
import 'layout_checker.dart';

/// Turns a [LayoutCheck] into a sentence in the user's language.
extension LayoutCheckText on AppLocalizations {
  String layoutCheckText(LayoutCheck c) {
    String s(String key) => '${c.params[key] ?? ''}';
    String name(String key) => furniture(s(key));

    return switch (c.code) {
      'overlap' => chkOverlap(name('a'), name('b')),
      'against_wall' => chkAgainstWall(name('item')),
      'tv_ok' => chkTvOk(s('distance')),
      'tv_close' => chkTvClose(s('distance')),
      'tv_far' => chkTvFar(s('distance')),
      'coffee_ok' => chkCoffeeOk,
      'coffee_close' => chkCoffeeClose(s('gap')),
      'coffee_far' => chkCoffeeFar(s('gap')),
      'bed_ok' => chkBedOk,
      'bed_blocked' => chkBedBlocked,
      'tight_gap' => chkTightGap(name('a'), name('b'), s('gap')),
      'door_blocked' => chkDoorBlocked(name('item')),
      'door_ok' => chkDoorOk,
      'window_blocked' => chkWindowBlocked(name('item')),
      'window_ok' => chkWindowOk,
      'path_ok' => chkPathOk,
      'cut_off' => chkCutOff(s('area'), roomAreaName(s('where'))),
      'crowded' => chkCrowded(s('pct')),
      'space_ok' => chkSpaceOk(s('pct')),
      _ => '',
    };
  }
}
