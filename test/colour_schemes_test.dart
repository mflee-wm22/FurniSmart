import 'package:flutter_test/flutter_test.dart';
import 'package:furnismart/data/models/recommendations.dart';
import 'package:furnismart/features/recommendations/widgets/colour_schemes.dart';

const _plan = LayoutPlan(roomLengthM: 4, roomWidthM: 3.5, items: [
  LayoutItem(furnitureType: 'sofa', xM: 0.9, yM: 0, widthM: 2.1, depthM: 0.9, suggested: false,
      photoId: 'f1', photoXM: 0.9, photoYM: 0, colourHex: '#111111'),
  LayoutItem(furnitureType: 'chair', xM: 3, yM: 2, widthM: 0.5, depthM: 0.5, suggested: false),
  LayoutItem(furnitureType: 'bookshelf', xM: 0, yM: 0, widthM: 0.9, depthM: 0.35, suggested: true),
]);

void main() {
  setUp(ColourSchemeStore.clearMemory);

  test('a colour set paints the photo pieces, old-plan pieces by type and new pieces in the style', () {
    const s = ColourScheme(id: '1', name: 'A', style: 'muji', colours: {'f1': '#EDE3D1'},
        byType: {'chair': '#8C9A86'}, styleColours: {'bookshelf': '#A88B64'});
    final out = s.applyTo(_plan, {'f1'});
    expect([for (final i in out.items) i.colourHex], ['#EDE3D1', '#8C9A86', '#A88B64']);
    // A photo piece not in the set goes back to its own colour.
    const own = ColourScheme(id: '2', name: 'B', style: 'muji', colours: {});
    expect(own.applyTo(_plan, {'f1'}).items.first.colourHex, isNull);
  });

  test('a room keeps at most three sets, and they survive being read back', () async {
    final store = ColourSchemeStore(null);
    final sets = [for (var k = 0; k < 4; k++) ColourScheme(id: '$k', name: 'S$k', style: 'nordic', colours: {'f1': '#FFFFFF'})];
    await store.save('room', sets);
    final back = store.load('room');
    expect(back.map((s) => s.name), ['S0', 'S1', 'S2']);
    expect(back.first.colours, {'f1': '#FFFFFF'});
    await store.setActive('room', '1');
    expect(store.activeId('room'), '1');
    expect(store.load('other'), isEmpty);
  });
}
