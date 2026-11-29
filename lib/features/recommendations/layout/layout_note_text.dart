import '../../../l10n/l10n.dart';
import 'layout_planner.dart';

/// Turns a planner [PlanNote] ("why is it here?") into a sentence in the user's language.
extension LayoutNoteText on AppLocalizations {
  /// "top" / "bottom" / "left" / "right" -> "the wall in your photo", ...
  String wallName(String wall) => switch (wall) {
        'bottom' => wallBottom,
        'left' => wallLeft,
        'right' => wallRight,
        _ => wallTop,
      };

  String layoutNoteText(PlanNote n) {
    String s(String key) => '${n.params[key] ?? ''}';

    return switch (n.code) {
      'bed_wall' => noteBedWall(wallName(s('wall'))),
      'sofa_wall' => noteSofaWall(wallName(s('wall'))),
      'bed_wall_other' => noteBedWallOther(wallName(s('wall'))),
      'sofa_wall_other' => noteSofaWallOther(wallName(s('wall'))),
      'tv_opposite' => noteTvOpposite(s('distance')),
      'storage_wall' => noteStorageWall(furniture(s('item')), wallName(s('wall'))),
      'desk_window' => noteDeskWindow(wallName(s('wall'))),
      'desk_wall' => noteDeskWall(wallName(s('wall'))),
      'desk_chair' => noteDeskChair,
      'dining_space' => noteDiningSpace(s('clear')),
      'coffee_front' => noteCoffeeFront(s('gap')),
      'armchair_side' => noteArmchairSide,
      'chair_side' => noteChairSide,
      'side_table_beside' => noteSideTableBeside,
      'lamp_beside' => noteLampBeside,
      'rug_under' => noteRugUnder,
      'door_clear' => noteDoorClear,
      'window_free' => noteWindowFree,
      'unplaced' => noteUnplaced(furniture(s('item'))),
      _ => '',
    };
  }
}
