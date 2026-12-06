import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:minserve_editor/src/graph/service_edit.dart';

import 'editor_page_test.dart' show pumpEditor, FakeFiles, codeText;

String page(String ecran) => 'debut: a\npages:\n  a:\n    ecran:\n$ecran';

void main() {
  group('les clés avec leurs nouveaux noms', () {
    test('modifier, ajouter, retirer un paramètre', () {
      final neu = page('      - position: {L: 3, C: 5}\n');
      expect(
        setScreenParam(neu, 'a', 0, 'position', 'L', 9),
        contains('position: {L: 9, C: 5}'),
      );
      final paragraph = page(
        '      - paragraphe: {valeur: "x", L: 1, ligs: 2}\n',
      );
      final withCols = setScreenParam(
        paragraph,
        'a',
        0,
        'paragraphe',
        'cols',
        20,
      );
      expect(withCols, contains('{valeur: "x", L: 1, ligs: 2, cols: 20}'));
      expect(
        setScreenParam(withCols, 'a', 0, 'paragraphe', 'cols', null),
        contains('{valeur: "x", L: 1, ligs: 2}'),
      );
    });

    test('placer, déplacer', () {
      final text = page('''
      - position: {L: 3, C: 5}
      - ecrit: "x"
      - rectangle: {L: 7, C: 8, cols: 2, ligs: 2, fond: bleu}
''');
      expect(screenItemPlace(text, 'a', 1), (3, 5));
      expect(screenItemPlace(text, 'a', 2), (7, 8));
      final placed = placeScreenItem(text, 'a', 1, 12, 20);
      expect(placed.text, contains('position: {L: 12, C: 20}'));
      final shifted = shiftScreenItem(text, 'a', 2, 1, 1);
      expect(shifted.text, contains('rectangle: {L: 8, C: 9, cols: 2'));
    });

    test('un texte sans position : une position est ajoutée', () {
      final r = placeScreenItem(page('      - ecrit: "x"\n'), 'a', 0, 4, 6);
      expect(r.text, contains('      - position: {L: 4, C: 6}\n'));
    });

    test('extraire : les noms proposés sont ceux des clés', () {
      final v = extractableValues(
        page(
          '      - position: {L: 3, C: 5}\n      - couleur: {encre: rouge}\n',
        ),
        'a',
        0,
        1,
      );
      expect(v.map((e) => e.name), ['L', 'C', 'encre']);
    });
  });

  group('dans l\'éditeur', () {
    const neu = '''
debut: a
pages:
  a:
    ecran:
      - position: {L: 3, C: 5}
      - ecrit: "Bonjour"
      - rectangle: {L: 7, C: 8, cols: 2, ligs: 2, fond: bleu}
    entree:
      zonesaisie: {L: 24, C: 1, cols: 3}
      validation: [envoi]
    action:
      saisies:
        - {choix: "1", touche: envoi, suivant: a}
''';

    Future<void> openScreen(WidgetTester tester, String text) async {
      await pumpEditor(tester, FakeFiles());
      await tester.enterText(find.byKey(const Key('code')), text);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byKey(const Key('node-a')));
      await tester.pump();
      final tab = find.descendant(
        of: find.byKey(const Key('page-tabs')),
        matching: find.text('Écran'),
      );
      await tester.ensureVisible(tab);
      await tester.tap(tab);
      await tester.pumpAndSettle();
    }

    testWidgets('les champs portent les nouveaux noms et écrivent dessus', (
      tester,
    ) async {
      await openScreen(tester, neu);
      for (final k in ['L', 'C']) {
        expect(find.byKey(Key('screen-a-0-$k')), findsOneWidget);
      }
      for (final k in ['L', 'C', 'cols', 'ligs', 'fond']) {
        expect(find.byKey(Key('screen-a-2-$k')), findsOneWidget);
      }
      final field = find.byKey(const Key('screen-a-0-L'));
      await tester.ensureVisible(field);
      await tester.enterText(field, '9');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(codeText(tester), contains('position: {L: 9, C: 5}'));
    });

    testWidgets('la zone de saisie : mêmes champs, nouveaux noms', (
      tester,
    ) async {
      await openScreen(tester, neu);
      final tab = find.descendant(
        of: find.byKey(const Key('page-tabs')),
        matching: find.text('Saisie'),
      );
      await tester.ensureVisible(tab);
      await tester.tap(tab);
      await tester.pumpAndSettle();
      for (final k in ['L', 'C', 'cols']) {
        expect(find.byKey(Key('input-$k-a')), findsOneWidget);
      }
      await tester.enterText(find.byKey(const Key('input-cols-a')), '6');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(codeText(tester), contains('zonesaisie: {L: 24, C: 1, cols: 6}'));
    });

    testWidgets('une instruction ajoutée depuis la liste : nouveaux noms', (
      tester,
    ) async {
      await openScreen(tester, neu);
      final add = find.byKey(const Key('screen-add-1')).first;
      await tester.ensureVisible(add);
      await tester.tap(add);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('instruction-filter')),
        'rectangle',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('instruction-rectangle')));
      await tester.pumpAndSettle();
      expect(
        codeText(tester),
        contains('rectangle: {L: 1, C: 1, cols: 10, ligs: 1, fond: blanc}'),
      );
    });
  });

  group('migrer les noms', () {
    const old = '''
debut: a
macros:
  coin:
    - position: {ligne: \$1, col: 2}
pages:
  a:
    ecran:
      - position: {ligne: 3, col: 5}
      - couleur: {texte: rouge}
      - ecrit: "Bonjour"
''';

    Future<void> open(WidgetTester tester, String text) async {
      await pumpEditor(tester, FakeFiles());
      await tester.enterText(find.byKey(const Key('code')), text);
      await tester.pump(const Duration(milliseconds: 400));
    }

    testWidgets('un ancien service est refusé, un bouton le réécrit', (
      tester,
    ) async {
      await open(tester, old);
      // Le serveur ne comprend plus les anciens noms : l'erreur dit lequel, et le
      // bouton est là.
      expect(find.byKey(const Key('node-a')), findsNothing);
      expect(find.byKey(const Key('migrate-names')), findsOneWidget);
      expect(
        tester
            .widget<IconButton>(find.byKey(const Key('migrate-names')))
            .tooltip,
        contains('5 clés à renommer'),
      );
      expect(find.textContaining('clé inconnue : ligne'), findsWidgets);
      expect(find.textContaining('(baguette)'), findsWidgets);
      await tester.tap(find.byKey(const Key('migrate-names')));
      await tester.pumpAndSettle();
      final text = codeText(tester);
      expect(text, contains(r'position: {L: $1, C: 2}'));
      expect(text, contains('position: {L: 3, C: 5}'));
      expect(text, contains('couleur: {encre: rouge}'));
      expect(find.text('5 clés renommées.'), findsOneWidget);
      // Le service est maintenant valide, plus de bouton.
      expect(find.byKey(const Key('migrate-names')), findsNothing);
      expect(find.textContaining('Service valide'), findsOneWidget);
      // Un seul « défaire » remet tout.
      await tester.tap(find.byKey(const Key('undo')));
      await tester.pumpAndSettle();
      expect(codeText(tester), old);
      expect(find.byKey(const Key('migrate-names')), findsOneWidget);
    });

    testWidgets(
      'pas de bouton : nouveaux noms, ou texte qui n\'est pas du YAML',
      (tester) async {
        await open(
          tester,
          old
              .replaceAll('ligne', 'L')
              .replaceAll('col:', 'C:')
              .replaceAll('texte', 'encre'),
        );
        expect(find.byKey(const Key('migrate-names')), findsNothing);
        await tester.enterText(find.byKey(const Key('code')), 'debut: [a\n');
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byKey(const Key('migrate-names')), findsNothing);
      },
    );
  });
}
