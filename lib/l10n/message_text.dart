import 'gen/app_localizations.dart';

/// Turns backend data (message codes, class names, size keys) into text in the
/// user's language. The backend never sends sentences, only codes and params
/// (see backend/app/ai/space_planning.py), so this file is the only place that
/// maps a code to a translation.
extension FurniSmartText on AppLocalizations {
  /// "sofa" -> "sofa" / "沙发" / ... Unknown names are shown as-is.
  String furniture(String className) => switch (className) {
        'sofa' => furnSofa,
        'armchair' => furnArmchair,
        'chair' => furnChair,
        'dining table' => furnDiningTable,
        'coffee table' => furnCoffeeTable,
        'side table' => furnSideTable,
        'desk' => furnDesk,
        'bed' => furnBed,
        'wardrobe' => furnWardrobe,
        'cabinet' => furnCabinet,
        'bookshelf' => furnBookshelf,
        'tv stand' => furnTvStand,
        'tv' => furnTv,
        'lamp' => furnLamp,
        'rug' => furnRug,
        'potted plant' => furnPottedPlant,
        'curtain' => furnCurtain,
        'mirror' => furnMirror,
        'refrigerator' => furnRefrigerator,
        'ottoman' => furnOttoman,
        'decor' => furnDecor,
        'door' => furnDoor,
        'window' => furnWindow,
        _ => className,
      };

  String sizeLabel(String key) => switch (key) {
        'sofa_3_seater' => sizeSofa3Seater,
        'sofa_2_seater' => sizeSofa2Seater,
        'sofa_loveseat' => sizeSofaLoveseat,
        'bed_queen' => sizeBedQueen,
        'bed_super_single' => sizeBedSuperSingle,
        'bed_single' => sizeBedSingle,
        'table_6_seater' => sizeTable6,
        'table_4_seater' => sizeTable4,
        'table_2_seater' => sizeTable2,
        'coffee_large' => sizeCoffeeLarge,
        'coffee_standard' => sizeCoffeeStandard,
        'coffee_side' => sizeCoffeeSide,
        'wardrobe_3_door' => sizeWardrobe3,
        'wardrobe_2_door' => sizeWardrobe2,
        'wardrobe_1_door' => sizeWardrobe1,
        'chair_lounge' => sizeChairLounge,
        'chair_dining' => sizeChairDining,
        'bookshelf_wide' => sizeBookshelfWide,
        'bookshelf_standard' => sizeBookshelfStandard,
        'bookshelf_narrow' => sizeBookshelfNarrow,
        'desk_large' => sizeDeskLarge,
        'desk_standard' => sizeDeskStandard,
        'desk_compact' => sizeDeskCompact,
        'tv_stand_wide' => sizeTvStandWide,
        'tv_stand_standard' => sizeTvStandStandard,
        'tv_stand_compact' => sizeTvStandCompact,
        'side_table' => sizeSideTable,
        'armchair_single' => sizeArmchairSingle,
        'rug_medium' => sizeRugMedium,
        'rug_small' => sizeRugSmall,
        'floor_lamp' => sizeFloorLamp,
        'plant_floor' => sizePlantFloor,
        // Records saved before v1.1 stored English labels: show them unchanged.
        _ => key,
      };

  String side(String key) => switch (key) {
        'left' => sideLeft,
        'right' => sideRight,
        _ => sideCentre,
      };

  /// A part of the room on the 2D plan (top = the wall seen in the photo).
  String roomAreaName(String key) => switch (key) {
        'top_left' => roomArea_top_left,
        'top' => roomArea_top,
        'top_right' => roomArea_top_right,
        'left' => roomArea_left,
        'right' => roomArea_right,
        'bottom_left' => roomArea_bottom_left,
        'bottom' => roomArea_bottom,
        'bottom_right' => roomArea_bottom_right,
        _ => roomArea_centre,
      };

  String roomTypeName(String key) => switch (key) {
        'living_room' => roomTypeLivingRoom,
        'bedroom' => roomTypeBedroom,
        'study' => roomTypeStudy,
        'dining_room' => roomTypeDiningRoom,
        'kitchen' => roomTypeKitchen,
        _ => roomTypeOther,
      };

  String styleName(String key) => switch (key) {
        'room' => styleRoom,
        'muji' => styleMuji,
        'nordic' => styleNordic,
        'modern' => styleModern,
        'industrial' => styleIndustrial,
        'cream' => styleCream,
        _ => key,
      };

  String styleDescription(String key) => switch (key) {
        'room' => styleRoomDesc,
        'muji' => styleMujiDesc,
        'nordic' => styleNordicDesc,
        'modern' => styleModernDesc,
        'industrial' => styleIndustrialDesc,
        'cream' => styleCreamDesc,
        _ => '',
      };

  /// Message code + params from the backend -> sentence.
  String message(String code, Map<String, dynamic> p) {
    String s(String k) => '${p[k] ?? ''}';
    String num2(String k) {
      final v = p[k];
      return v is num ? v.toStringAsFixed(2) : s(k);
    }

    int i(String k) => (p[k] as num?)?.toInt() ?? 0;

    return switch (code) {
      'legacy.text' => s('text'),
      'arr.high_occupancy' => msgArrHighOccupancy,
      'arr.check_bed' => msgArrCheckBed,
      'arr.missing_essential' =>
        msgArrMissingEssential(roomTypeName(s('room')).toLowerCase(), furniture(s('furniture')).toLowerCase()),
      'arr.sofa_coffee_table' => msgArrSofaCoffeeTable(furniture(s('furniture')), side(s('side'))),
      'arr.tv_opposite_sofa' => msgArrTvOppositeSofa,
      'arr.add_tv_wall' => msgArrAddTvWall,
      'arr.add_rug' => msgArrAddRug,
      'arr.tv_needs_stand' => msgArrTvNeedsStand,
      'arr.bed_clearance' => msgArrBedClearance,
      'arr.add_wardrobe' => msgArrAddWardrobe,
      'arr.bedside' => msgArrBedside,
      'arr.dining_add_chairs' => msgArrDiningAddChairs(i('count')),
      'arr.dining_clearance' => msgArrDiningClearance,
      'arr.desk_light' => msgArrDeskLight,
      'arr.storage_heavy' => msgArrStorageHeavy,
      'arr.add_lamp' => msgArrAddLamp,
      'arr.add_plant' => msgArrAddPlant,
      'arr.empty_start' => msgArrEmptyStart,
      'arr.empty_living' => msgArrEmptyLiving,
      'arr.empty_walkway' => msgArrEmptyWalkway,
      'arr.empty_compact' => msgArrEmptyCompact,
      'arr.empty_storage' => msgArrEmptyStorage,
      'arr.empty_two_zones' => msgArrEmptyTwoZones,
      'arr.empty_rug_zones' => msgArrEmptyRugZones,
      'size.fits' => msgSizeFits(sizeLabel(s('size')), num2('length'), num2('width'), s('walkway_cm')),
      'size.no_space' => msgSizeNoSpace(furniture(s('furniture'))),
      'size.extra' => msgSizeExtra(sizeLabel(s('size')), num2('length'), num2('width')),
      // A newer backend may send a code this app version does not know yet.
      _ => '',
    };
  }
}
