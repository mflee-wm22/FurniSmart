/// Everything the detector can recognise, in the order shown in pickers.
///
/// Keep in sync with CLASS_NAMES in backend/app/ai/furniture_classes.py;
/// test/piece_catalog_test.dart fails if the two drift apart.
const detectableFurniture = <String>[
  'sofa',
  'armchair',
  'chair',
  'dining table',
  'coffee table',
  'side table',
  'desk',
  'bed',
  'wardrobe',
  'cabinet',
  'bookshelf',
  'tv stand',
  'tv',
  'lamp',
  'rug',
  'potted plant',
  'curtain',
  'mirror',
  'refrigerator',
  'ottoman',
  'window',
  'door',
];

/// Doors and windows: drawn on the 2D plan, never counted as furniture.
const openingTypes = <String>{'window', 'door'};
