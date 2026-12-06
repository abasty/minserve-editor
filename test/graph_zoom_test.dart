import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'editor_page_test.dart' show pumpEditor, FakeFiles;

const _service = '''
debut: a
pages:
  a:
    ecran: [efface]
    entree: {zonesaisie: {L: 24, C: 1, cols: 1}, validation: [envoi]}
    action: {saisies: [{touche: envoi, suivant: b}]}
  b:
    ecran: [efface]
''';

void main() {
  Future<void> open(WidgetTester tester) async {
    await pumpEditor(tester, FakeFiles());
    await tester.enterText(find.byKey(const Key('code')), _service);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
  }

  Matrix4 view(WidgetTester tester) => tester
      .widget<InteractiveViewer>(find.byType(InteractiveViewer))
      .transformationController!
      .value;

  double scale(WidgetTester tester) => view(tester).getMaxScaleOnAxis();

  testWidgets('les boutons zoomer et dézoomer changent l\'échelle', (
    tester,
  ) async {
    await open(tester);
    final start = scale(tester);
    await tester.tap(find.byKey(const Key('zoom-in')));
    await tester.pump();
    expect(scale(tester), closeTo(start * 1.25, 0.001));
    await tester.tap(find.byKey(const Key('zoom-out')));
    await tester.pump();
    expect(scale(tester), closeTo(start, 0.001));
    // Les limites tiennent.
    for (var i = 0; i < 30; i++) {
      await tester.tap(find.byKey(const Key('zoom-in')));
    }
    await tester.pump();
    expect(scale(tester), closeTo(2.5, 0.001));
    // Dézoomer ne passe pas sous la limite (le graphe de ce test est petit : le
    // visionneur le garde au moins à sa taille).
    for (var i = 0; i < 60; i++) {
      await tester.tap(find.byKey(const Key('zoom-out')));
    }
    await tester.pump();
    expect(scale(tester), lessThan(start + 0.001));
    expect(scale(tester), greaterThanOrEqualTo(0.15));
  });

  testWidgets('zoomer sur la page sélectionnée : elle est centrée', (
    tester,
  ) async {
    await open(tester);
    final button = find.byKey(const Key('zoom-selection'));
    expect(tester.widget<IconButton>(button).onPressed, isNull);
    await tester.tap(find.byKey(const Key('node-b')));
    await tester.pumpAndSettle();
    expect(tester.widget<IconButton>(button).onPressed, isNotNull);
    final before = scale(tester);
    await tester.tap(button);
    await tester.pump();
    expect(scale(tester), greaterThan(before));
    // Le centre de la page est au centre de la zone du graphe.
    final area = tester.getRect(find.byKey(const Key('graph-area')));
    final node = tester.getCenter(find.byKey(const Key('node-b')));
    expect(node.dx, closeTo(area.center.dx, 2));
    expect(node.dy, closeTo(area.center.dy, 2));
  });
}
