import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:minserve_core/minserve_core.dart';
import 'package:minserve_editor/src/assets.dart';
import 'package:minserve_editor/src/preview/cell_origins.dart';
import 'package:minserve_editor/src/preview/page_preview.dart';
import 'package:minterm_view/minterm_view.dart';

Service parse(String ecran, {String macros = '', String init = ''}) =>
    Service.parseString('''
debut: a
$init$macros
pages:
  a:
    ecran:
$ecran
''');

CellOrigins origins(Service s, [Map<String, String> vars = const {}]) =>
    cellOrigins(s, s.pages['a']!, variables: vars, now: DateTime(2026));

void main() {
  test('chaque case sait quel élément de la liste l\'a écrite', () {
    final s = parse('''
      - efface
      - position: {ligne: 3, col: 5}
      - ecrit: "Bonjour"
      - position: {ligne: 10, col: 1}
      - ecrit: "Fin"
''');
    final o = origins(s);
    // « Bonjour » (élément 2) : colonnes 5 à 11 de la ligne 3.
    for (var c = 5; c <= 11; c++) {
      expect(o.at(3, c), 2, reason: 'col $c');
    }
    expect(o.at(3, 12), isNull);
    expect(o.at(10, 1), 4);
    expect(o.at(10, 3), 4);
    expect(o.cellsOf(4), [(10, 1), (10, 2), (10, 3)]);
    expect(o.items, [2, 4]);
  });

  test('« efface » n\'écrit pas sur des cases déjà vides', () {
    // Rien n'a changé à l'écran : la case n'a pas d'auteur.
    final o = origins(parse('      - efface\n'));
    expect(o.items, isEmpty);
  });

  test('la dernière instruction qui change une case la possède', () {
    final o = origins(
      parse('''
      - position: {ligne: 2, col: 1}
      - ecrit: "AAAA"
      - position: {ligne: 2, col: 3}
      - ecrit: "bb"
'''),
    );
    expect(o.at(2, 1), 1);
    expect(o.at(2, 2), 1);
    expect(o.at(2, 3), 3);
    expect(o.at(2, 4), 3);
  });

  test('une macro est un seul élément, tout ce qu\'elle écrit lui revient', () {
    final s = parse(
      '''
      - efface
      - macro: [trait, 5]
      - position: {ligne: 9, col: 1}
      - ecrit: "x"
''',
      macros: r'''
macros:
  trait:
    - position: {ligne: $1, col: 2}
    - ecrit: "ab"
    - position: {ligne: $1, col: 10}
    - ecrit: "cd"
''',
    );
    final o = origins(s);
    expect(o.cellsOf(1), [(5, 2), (5, 3), (5, 10), (5, 11)]);
    expect(o.at(9, 1), 3);
  });

  test('un fois, un si : l\'élément qui les contient', () {
    final s = parse('''
      - fois:
          nombre: 3
          variable: i
          ecran:
            - position: {ligne: "\$(2 + \$i)", col: 1}
            - ecrit: "l"
      - si:
          connecte: true
          alors:
            - position: {ligne: 20, col: 1}
            - ecrit: "oui"
          sinon:
            - position: {ligne: 21, col: 1}
            - ecrit: "non"
''');
    final o = origins(s);
    expect(o.cellsOf(0), [(2, 1), (3, 1), (4, 1)]);
    // Une seule des deux branches s'écrit (selon la connexion), trois cases :
    // c'est le `si` qui en est l'auteur, pas ses instructions intérieures.
    final si = o.cellsOf(1);
    expect(si, hasLength(3));
    expect(si.map((e) => e.$1).toSet().single, anyOf(20, 21));
    expect(o.items, [0, 1]);
  });

  test('les attributs comptent : changer la couleur d\'une case la prend', () {
    final o = origins(
      parse('''
      - position: {ligne: 4, col: 1}
      - ecrit: "abc"
      - position: {ligne: 4, col: 1}
      - couleur: {texte: rouge}
      - ecrit: "abc"
'''),
    );
    expect([o.at(4, 1), o.at(4, 2), o.at(4, 3)], [4, 4, 4]);
  });

  test('un fichier « affiche » : il revient à son élément', () {
    final s = parse('''
      - efface
      - affiche: logo.vdt
''');
    // Positionne en ligne 3, colonne 1 et écrit « XYZ ».
    final assets = MapAssets({
      'logo.vdt': Uint8List.fromList([0x1F, 0x43, 0x41, 0x58, 0x59, 0x5A]),
    });
    final o = cellOrigins(
      s,
      s.pages['a']!,
      now: DateTime(2026),
      source: assets,
    );
    expect(o.cellsOf(1), [(3, 1), (3, 2), (3, 3)]);
  });

  test('c\'est le même écran que l\'aperçu', () {
    // Les instructions rendues une à une donnent les mêmes cases qu'en bloc.
    final s = parse(
      '''
      - efface
      - couleur: {texte: rouge, fond: bleu}
      - position: {ligne: 2, col: 2}
      - ecrit: " titre "
      - macro: [trait, 5]
      - position: {ligne: 12, col: 3}
      - doublehauteur
      - ecrit: "grand"
''',
      macros: r'''
macros:
  trait:
    - position: {ligne: $1, col: 1}
    - repete: {caractere: "-", nombre: 40}
''',
    );
    final o = origins(s);
    final preview = renderPreview(
      s,
      s.pages['a']!,
      now: DateTime(2026),
      inputZone: false,
    );
    // Toute case que la page a changée a un auteur, et seulement celles-là :
    // les cases sans auteur sont celles d'un terminal vide.
    final blank = TMinitel();
    for (var r = 1; r <= 24; r++) {
      for (var c = 1; c <= 40; c++) {
        final a = preview.minitel.screen[r][c];
        final b = blank.screen[r][c];
        final same =
            (a.code & 0x7F) == (b.code & 0x7F) &&
            a.gAttr == b.gAttr &&
            a.lAttr == b.lAttr;
        expect(o.at(r, c) == null, same, reason: 'case $r,$c');
      }
    }
  });
}
