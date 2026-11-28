import 'package:flutter_test/flutter_test.dart';
import 'package:minserve_editor/src/graph/service_edit.dart';

String page(String ecran) => 'debut: a\npages:\n  a:\n    ecran:\n$ecran';

void main() {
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
      - position: {ligne: 3, col: 5}   # ici
      - ecrit: "Bonjour"
''');
    final r = placeScreenItem(text, 'a', 1, 12, 20);
    expect(r.index, 1);
    expect(r.text, contains('# le titre'));
    expect(r.text, contains('position: {ligne: 12, col: 20}'));
    expect(r.text, contains('ecrit: "Bonjour"'));
    expect(r.text.split('\n').length, text.split('\n').length);
  });

  test('un rectangle : son coin change, pas sa taille', () {
    final text = page('''
      - rectangle: {ligne: 2, col: 3, largeur: 10, hauteur: 4, couleur: rouge}
''');
    final r = placeScreenItem(text, 'a', 0, 7, 9);
    expect(
      r.text,
      contains('rectangle: {ligne: 7, col: 9, largeur: 10, hauteur: 4'),
    );
  });

  test('un texte précédé de sa position : on règle cette position', () {
    final text = page('''
      - position: {ligne: 3, col: 5}
      - ecrit: "Bonjour"
''');
    final r = placeScreenItem(text, 'a', 1, 8, 2);
    expect(r.index, 1);
    expect(r.text, contains('position: {ligne: 8, col: 2}'));
    expect('position'.allMatches(r.text).length, 1);
  });

  test('des attributs entre la position et le texte restent en place', () {
    final text = page('''
      - position: {ligne: 3, col: 5}
      - couleur: {texte: rouge}
      - doublehauteur
      - ecrit: "Titre"
''');
    final r = placeScreenItem(text, 'a', 3, 10, 11);
    expect(r.index, 3);
    expect(r.text, contains('position: {ligne: 10, col: 11}'));
    // Pas de position ajoutée : elle aurait annulé la couleur.
    expect('position'.allMatches(r.text).length, 1);
  });

  test('un texte sans position : on en ajoute une avant ses attributs', () {
    final text = page('''
      - efface
      - couleur: {texte: rouge}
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
        '      - position: {ligne: 5, col: 6}\n'
        '      - couleur: {texte: rouge}\n'
        '      - doublehauteur\n'
        '      - ecrit: "Titre"',
      ),
    );
  });

  test('un texte qui en suit un autre a sa propre position', () {
    final text = page('''
      - position: {ligne: 3, col: 5}
      - ecrit: "un"
      - ecrit: "deux"
''');
    final r = placeScreenItem(text, 'a', 2, 9, 9);
    // Le premier texte et sa position ne bougent pas.
    expect(r.index, 3);
    expect(
      r.text,
      contains(
        '      - position: {ligne: 3, col: 5}\n'
        '      - ecrit: "un"\n'
        '      - position: {ligne: 9, col: 9}\n'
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
          ligne: 3
          col: 5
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
      - position: {ligne: 3, col: 5}
      - couleur: {texte: rouge}
      - ecrit: "x"
      - ecrit: "y"
      - rectangle: {ligne: 7, col: 8, largeur: 2, hauteur: 2, couleur: bleu}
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
      - position: {ligne: "\$(2 + 1)", col: 5}
      - ecrit: "x"
''');
      expect(screenItemPlace(text, 'a', 1), isNull);
    });

    test('décaler : la place actuelle plus l\'écart', () {
      final text = page('''
      - position: {ligne: 3, col: 5}
      - ecrit: "x"
''');
      final r = shiftScreenItem(text, 'a', 1, 4, -2);
      expect(r.index, 1);
      expect(r.text, contains('position: {ligne: 7, col: 3}'));
    });

    test('décaler au-delà de l\'écran : ramené au bord', () {
      final text = page('''
      - position: {ligne: 3, col: 5}
      - ecrit: "x"
''');
      final r = shiftScreenItem(text, 'a', 1, 100, -100);
      expect(r.text, contains('position: {ligne: 24, col: 1}'));
    });

    test('sans place écrite : la case repère donnée', () {
      final text = page('''
      - ecrit: "x"
''');
      final r = shiftScreenItem(text, 'a', 0, 2, 3, fallback: (1, 1));
      // Une position est ajoutée avant le texte, à la case repère décalée.
      expect(r.index, 1);
      expect(r.text, contains('position: {ligne: 3, col: 4}'));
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
          '      - rectangle: {ligne: 4, col: 6, largeur: 10, hauteur: 3, '
          'couleur: bleu}\n'
          '      - ecrit: "x"',
        ),
      );
      final end = addScreenRectangle(text, 'a', 2, 1, 1, 40, 1, color: 'rouge');
      expect(end.text, contains('largeur: 40, hauteur: 1, couleur: rouge}'));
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
