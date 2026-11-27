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
  setUp(LegacyColourSets.clearMemory);

  test('a colour set paints the photo pieces, old-plan pieces by type and new pieces in the style', () {
    const s = ColourScheme(id: '1', name: 'A', style: 'muji', colours: {'f1': '#EDE3D1'},
        byType: {'chair': '#8C9A86'}, styleColours: {'bookshelf': '#A88B64'});
    final out = s.applyTo(_plan, {'f1'});
    expect([for (final i in out.items) i.colourHex], ['#EDE3D1', '#8C9A86', '#A88B64']);
    // A photo piece not in the set goes back to its own colour.
    const own = ColourScheme(id: '2', name: 'B', style: 'muji', colours: {});
    expect(own.applyTo(_plan, {'f1'}).items.first.colourHex, isNull);
  });

  test('the sets travel to and from the server as JSON, at most three', () {
    final sets = ColourSets(
      sets: [for (var k = 0; k < 4; k++) ColourScheme(id: '$k', name: 'S$k', style: 'nordic', colours: {'f1': '#FFFFFF'})],
      active: '1',
    );
    final json = sets.toJson();
    expect((json['sets'] as List).length, 3);
    final back = ColourSets.fromJson(json);
    expect(back.sets.map((s) => s.name), ['S0', 'S1', 'S2']);
    expect(back.activeSet?.name, 'S1');
    expect(ColourSets.fromJson(null).sets, isEmpty);
    expect(ColourSets.fromJson({'sets': 'broken'}).sets, isEmpty);   // bad data never breaks a room
  });

  test('sets an older version kept on the phone can be read once and forgotten', () async {
    LegacyColourSets.putForTest('room', [const ColourScheme(id: 'x', name: 'Old', style: 'muji', colours: {})],
        active: 'x');
    final legacy = LegacyColourSets(null);
    final old = legacy.load('room');
    expect(old.sets.single.name, 'Old');
    expect(old.active, 'x');
    await legacy.forget('room');
    expect(legacy.load('room').sets, isEmpty);
  });
}
