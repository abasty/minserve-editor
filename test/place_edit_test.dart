import 'package:flutter_test/flutter_test.dart';
import 'package:minserve_core/minserve_core.dart';
import 'package:minserve_editor/src/graph/service_edit.dart';

String page(String ecran) => 'debut: a\npages:\n  a:\n    ecran:\n$ecran';

void main() {
  macroTests();
  test('quelles instructions se placent', () {
    for (final n in [
      'position',
      'rectangle',
      'paragraphe',
      'ecrit',
      'repete',
      'affiche',
      'date',
      'heure',
    ]) {
      expect(canPlaceScreenItem(n), true, reason: n);
    }
    for (final n in ['efface', 'couleur', 'macro', 'fois', 'si', 'graphique']) {
      expect(canPlaceScreenItem(n), false, reason: n);
    }
  });

  test('une position : sa ligne et sa colonne changent, le reste non', () {
    final text = page('''
      - efface
      # le titre
      - position: {L: 3, C: 5}   # ici
      - ecrit: "Bonjour"
''');
    final r = placeScreenItem(text, 'a', 1, 12, 20);
    expect(r.index, 1);
    expect(r.text, contains('# le titre'));
    expect(r.text, contains('position: {L: 12, C: 20}'));
    expect(r.text, contains('ecrit: "Bonjour"'));
    expect(r.text.split('\n').length, text.split('\n').length);
  });

  test('un rectangle : son coin change, pas sa taille', () {
    final text = page('''
      - rectangle: {L: 2, C: 3, cols: 10, ligs: 4, fond: rouge}
''');
    final r = placeScreenItem(text, 'a', 0, 7, 9);
    expect(r.text, contains('rectangle: {L: 7, C: 9, cols: 10, ligs: 4'));
  });

  test('un texte précédé de sa position : on règle cette position', () {
    final text = page('''
      - position: {L: 3, C: 5}
      - ecrit: "Bonjour"
''');
    final r = placeScreenItem(text, 'a', 1, 8, 2);
    expect(r.index, 1);
    expect(r.text, contains('position: {L: 8, C: 2}'));
    expect('position'.allMatches(r.text).length, 1);
  });

  test('des attributs entre la position et le texte restent en place', () {
    final text = page('''
      - position: {L: 3, C: 5}
      - couleur: {encre: rouge}
      - doublehauteur
      - ecrit: "Titre"
''');
    final r = placeScreenItem(text, 'a', 3, 10, 11);
    expect(r.index, 3);
    expect(r.text, contains('position: {L: 10, C: 11}'));
    // Pas de position ajoutée : elle aurait annulé la couleur.
    expect('position'.allMatches(r.text).length, 1);
  });

  test('un texte sans position : on en ajoute une avant ses attributs', () {
    final text = page('''
      - efface
      - couleur: {encre: rouge}
      - doublehauteur
      - ecrit: "Titre"
''');
    final r = placeScreenItem(text, 'a', 3, 5, 6);
    // La position vient avant la couleur : la couleur la suit, rien n'est annulé.
    expect(r.index, 4);
    expect(
      r.text,
      contains(
        '      - efface\n'
        '      - position: {L: 5, C: 6}\n'
        '      - couleur: {encre: rouge}\n'
        '      - doublehauteur\n'
        '      - ecrit: "Titre"',
      ),
    );
  });

  test('un texte qui en suit un autre a sa propre position', () {
    final text = page('''
      - position: {L: 3, C: 5}
      - ecrit: "un"
      - ecrit: "deux"
''');
    final r = placeScreenItem(text, 'a', 2, 9, 9);
    // Le premier texte et sa position ne bougent pas.
    expect(r.index, 3);
    expect(
      r.text,
      contains(
        '      - position: {L: 3, C: 5}\n'
        '      - ecrit: "un"\n'
        '      - position: {L: 9, C: 9}\n'
        '      - ecrit: "deux"',
      ),
    );
  });

  test('refuse ce qui ne se place pas, et les cases hors de l\'écran', () {
    final text = page('''
      - efface
      - ecrit: "x"
''');
    expect(
      () => placeScreenItem(text, 'a', 0, 5, 5),
      throwsA(isA<EditException>()),
    );
    // La colonne 41 n'existe pas : le serveur refuse, le texte est inchangé.
    expect(
      () => placeScreenItem(text, 'a', 1, 5, 41),
      throwsA(isA<EditException>()),
    );
    expect(
      () => placeScreenItem(text, 'a', 7, 5, 5),
      throwsA(isA<EditException>()),
    );
  });

  test('une position écrite autrement qu\'en ligne : on le dit', () {
    final text = page('''
      - position:
          L: 3
          C: 5
      - ecrit: "x"
''');
    expect(
      () => placeScreenItem(text, 'a', 0, 5, 5),
      throwsA(isA<EditException>()),
    );
  });

  group('déplacer', () {
    test('la place connue : celle de la position qui gouverne', () {
      final text = page('''
      - efface
      - position: {L: 3, C: 5}
      - couleur: {encre: rouge}
      - ecrit: "x"
      - ecrit: "y"
      - rectangle: {L: 7, C: 8, cols: 2, ligs: 2, fond: bleu}
''');
      expect(screenItemPlace(text, 'a', 1), (3, 5));
      expect(screenItemPlace(text, 'a', 3), (3, 5));
      // « y » est précédé d'un texte : pas de position qui le gouverne.
      expect(screenItemPlace(text, 'a', 4), isNull);
      expect(screenItemPlace(text, 'a', 5), (7, 8));
      expect(screenItemPlace(text, 'a', 0), isNull);
      expect(screenItemPlace(text, 'a', 99), isNull);
    });

    test('une position en expression : place inconnue', () {
      final text = page('''
      - position: {L: "\$(2 + 1)", C: 5}
      - ecrit: "x"
''');
      expect(screenItemPlace(text, 'a', 1), isNull);
    });

    test('décaler : la place actuelle plus l\'écart', () {
      final text = page('''
      - position: {L: 3, C: 5}
      - ecrit: "x"
''');
      final r = shiftScreenItem(text, 'a', 1, 4, -2);
      expect(r.index, 1);
      expect(r.text, contains('position: {L: 7, C: 3}'));
    });

    test('décaler au-delà de l\'écran : ramené au bord', () {
      final text = page('''
      - position: {L: 3, C: 5}
      - ecrit: "x"
''');
      final r = shiftScreenItem(text, 'a', 1, 100, -100);
      expect(r.text, contains('position: {L: 24, C: 1}'));
    });

    test('sans place écrite : la case repère donnée', () {
      final text = page('''
      - ecrit: "x"
''');
      final r = shiftScreenItem(text, 'a', 0, 2, 3, fallback: (1, 1));
      // Une position est ajoutée avant le texte, à la case repère décalée.
      expect(r.index, 1);
      expect(r.text, contains('position: {L: 3, C: 4}'));
      expect(
        () => shiftScreenItem(text, 'a', 0, 2, 3),
        throwsA(isA<EditException>()),
      );
    });
  });

  group('dessiner un rectangle', () {
    test('ajouté à la place voulue, avec sa taille et sa couleur', () {
      final text = page('''
      - efface
      - ecrit: "x"
''');
      final r = addScreenRectangle(text, 'a', 1, 4, 6, 10, 3);
      expect(r.index, 1);
      expect(
        r.text,
        contains(
          '      - efface\n'
          '      - rectangle: {L: 4, C: 6, cols: 10, ligs: 3, '
          'fond: bleu}\n'
          '      - ecrit: "x"',
        ),
      );
      final end = addScreenRectangle(text, 'a', 2, 1, 1, 40, 1, color: 'rouge');
      expect(end.text, contains('cols: 40, ligs: 1, fond: rouge}'));
    });

    test('une taille que le serveur refuse : texte inchangé', () {
      final text = page('      - efface\n');
      expect(
        () => addScreenRectangle(text, 'a', 1, 4, 35, 10, 3),
        throwsA(isA<EditException>()),
      );
    });
  });
}

/// Placer ou déplacer un appel de macro : par ses paramètres `L` et `C`.
void macroTests() {
  const macros = r'''
debut: a
macros:
  cadre:
    parametres:
      - {nom: L, type: entier, defaut: 2, min: 1, max: 20}
      - {nom: C, type: entier, defaut: 3, min: 2, max: 37}
      - {nom: ligs, type: entier, defaut: 4, min: 1, max: 10}
      - {nom: cols, type: entier, defaut: 2, min: 1, max: 30}
    ecran:
      - rectangle: {L: $1, C: $2, cols: $4, ligs: $3, fond: bleu}
  titre:
    parametres:
      - {nom: L, type: entier, defaut: 4, min: 1, max: 23}
      - {nom: texte, type: texte, defaut: "Titre"}
    ecran:
      - position: {L: $1, C: 1}
      - ecrit: "$2"
  fixe:
    parametres:
      - {nom: ligs, type: entier, defaut: 1}
    ecran:
      - position: {L: 1, C: 1}
  vieille:
    - position: {L: $1, C: 1}
pages:
  a:
    ecran:
''';
  String withCalls(String calls) => '$macros$calls';

  Service service(String text) => Service.parseString(text);

  test('quelles macros se placent : celles qui ont un paramètre L entier', () {
    final s = service(withCalls('      - macro: [cadre]\n'));
    expect(canPlaceMacroCall(s.macros['cadre']), true);
    expect(canPlaceMacroCall(s.macros['titre']), true);
    expect(canPlaceMacroCall(s.macros['fixe']), false);
    // Une macro en liste d'instructions n'a pas de paramètres nommés.
    expect(canPlaceMacroCall(s.macros['vieille']), false);
    expect(canPlaceMacroCall(null), false);
    expect(macroCallName('macro: [cadre, 1, 2]'), 'cadre');
    expect(macroCallName('efface'), isNull);
  });

  test('placer : L et C, les derniers arguments par défaut sont omis', () {
    final text = withCalls('      - macro: [cadre, 5, 6, 2, 3]\n');
    final r = placeScreenItem(text, 'a', 0, 12, 20);
    expect(r.index, 0);
    expect(r.text, contains('      - macro: [cadre, 12, 20, 2, 3]'));
    // Un appel sans argument : les défauts complètent, puis sont omis.
    final plain = withCalls('      - macro: [cadre]\n');
    expect(
      placeScreenItem(plain, 'a', 0, 9, 8).text,
      contains('      - macro: [cadre, 9, 8]'),
    );
  });

  test('placer : ramené dans les bornes des paramètres', () {
    final text = withCalls('      - macro: [cadre]\n');
    // C va de 2 à 37, L de 1 à 20.
    expect(
      placeScreenItem(text, 'a', 0, 24, 40).text,
      contains('macro: [cadre, 20, 37]'),
    );
    expect(
      placeScreenItem(text, 'a', 0, 0, 1).text,
      contains('macro: [cadre, 1, 2]'),
    );
  });

  test('une macro qui n\'a que L : la colonne est laissée', () {
    final text = withCalls('      - macro: [titre, 4, "Menu"]\n');
    final r = placeScreenItem(text, 'a', 0, 10, 30);
    expect(r.text, contains('macro: [titre, 10, "Menu"]'));
    final shifted = shiftScreenItem(text, 'a', 0, 3, 7);
    expect(shifted.text, contains('macro: [titre, 7, "Menu"]'));
  });

  test('déplacer : la place de l\'appel plus l\'écart', () {
    final text = withCalls('      - macro: [cadre, 5, 6, 2, 3]\n');
    final r = shiftScreenItem(text, 'a', 0, 3, -2);
    expect(r.text, contains('macro: [cadre, 8, 4, 2, 3]'));
    // Au-delà des bornes de la macro : ramené au bord.
    final far = shiftScreenItem(text, 'a', 0, 100, 100);
    expect(far.text, contains('macro: [cadre, 20, 37, 2, 3]'));
  });

  test('une macro sans L : refusée, texte inchangé', () {
    final text = withCalls(
      '      - macro: [fixe]\n      - macro: [vieille, 3]\n',
    );
    for (final i in [0, 1]) {
      expect(
        () => placeScreenItem(text, 'a', i, 5, 5),
        throwsA(isA<EditException>()),
      );
      expect(
        () => shiftScreenItem(text, 'a', i, 1, 1),
        throwsA(isA<EditException>()),
      );
    }
  });

  test('un argument en expression : on peut le placer, pas le déplacer', () {
    final text = withCalls('      - macro: [cadre, "\$(2 + 3)", 6]\n');
    expect(
      placeScreenItem(text, 'a', 0, 9, 9).text,
      contains('macro: [cadre, 9, 9]'),
    );
    expect(
      () => shiftScreenItem(text, 'a', 0, 1, 1),
      throwsA(isA<EditException>()),
    );
  });
}
