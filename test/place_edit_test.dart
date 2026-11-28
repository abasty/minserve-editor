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
}
