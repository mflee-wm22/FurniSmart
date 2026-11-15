/// Default floor size (length along the wall, depth) in metres of every piece
/// the user can add in the layout editor.
///
/// Keep in sync with FURNITURE in backend/app/ai/furniture_classes.py;
/// test/piece_catalog_test.dart fails if the two drift apart.
const pieceCatalog = <String, (double, double)>{
  'sofa': (2.10, 0.90),
  'armchair': (0.85, 0.85),
  'chair': (0.50, 0.50),
  'dining table': (1.40, 0.90),
  'coffee table': (1.10, 0.60),
  'side table': (0.50, 0.50),
  'desk': (1.20, 0.60),
  'bed': (1.60, 2.05),
  'wardrobe': (1.50, 0.60),
  'cabinet': (1.00, 0.45),
  'bookshelf': (0.90, 0.35),
  'tv stand': (1.60, 0.45),
  'lamp': (0.40, 0.40),
  'rug': (2.00, 1.40),
  'potted plant': (0.40, 0.40),
  'refrigerator': (0.70, 0.70),
  'ottoman': (0.60, 0.60),
};
