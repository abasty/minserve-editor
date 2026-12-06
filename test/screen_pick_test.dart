import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
      - position: {L: 3, C: 5}
      - ecrit: "Bonjour"
      - position: {L: 10, C: 1}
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
      - position: {L: 5, C: 1}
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

  test('l\'empreinte : ce que l\'élément dessine seul, sans les attributs invisibles', () {
    final s = Service.parseString(r'''
debut: a
macros:
  trace:
    - position: {L: 5, C: 5}
    - ecrit: "x"
    - position: {L: 6, C: 5}
    - couleur: {encre: rouge}
    - ecrit: "   "
pages:
  a:
    ecran:
      - efface
      - position: {L: 6, C: 5}
      - ecrit: "   "
      - macro: [trace]
      - position: {L: 8, C: 1}
      - ecrit: "texte"
''');
    final o = cellOrigins(s, s.pages['a']!, now: DateTime(2026));
    // Sur la page, la macro change aussi les trois espaces (leur encre) ...
    expect(o.cellsOf(3), [(5, 5), (6, 5), (6, 6), (6, 7)]);
    // ... mais seul son « x » se voit sur un écran effacé.
    expect(o.footprintOf(3), [(5, 5)]);
    // On désigne ce qu'on voit : la case (6, 6) n'a que des espaces qui changent
    // d'encre, rien à désigner.
    expect(o.pickAt(6, 6), isNull);
    expect(o.pickAt(5, 5), 3);
    // Un texte sans `position` dans son élément ne se rend pas seul.
    expect(o.footprintOf(5), isNull);
    // Un élément qui ne dessine rien de visible : pas d'empreinte.
    expect(o.footprintOf(0), isNull);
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
      // Une case que la page n'a pas écrite : plus rien n'est choisi.
      await tester.tapAt(cell(tester, 15, 20));
      await tester.pumpAndSettle();
      expect(selected(tester), isNull);
    });

    testWidgets('toucher une case vide ou le fond ne choisit plus rien', (
      tester,
    ) async {
      await openPage(tester);
      await tester.tapAt(cell(tester, 3, 7));
      await tester.pumpAndSettle();
      expect(selected(tester), 2);
      // Une case que la page n'a pas écrite.
      await tester.tapAt(cell(tester, 15, 20));
      await tester.pumpAndSettle();
      expect(selected(tester), isNull);
      expect(painter(tester).selected, isEmpty);
      // Le fond noir autour de l'écran.
      await tester.tapAt(cell(tester, 3, 7));
      await tester.pumpAndSettle();
      expect(selected(tester), 2);
      final area = tester.getRect(find.byKey(const Key('preview-screen')));
      final screen = tester.getRect(find.byKey(const Key('screen-pick')));
      final outside = Offset(area.left + 1, area.top + 1);
      expect(screen.contains(outside), false);
      await tester.tapAt(outside);
      await tester.pumpAndSettle();
      expect(selected(tester), isNull);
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

    testWidgets(
      'glisser un texte sans position : une position est ajoutée avant lui',
      (tester) async {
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
        final r = tester.getRect(find.byKey(const Key('screen-pick')));
        await tester.dragFrom(
          cell(tester, 1, 1),
          Offset(5 * r.width / 40, 4 * r.height / 25),
        );
        await tester.pumpAndSettle();
        expect(
          codeText(tester),
          contains(
            '      - efface\n'
            '      - position: {L: 5, C: 6}\n'
            '      - ecrit: "x"',
          ),
        );
        // La position ajoutée avant l'instruction l'a décalée : elle reste choisie.
        expect(selected(tester), 2);
      },
    );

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
        expect(codeText(tester), contains('position: {L: 5, C: 8}'));
        expect(codeText(tester), isNot(contains('ligne: 3, col: 5')));
        // Prendre l'élément le choisit.
        expect(selected(tester), 2);
        await tester.tap(find.byKey(const Key('undo')));
        await tester.pumpAndSettle();
        expect(codeText(tester), contains('position: {L: 3, C: 5}'));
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
    - position: {L: 5, C: 2}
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

    const sized = r'''
debut: a
macros:
  barre:
    parametres:
      - {nom: L, type: entier, defaut: 2, min: 1, max: 24}
      - {nom: cols, type: entier, defaut: 4, min: 1, max: 12}
    ecran:
      - rectangle: {L: $1, C: 20, cols: $2, ligs: 1, fond: rouge}
pages:
  a:
    ecran:
      - efface
      - rectangle: {L: 5, C: 3, cols: 6, ligs: 3, fond: bleu}
      - macro: [barre, 15]
''';

    testWidgets(
      'la poignée : seulement sur l\'élément choisi, en bas à droite',
      (tester) async {
        await openWith(tester, sized);
        expect(painter(tester).handle, isNull);
        await tester.tapAt(cell(tester, 5, 3)); // le rectangle : élément 1
        await tester.pumpAndSettle();
        expect(painter(tester).handle, (7, 8));
        // Une instruction sans taille : pas de poignée.
        await tester.tapAt(cell(tester, 15, 21)); // la macro : élément 2
        await tester.pumpAndSettle();
        expect(painter(tester).handle, (15, 23));
      },
    );

    testWidgets('tirer la poignée change ligs et cols, un seul « défaire »', (
      tester,
    ) async {
      await openWith(tester, sized);
      await tester.tapAt(cell(tester, 5, 3));
      await tester.pumpAndSettle();
      await dragCells(tester, 7, 8, 2, 3); // 3 lignes et 6 colonnes -> 5 et 9
      expect(
        codeText(tester),
        contains('rectangle: {L: 5, C: 3, cols: 9, ligs: 5, fond: bleu}'),
      );
      // La position ne bouge pas, et l'élément reste choisi.
      expect(selected(tester), 1);
      await tester.tap(find.byKey(const Key('undo')));
      await tester.pumpAndSettle();
      expect(codeText(tester), contains('cols: 6, ligs: 3'));
    });

    testWidgets('rapetisser : au moins une case, et pas hors de l\'écran', (
      tester,
    ) async {
      await openWith(tester, sized);
      await tester.tapAt(cell(tester, 5, 3));
      await tester.pumpAndSettle();
      await dragCells(tester, 7, 8, -5, -9);
      expect(codeText(tester), contains('cols: 1, ligs: 1'));
    });

    testWidgets('un appel de macro à paramètre cols : la largeur seulement', (
      tester,
    ) async {
      await openWith(tester, sized);
      await tester.tapAt(cell(tester, 15, 21));
      await tester.pumpAndSettle();
      await dragCells(tester, 15, 23, 3, 5); // les lignes ne comptent pas
      expect(codeText(tester), contains('- macro: [barre, 15, 9]'));
      // Borné par le max du paramètre (12).
      await tester.tapAt(cell(tester, 15, 21));
      await tester.pumpAndSettle();
      await dragCells(tester, 15, 28, 0, 10);
      expect(codeText(tester), contains('- macro: [barre, 15, 12]'));
    });

    testWidgets(
      'ajouter un rectangle : choisi dans la liste, zone à la souris',
      (tester) async {
        await openPage(tester);
        await tester.tap(find.byKey(const Key('add-instruction')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('instruction-rectangle')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('preview-hint')), findsOneWidget);
        await dragCells(tester, 14, 6, 3, 9); // de (14,6) à (17,15)
        expect(
          codeText(tester),
          contains(
            '      - position: {L: 3, C: 5}\n'
            '      - ecrit: "Bonjour"\n'
            '      - position: {L: 10, C: 1}\n',
          ),
        );
        expect(
          codeText(tester),
          contains('rectangle: {L: 14, C: 6, cols: 10, ligs: 4, fond: blanc}'),
        );
        // Le rectangle est choisi, le mode est fini.
        expect(find.byKey(const Key('preview-hint')), findsNothing);
        expect(painter(tester).handle, (17, 15));
      },
    );

    testWidgets('ajouter un texte : un clic place sa position', (tester) async {
      await openPage(tester);
      await tester.tap(find.byKey(const Key('add-instruction')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('instruction-ecrit')));
      await tester.pumpAndSettle();
      await tester.tapAt(cell(tester, 12, 20));
      await tester.pumpAndSettle();
      expect(
        codeText(tester),
        contains('      - position: {L: 12, C: 20}\n      - ecrit: "Texte"'),
      );
    });

    testWidgets(
      'ajouter : une instruction sans place s\'ajoute tout de suite',
      (tester) async {
        await openPage(tester);
        await tester.tap(find.byKey(const Key('add-instruction')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('instruction-efface')));
        await tester.pumpAndSettle();
        expect(
          codeText(tester),
          contains('      - ecrit: "Fin"\n      - efface'),
        );
        expect(find.byKey(const Key('preview-hint')), findsNothing);
      },
    );

    testWidgets('ajouter un minget qui se place : directement sa zone', (
      tester,
    ) async {
      await openWith(tester, sized);
      await tester.tap(find.byKey(const Key('add-instruction')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('instruction-filter')),
        'barre',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('instruction-macro-barre')));
      await tester.pumpAndSettle();
      // Pas de dialogue d'arguments : on désigne tout de suite la zone.
      expect(find.byKey(const Key('preview-hint')), findsOneWidget);
      await dragCells(tester, 10, 4, 0, 5); // L = 10, 6 colonnes
      expect(codeText(tester), contains('- macro: [barre, 10, 6]'));
      expect(find.byKey(const Key('preview-hint')), findsNothing);
    });

    testWidgets('supprimer l\'élément choisi : la touche Suppr', (
      tester,
    ) async {
      await openPage(tester);
      await tester.tapAt(cell(tester, 3, 7)); // « Bonjour » : élément 2
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await tester.pumpAndSettle();
      expect(codeText(tester), isNot(contains('Bonjour')));
      expect(codeText(tester), contains('"Fin"'));
      expect(selected(tester), isNull);
      // Un seul « défaire » le remet.
      await tester.tap(find.byKey(const Key('undo')));
      await tester.pumpAndSettle();
      expect(codeText(tester), contains('Bonjour'));
    });

    testWidgets('supprimer : l\'icône, éteinte sans choix', (tester) async {
      await openPage(tester);
      bool enabled() =>
          tester
              .widget<IconButton>(find.byKey(const Key('delete-instruction')))
              .onPressed !=
          null;
      expect(enabled(), false);
      await tester.tapAt(cell(tester, 10, 2)); // « Fin » : élément 4
      await tester.pumpAndSettle();
      expect(enabled(), true);
      await tester.tap(find.byKey(const Key('delete-instruction')));
      await tester.pumpAndSettle();
      expect(codeText(tester), isNot(contains('"Fin"')));
      expect(enabled(), false);
    });

    const withZone = r'''
debut: a
pages:
  a:
    ecran: [efface]
    entree:
      zonesaisie: {L: 20, C: 15, cols: 6}
      validation: [envoi]
    action:
      saisies:
        - {touche: envoi, suivant: a}
''';

    testWidgets('la zone de saisie : choisie, déplacée, redimensionnée', (
      tester,
    ) async {
      await openWith(tester, withZone);
      await tester.tapAt(cell(tester, 20, 17));
      await tester.pumpAndSettle();
      // On passe à l'onglet Saisie, la zone est choisie et a sa poignée.
      expect(find.byKey(const Key('input-cols-a')), findsOneWidget);
      expect(painter(tester).selected, [
        for (var c = 15; c <= 20; c++) (20, c),
      ]);
      expect(painter(tester).handle, (20, 20));
      await dragCells(tester, 20, 17, -2, 3);
      expect(codeText(tester), contains('zonesaisie: {L: 18, C: 18, cols: 6}'));
      expect(painter(tester).handle, (18, 23));
      await dragCells(tester, 18, 23, 0, 2);
      expect(codeText(tester), contains('{L: 18, C: 18, cols: 8}'));
      // Toucher à côté ne choisit plus rien.
      await tester.tapAt(cell(tester, 5, 5));
      await tester.pumpAndSettle();
      expect(painter(tester).selected, isEmpty);
    });

    testWidgets('une zone à curseur invisible se voit et se choisit encore', (
      tester,
    ) async {
      await openWith(
        tester,
        withZone.replaceFirst('cols: 6}', 'cols: 6, curseur: invisible}'),
      );
      await tester.tapAt(cell(tester, 20, 17));
      await tester.pumpAndSettle();
      expect(painter(tester).handle, (20, 20));
    });

    const twoZones = r'''
debut: a
pages:
  a:
    ecran: [efface]
    entree:
      zones:
        - {nom: pseudo, L: 5, C: 10, cols: 6}
        - {nom: texte, L: 8, C: 3, cols: 10, ligs: 3}
      validation: [envoi]
    action:
      saisies:
        - {touche: envoi, suivant: a}
''';

    testWidgets(
      'plusieurs zones : chacune se choisit, se déplace, se redimensionne',
      (tester) async {
        await openWith(tester, twoZones);
        // La deuxième zone : lignes 8 à 10, colonnes 3 à 12.
        await tester.tapAt(cell(tester, 9, 5));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('input-zones')), findsOneWidget);
        expect(painter(tester).selected, hasLength(30));
        expect(painter(tester).handle, (10, 12));
        await dragCells(tester, 9, 5, 2, 4);
        expect(
          codeText(tester),
          contains('{nom: texte, L: 10, C: 7, cols: 10, ligs: 3}'),
        );
        // La poignée règle les deux côtés.
        await dragCells(tester, 12, 16, 1, 3);
        expect(
          codeText(tester),
          contains('{nom: texte, L: 10, C: 7, cols: 13, ligs: 4}'),
        );
        // La première n'a pas bougé ; elle se choisit à son tour.
        expect(
          codeText(tester),
          contains('{nom: pseudo, L: 5, C: 10, cols: 6}'),
        );
        await tester.tapAt(cell(tester, 5, 12));
        await tester.pumpAndSettle();
        expect(painter(tester).selected, hasLength(6));
        expect(painter(tester).handle, (5, 15));
      },
    );

    testWidgets(
      'l\'onglet Saisie : une fiche par zone, des champs qui écrivent',
      (tester) async {
        await openWith(tester, twoZones);
        await tester.tapAt(cell(tester, 9, 5)); // la deuxième zone
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('zone-card-0')), findsOneWidget);
        expect(find.byKey(const Key('zone-card-1')), findsOneWidget);
        // Le nom, un nombre, une clé facultative qu'on retire.
        Future<void> enter(String key, String value) async {
          await tester.ensureVisible(find.byKey(Key(key)));
          await tester.enterText(find.byKey(Key(key)), value);
          await tester.testTextInput.receiveAction(TextInputAction.done);
          await tester.pumpAndSettle();
        }

        await enter('zone-1-nom', 'message');
        expect(codeText(tester), contains('nom: message,'));
        await enter('zone-1-max', '20');
        expect(codeText(tester), contains('ligs: 3, max: 20}'));
        await enter('zone-1-max', '');
        expect(codeText(tester), isNot(contains('max:')));
        // Une valeur refusée par le serveur : le texte ne change pas.
        final before = codeText(tester);
        await enter('zone-1-cols', '99');
        expect(codeText(tester), before);
        // Les attributs locaux.
        await tester.ensureVisible(find.byKey(const Key('zone-0-inversion')));
        await tester.tap(find.byKey(const Key('zone-0-inversion')));
        await tester.pumpAndSettle();
        expect(codeText(tester), contains('cols: 6, inversion: actif}'));
        await tester.tap(find.byKey(const Key('zone-0-masque')));
        await tester.pumpAndSettle();
        expect(codeText(tester), contains('masque: true'));
        await tester.tap(find.byKey(const Key('zone-0-masque')));
        await tester.pumpAndSettle();
        expect(codeText(tester), isNot(contains('masque')));
      },
    );

    testWidgets(
      'monter une instruction : la flèche reste sous la souris, on peut recommencer',
      (tester) async {
        final items = [
          for (var i = 0; i < 14; i++) '      - ecrit: "ligne $i"',
        ];
        await openWith(
          tester,
          'debut: a\npages:\n  a:\n    ecran:\n${items.join('\n')}\n',
        );
        final tab = find.descendant(
          of: find.byKey(const Key('page-tabs')),
          matching: find.text('Écran'),
        );
        await tester.ensureVisible(tab);
        await tester.tap(tab);
        await tester.pumpAndSettle();
        final up = find.byKey(const Key('screen-up-9'));
        await tester.ensureVisible(up);
        await tester.pumpAndSettle();
        final spot = tester.getCenter(up);
        await tester.tapAt(spot);
        await tester.pumpAndSettle();
        // L'instruction 9 est devenue la 8, et sa flèche est au même endroit.
        expect(selected(tester), 8);
        expect(tester.getCenter(find.byKey(const Key('screen-up-8'))), spot);
        // Un deuxième clic au même endroit la monte encore.
        await tester.tapAt(spot);
        await tester.pumpAndSettle();
        expect(selected(tester), 7);
        expect(tester.getCenter(find.byKey(const Key('screen-up-7'))), spot);
        final text = codeText(tester);
        expect(text.indexOf('ligne 9'), lessThan(text.indexOf('ligne 7')));
        // Et la descendre : la flèche « bas » suit de la même façon.
        final down = find.byKey(const Key('screen-down-7'));
        final spotDown = tester.getCenter(down);
        await tester.tapAt(spotDown);
        await tester.pumpAndSettle();
        expect(selected(tester), 8);
        expect(
          tester.getCenter(find.byKey(const Key('screen-down-8'))),
          spotDown,
        );
      },
    );

    testWidgets(
      'monter une zone : la flèche reste sous la souris, on peut recommencer',
      (tester) async {
        final zones = [
          for (var i = 0; i < 6; i++)
            '        - {nom: z$i, L: ${i * 3 + 2}, C: 4, cols: 5}',
        ];
        await openWith(tester, '''
debut: a
pages:
  a:
    ecran: [efface]
    entree:
      zones:
${zones.join('\n')}
      validation: [envoi]
    action:
      saisies:
        - {touche: envoi, suivant: a}
''');
        await tester.tapAt(cell(tester, 14, 6)); // la zone 4 (ligne 14)
        await tester.pumpAndSettle();
        final up = find.byKey(const Key('zone-up-4'));
        await tester.ensureVisible(up);
        await tester.pumpAndSettle();
        final spot = tester.getCenter(up);
        await tester.tapAt(spot);
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.byKey(const Key('zone-up-3'))), spot);
        await tester.tapAt(spot);
        await tester.pumpAndSettle();
        expect(tester.getCenter(find.byKey(const Key('zone-up-2'))), spot);
        final text = codeText(tester);
        expect(text.indexOf('nom: z4'), lessThan(text.indexOf('nom: z2')));
      },
    );

    testWidgets('monter, descendre une zone : elle reste choisie', (
      tester,
    ) async {
      await openWith(tester, twoZones);
      await tester.tapAt(cell(tester, 9, 5)); // la zone « texte » : 30 cases
      await tester.pumpAndSettle();
      expect(painter(tester).selected, hasLength(30));
      await tester.ensureVisible(find.byKey(const Key('zone-up-1')));
      await tester.tap(find.byKey(const Key('zone-up-1')));
      await tester.pumpAndSettle();
      // Elle est maintenant la première, et c'est toujours elle qui est choisie.
      expect(
        codeText(tester).indexOf('nom: texte'),
        lessThan(codeText(tester).indexOf('nom: pseudo')),
      );
      expect(painter(tester).selected, hasLength(30));
      await tester.ensureVisible(find.byKey(const Key('zone-down-0')));
      await tester.tap(find.byKey(const Key('zone-down-0')));
      await tester.pumpAndSettle();
      expect(painter(tester).selected, hasLength(30));
      expect(painter(tester).handle, (10, 12));
    });

    testWidgets('monter, descendre une instruction : elle reste choisie', (
      tester,
    ) async {
      await openPage(tester);
      await tester.tapAt(cell(tester, 3, 7)); // « Bonjour » : élément 2
      await tester.pumpAndSettle();
      expect(selected(tester), 2);
      await tester.ensureVisible(find.byKey(const Key('screen-up-2')));
      await tester.tap(find.byKey(const Key('screen-up-2')));
      await tester.pumpAndSettle();
      expect(selected(tester), 1);
      expect(
        codeText(tester).indexOf('ecrit: "Bonjour"'),
        lessThan(codeText(tester).indexOf('position: {L: 3')),
      );
      await tester.ensureVisible(find.byKey(const Key('screen-down-1')));
      await tester.tap(find.byKey(const Key('screen-down-1')));
      await tester.pumpAndSettle();
      expect(selected(tester), 2);
      // Le « Bonjour » est toujours celui qui est surligné sur l'aperçu.
      expect(painter(tester).selected, isNotEmpty);
    });

    testWidgets('l\'ordre des zones : les flèches échangent deux zones', (
      tester,
    ) async {
      await openWith(tester, twoZones);
      await tester.tapAt(cell(tester, 9, 5));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('zone-up-1')));
      await tester.tap(find.byKey(const Key('zone-up-1')));
      await tester.pumpAndSettle();
      final text = codeText(tester);
      expect(text.indexOf('nom: texte'), lessThan(text.indexOf('nom: pseudo')));
      expect(
        tester.widget<IconButton>(find.byKey(const Key('zone-up-0'))).onPressed,
        isNull,
      );
    });

    testWidgets(
      'supprimer une zone : l\'autre reste ; la dernière, avec confirmation',
      (tester) async {
        await openWith(tester, twoZones);
        await tester.tapAt(cell(tester, 9, 5));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byKey(const Key('zone-delete-1')));
        await tester.tap(find.byKey(const Key('zone-delete-1')));
        await tester.pumpAndSettle();
        expect(codeText(tester), isNot(contains('nom: texte')));
        expect(codeText(tester), contains('nom: pseudo'));
        // La dernière : une confirmation, qui dit ce qui part avec elle.
        await tester.ensureVisible(find.byKey(const Key('zone-delete-0')));
        await tester.tap(find.byKey(const Key('zone-delete-0')));
        await tester.pumpAndSettle();
        expect(find.textContaining('dernière zone'), findsOneWidget);
        await tester.tap(find.text('Annuler'));
        await tester.pumpAndSettle();
        expect(codeText(tester), contains('nom: pseudo'));
        await tester.tap(find.byKey(const Key('zone-delete-0')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Retirer'));
        await tester.pumpAndSettle();
        expect(codeText(tester), isNot(contains('entree')));
        expect(codeText(tester), isNot(contains('action')));
      },
    );

    testWidgets('la touche Suppr retire la zone choisie', (tester) async {
      await openWith(tester, twoZones);
      await tester.tapAt(cell(tester, 9, 5));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await tester.pumpAndSettle();
      expect(codeText(tester), isNot(contains('nom: texte')));
      expect(codeText(tester), contains('nom: pseudo'));
    });

    testWidgets('ajouter une zone : on la trace sur l\'aperçu', (tester) async {
      await openWith(tester, twoZones);
      await tester.tap(find.byKey(const Key('add-zone')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('preview-hint')), findsOneWidget);
      await dragCells(tester, 14, 6, 2, 9); // de (14,6) à (16,15)
      expect(
        codeText(tester),
        contains('{nom: zone3, L: 14, C: 6, cols: 10, ligs: 3}'),
      );
      // La nouvelle zone est choisie, le mode est fini.
      expect(find.byKey(const Key('preview-hint')), findsNothing);
      expect(painter(tester).selected, hasLength(30));
    });

    testWidgets(
      'ajouter une zone par un clic : 10 colonnes, et à une zonesaisie',
      (tester) async {
        await openWith(tester, withZone); // une zonesaisie L:20 C:15 cols:6
        await tester.tap(find.byKey(const Key('add-zone')));
        await tester.pumpAndSettle();
        await tester.tapAt(cell(tester, 5, 3));
        await tester.pumpAndSettle();
        // La zonesaisie passe en liste ; la nouvelle est la deuxième.
        expect(codeText(tester), contains('zones:'));
        expect(codeText(tester), isNot(contains('zonesaisie')));
        expect(
          codeText(tester),
          contains('- {nom: zone2, L: 5, C: 3, cols: 10}'),
        );
      },
    );

    testWidgets('ajouter une zone à une page sans saisie', (tester) async {
      await openWith(tester, '''
debut: a
pages:
  a:
    ecran: [efface]
''');
      await tester.tap(find.byKey(const Key('add-zone')));
      await tester.pumpAndSettle();
      await tester.tapAt(cell(tester, 5, 3));
      await tester.pumpAndSettle();
      expect(
        codeText(tester),
        contains('- {nom: zone1, L: 5, C: 3, cols: 10}'),
      );
      expect(codeText(tester), contains('validation: [envoi]'));
      expect(codeText(tester), contains('suivant: a'));
    });

    testWidgets('le bouton d\'ajout s\'annule', (tester) async {
      await openWith(tester, twoZones);
      await tester.tap(find.byKey(const Key('add-zone')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('add-zone')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('preview-hint')), findsNothing);
    });

    testWidgets('une zone de message : seulement vers le haut ou le bas', (
      tester,
    ) async {
      await openWith(
        tester,
        withZone.replaceFirst(
          'zonesaisie: {L: 20, C: 15, cols: 6}',
          'zonemessage: {L: 10, ligs: 4}',
        ),
      );
      await tester.tapAt(cell(tester, 11, 7));
      await tester.pumpAndSettle();
      expect(painter(tester).handle, (13, 40));
      await dragCells(tester, 11, 7, 3, 5);
      expect(codeText(tester), contains('zonemessage: {L: 13, ligs: 4}'));
      await dragCells(tester, 16, 40, 2, -9);
      expect(codeText(tester), contains('zonemessage: {L: 13, ligs: 6}'));
    });

    testWidgets('annuler l\'ajout : le même bouton', (tester) async {
      await openPage(tester);
      await tester.tap(find.byKey(const Key('add-instruction')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('instruction-rectangle')));
      await tester.pumpAndSettle();
      final before = codeText(tester);
      await tester.tap(find.byKey(const Key('add-instruction')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('preview-hint')), findsNothing);
      await dragCells(tester, 14, 6, 3, 9); // choisit ou rien, ne dessine pas
      expect(codeText(tester), before);
    });

    testWidgets('sans toucher la poignée, glisser déplace toujours', (
      tester,
    ) async {
      await openWith(tester, sized);
      await tester.tapAt(cell(tester, 5, 3));
      await tester.pumpAndSettle();
      await dragCells(tester, 5, 3, 1, 1);
      expect(
        codeText(tester),
        contains('rectangle: {L: 6, C: 4, cols: 6, ligs: 3'),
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
