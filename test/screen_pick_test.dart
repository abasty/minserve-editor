import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:minserve_core/minserve_core.dart';
import 'package:minserve_editor/src/graph/screen_form.dart';
import 'package:minserve_editor/src/preview/cell_origins.dart';
import 'package:minserve_editor/src/preview/screen_pick.dart';

import 'editor_page_test.dart' show pumpEditor, FakeFiles, codeText;

const _service = '''
debut: a
pages:
  a:
    ecran:
      - efface
      - position: {ligne: 3, col: 5}
      - ecrit: "Bonjour"
      - position: {ligne: 10, col: 1}
      - ecrit: "Fin"
''';

void main() {
  group('cases et rectangles', () {
    test('la case touchée : colonnes 1 à 40, lignes 0 à 24', () {
      const size = Size(400, 250); // cases de 10 × 10
      expect(cellAt(const Offset(0, 0), size), (0, 1));
      expect(cellAt(const Offset(9.9, 9.9), size), (0, 1));
      expect(cellAt(const Offset(10, 10), size), (1, 2));
      expect(cellAt(const Offset(399.9, 249.9), size), (24, 40));
      // Hors de l'écran : la case la plus proche.
      expect(cellAt(const Offset(-5, 500), size), (24, 1));
    });

    test('un rectangle par case', () {
      final rects = cellRects([(3, 5), (24, 40)], const Size(400, 250));
      expect(rects[0], const Rect.fromLTWH(40, 30, 10, 10));
      expect(rects[1], const Rect.fromLTWH(390, 240, 10, 10));
    });
  });

  test('un caractère en double hauteur est à lui sur ses deux lignes', () {
    final s = Service.parseString('''
debut: a
pages:
  a:
    ecran:
      - position: {ligne: 5, col: 1}
      - doublehauteur
      - ecrit: "AB"
''');
    final o = cellOrigins(s, s.pages['a']!, now: DateTime(2026));
    // Écrit en ligne 5, dessiné sur les lignes 4 et 5 : les deux sont à lui.
    expect(o.at(5, 1), 2);
    expect(o.at(4, 1), 2);
    expect(o.at(3, 1), isNull);
    expect(o.cellsOf(2), [(4, 1), (4, 2), (5, 1), (5, 2)]);
  });

  group('sur l\'aperçu', () {
    Offset cell(WidgetTester tester, int row, int col) {
      final r = tester.getRect(find.byKey(const Key('screen-pick')));
      return Offset(
        r.left + (col - 0.5) * r.width / 40,
        r.top + (row + 0.5) * r.height / 25,
      );
    }

    int? selected(WidgetTester tester) =>
        tester.widget<ScreenForm>(find.byType(ScreenForm)).selected;

    ScreenHighlightPainter painter(WidgetTester tester) =>
        tester
                .widget<CustomPaint>(find.byKey(const Key('screen-highlight')))
                .foregroundPainter!
            as ScreenHighlightPainter;

    Future<void> openPage(WidgetTester tester) async {
      await pumpEditor(tester, FakeFiles());
      await tester.enterText(find.byKey(const Key('code')), _service);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byKey(const Key('node-a')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('open-page')));
      await tester.pumpAndSettle();
    }

    testWidgets('toucher l\'écran choisit l\'élément, dans l\'onglet Écran', (
      tester,
    ) async {
      await openPage(tester);
      // On est sur l'onglet Résumé : pas de liste d'instructions.
      expect(find.byType(ScreenForm), findsNothing);
      await tester.tapAt(cell(tester, 3, 7));
      await tester.pumpAndSettle();
      expect(find.byType(ScreenForm), findsOneWidget);
      expect(selected(tester), 2);
      // Un autre élément.
      await tester.tapAt(cell(tester, 10, 2));
      await tester.pumpAndSettle();
      expect(selected(tester), 4);
      // Une case que la page n'a pas écrite : rien ne change.
      await tester.tapAt(cell(tester, 15, 20));
      await tester.pumpAndSettle();
      expect(selected(tester), 4);
    });

    testWidgets('le survol colore l\'élément, le choix reste coloré', (
      tester,
    ) async {
      await openPage(tester);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(cell(tester, 3, 6));
      await tester.pump();
      // « Bonjour » : 7 cases en ligne 3, colonnes 5 à 11.
      expect(painter(tester).hovered, [for (var c = 5; c <= 11; c++) (3, c)]);
      expect(painter(tester).selected, isEmpty);
      await mouse.moveTo(cell(tester, 15, 20));
      await tester.pump();
      expect(painter(tester).hovered, isEmpty);
      // Choisir : la zone reste colorée quand le pointeur s'en va.
      await tester.tapAt(cell(tester, 10, 1));
      await tester.pumpAndSettle();
      await mouse.moveTo(cell(tester, 15, 20));
      await tester.pump();
      expect(painter(tester).selected, [(10, 1), (10, 2), (10, 3)]);
    });

    testWidgets('choisir dans la liste colore la zone sur l\'aperçu', (
      tester,
    ) async {
      await openPage(tester);
      await tester.tapAt(cell(tester, 3, 7));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('screen-row-4')));
      await tester.tap(find.byKey(const Key('screen-row-4')));
      await tester.pumpAndSettle();
      expect(painter(tester).selected, [(10, 1), (10, 2), (10, 3)]);
    });

    testWidgets('un morceau de l\'écran : les éléments gardent leur numéro', (
      tester,
    ) async {
      await openPage(tester);
      await tester.tapAt(cell(tester, 10, 2));
      await tester.pumpAndSettle();
      expect(selected(tester), 4);
      // « 5 seule » : l'aperçu ne montre que l'élément 4, renuméroté 0.
      await tester.tap(find.text('5 seule'));
      await tester.pumpAndSettle();
      // Sans l'instruction « position » qui précède, « Fin » s'écrit en haut à
      // gauche : c'est là qu'on la touche.
      await tester.tapAt(cell(tester, 1, 2));
      await tester.pumpAndSettle();
      expect(selected(tester), 4);
      expect(painter(tester).selected, [(1, 1), (1, 2), (1, 3)]);
    });

    Future<void> openWith(WidgetTester tester, String text) async {
      await pumpEditor(tester, FakeFiles());
      await tester.enterText(find.byKey(const Key('code')), text);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byKey(const Key('node-a')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('open-page')));
      await tester.pumpAndSettle();
    }

    bool canPlace(WidgetTester tester) =>
        tester
            .widget<IconButton>(find.byKey(const Key('place-mode')))
            .onPressed !=
        null;

    testWidgets('placer un texte : sa position change, un clic suffit', (
      tester,
    ) async {
      await openPage(tester);
      await tester.tapAt(cell(tester, 3, 7)); // « Bonjour » : élément 2
      await tester.pumpAndSettle();
      expect(canPlace(tester), true);
      await tester.tap(find.byKey(const Key('place-mode')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('preview-hint')), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const Key('preview-hint'))).data,
        contains('instruction 3 (ecrit)'),
      );
      await tester.tapAt(cell(tester, 8, 12));
      await tester.pumpAndSettle();
      expect(codeText(tester), contains('position: {ligne: 8, col: 12}'));
      expect(codeText(tester), isNot(contains('ligne: 3, col: 5')));
      // Le texte est maintenant là, et le mode « placer » reste actif.
      expect(find.byKey(const Key('preview-hint')), findsOneWidget);
      expect(selected(tester), 2);
      // Un seul « défaire » le remet.
      await tester.tap(find.byKey(const Key('undo')));
      await tester.pumpAndSettle();
      expect(codeText(tester), contains('position: {ligne: 3, col: 5}'));
    });

    testWidgets('le pointeur montre la case visée', (tester) async {
      await openPage(tester);
      await tester.tapAt(cell(tester, 3, 7));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('place-mode')));
      await tester.pumpAndSettle();
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(cell(tester, 14, 22));
      await tester.pump();
      expect(painter(tester).hovered, [(14, 22)]);
      // Ce n'est plus l'élément qu'on désigne : un clic ne change pas de choix.
      expect(selected(tester), 2);
    });

    testWidgets('un texte sans position : une position est ajoutée avant lui', (
      tester,
    ) async {
      await openWith(tester, '''
debut: a
pages:
  a:
    ecran:
      - efface
      - ecrit: "x"
''');
      await tester.tapAt(cell(tester, 1, 1));
      await tester.pumpAndSettle();
      expect(selected(tester), 1);
      await tester.tap(find.byKey(const Key('place-mode')));
      await tester.pumpAndSettle();
      await tester.tapAt(cell(tester, 5, 6));
      await tester.pumpAndSettle();
      expect(
        codeText(tester),
        contains(
          '      - efface\n'
          '      - position: {ligne: 5, col: 6}\n'
          '      - ecrit: "x"',
        ),
      );
      // La position ajoutée avant l'instruction l'a décalée : elle reste choisie.
      expect(selected(tester), 2);
    });

    testWidgets('une instruction qui ne se place pas : le bouton est éteint', (
      tester,
    ) async {
      await openPage(tester);
      // Pas d'instruction choisie.
      expect(canPlace(tester), false);
      await tester.tapAt(cell(tester, 3, 7));
      await tester.pumpAndSettle();
      expect(canPlace(tester), true);
      // « efface » (élément 0) ne se place pas.
      await tester.ensureVisible(find.byKey(const Key('screen-row-0')));
      await tester.tap(find.byKey(const Key('screen-row-0')));
      await tester.pumpAndSettle();
      expect(selected(tester), 0);
      expect(canPlace(tester), false);
    });

    testWidgets('le mode « placer » s\'arrête quand on change d\'instruction', (
      tester,
    ) async {
      await openPage(tester);
      await tester.tapAt(cell(tester, 3, 7));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('place-mode')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('preview-hint')), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('screen-row-4')));
      await tester.tap(find.byKey(const Key('screen-row-4')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('preview-hint')), findsNothing);
    });

    // Un glisser de [dRow] lignes et [dCol] colonnes depuis la case donnée.
    Future<void> dragCells(
      WidgetTester tester,
      int row,
      int col,
      int dRow,
      int dCol,
    ) async {
      final r = tester.getRect(find.byKey(const Key('screen-pick')));
      await tester.dragFrom(
        cell(tester, row, col),
        Offset(dCol * r.width / 40, dRow * r.height / 25),
      );
      await tester.pumpAndSettle();
    }

    testWidgets(
      'glisser un texte le déplace de l\'écart, un seul « défaire »',
      (tester) async {
        await openPage(tester);
        await dragCells(tester, 3, 7, 2, 3); // « Bonjour » : de (3,5) à (5,8)
        expect(codeText(tester), contains('position: {ligne: 5, col: 8}'));
        expect(codeText(tester), isNot(contains('ligne: 3, col: 5')));
        // Prendre l'élément le choisit.
        expect(selected(tester), 2);
        await tester.tap(find.byKey(const Key('undo')));
        await tester.pumpAndSettle();
        expect(codeText(tester), contains('position: {ligne: 3, col: 5}'));
      },
    );

    testWidgets('pendant le glisser, l\'élément est montré à sa future place', (
      tester,
    ) async {
      await openPage(tester);
      final r = tester.getRect(find.byKey(const Key('screen-pick')));
      final g = await tester.startGesture(cell(tester, 3, 6));
      await g.moveBy(
        Offset(2 * r.width / 40, r.height / 25) + const Offset(1, 1),
      );
      await tester.pump();
      await g.moveBy(Offset(0, 0.5));
      await tester.pump();
      // « Bonjour » (3,5)–(3,11) décalé de 1 ligne et 2 colonnes.
      expect(painter(tester).ghost, [for (var c = 7; c <= 13; c++) (4, c)]);
      await g.up();
      await tester.pumpAndSettle();
      expect(painter(tester).ghost, isEmpty);
    });

    testWidgets('glisser une case vide ne change rien', (tester) async {
      await openPage(tester);
      await dragCells(tester, 15, 20, 2, 3);
      expect(codeText(tester), _service);
      expect(find.byType(ScreenForm), findsNothing);
    });

    testWidgets('un appel de macro ne se glisse pas', (tester) async {
      await openWith(tester, '''
debut: a
macros:
  trait:
    - position: {ligne: 5, col: 2}
    - ecrit: "ab"
pages:
  a:
    ecran:
      - macro: [trait]
''');
      final before = codeText(tester);
      await dragCells(tester, 5, 3, 2, 2);
      expect(codeText(tester), before);
    });

    testWidgets('dessiner un rectangle : un glisser, ajouté après le choix', (
      tester,
    ) async {
      await openPage(tester);
      expect(
        tester.widget<IconButton>(find.byKey(const Key('rect-mode'))).onPressed,
        isNull,
      );
      await tester.tapAt(cell(tester, 3, 7)); // choisit l'élément 2
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('rect-mode')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('preview-hint')), findsOneWidget);
      await dragCells(tester, 14, 6, 3, 9); // de (14,6) à (17,15)
      expect(
        codeText(tester),
        contains(
          '      - ecrit: "Bonjour"\n'
          '      - rectangle: {ligne: 14, col: 6, largeur: 10, hauteur: 4, '
          'couleur: bleu}\n'
          '      - position: {ligne: 10, col: 1}',
        ),
      );
      // Le rectangle est choisi (élément 3), le mode est fini.
      expect(selected(tester), 3);
      expect(find.byKey(const Key('preview-hint')), findsNothing);
    });

    testWidgets('un rectangle dessiné à l\'envers est le même', (tester) async {
      await openPage(tester);
      await tester.tapAt(cell(tester, 3, 7));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('rect-mode')));
      await tester.pumpAndSettle();
      await dragCells(tester, 17, 15, -3, -9);
      expect(
        codeText(tester),
        contains('rectangle: {ligne: 14, col: 6, largeur: 10, hauteur: 4'),
      );
    });

    testWidgets('sans instruction choisie : le rectangle va à la fin', (
      tester,
    ) async {
      await openPage(tester);
      // Ouvre l'onglet Écran sans rien choisir.
      final tab = find.descendant(
        of: find.byKey(const Key('page-tabs')),
        matching: find.text('Écran'),
      );
      await tester.ensureVisible(tab);
      await tester.tap(tab);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('rect-mode')));
      await tester.pumpAndSettle();
      await dragCells(tester, 20, 2, 1, 4);
      expect(
        codeText(tester),
        contains(
          '      - ecrit: "Fin"\n'
          '      - rectangle: {ligne: 20, col: 2, largeur: 5, hauteur: 2',
        ),
      );
    });

    testWidgets('« placer » et « rectangle » ne vont pas ensemble', (
      tester,
    ) async {
      await openPage(tester);
      await tester.tapAt(cell(tester, 3, 7));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('place-mode')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('rect-mode')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(find.byKey(const Key('preview-hint'))).data,
        contains('dessiner un rectangle'),
      );
      await tester.tap(find.byKey(const Key('place-mode')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(find.byKey(const Key('preview-hint'))).data,
        contains('placer l\'instruction'),
      );
    });

    testWidgets('l\'aperçu d\'une page non modifiable ne réagit pas', (
      tester,
    ) async {
      await pumpEditor(tester, FakeFiles());
      // Texte invalide : le graphe n'est plus modifiable.
      await tester.enterText(find.byKey(const Key('code')), 'pages: 3\n');
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const Key('screen-pick')), findsNothing);
    });
  });
}
