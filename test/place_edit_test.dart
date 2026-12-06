import 'package:flutter_test/flutter_test.dart';
import 'package:minserve_core/minserve_core.dart';
import 'package:minserve_editor/src/graph/service_edit.dart';

String page(String ecran) => 'debut: a\npages:\n  a:\n    ecran:\n$ecran';

void main() {
  macroTests();
  resizeTests();
  addAtTests();
  zoneTests();
  formZoneTests();
  zoneEditTests();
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

/// Régler la taille : `ligs` et `cols`.
void resizeTests() {
  const base = r'''
debut: a
macros:
  barre:
    parametres:
      - {nom: L, type: entier, defaut: 2}
      - {nom: cols, type: entier, defaut: 4, min: 2, max: 12}
    ecran:
      - rectangle: {L: $1, C: 1, cols: $2, ligs: 1, fond: rouge}
  fixe:
    parametres:
      - {nom: L, type: entier, defaut: 2}
    ecran:
      - position: {L: $1, C: 1}
pages:
  a:
    ecran:
''';
  Service svc(String calls) => Service.parseString('$base$calls');

  test('quels côtés se règlent', () {
    final s = svc(
      '      - rectangle: {L: 1, C: 1, cols: 2, ligs: 2, fond: bleu}\n'
      '      - macro: [barre]\n'
      '      - macro: [fixe]\n'
      '      - efface\n',
    );
    final items = screenItems(
      '$base      - rectangle: {L: 1, C: 1, cols: 2, ligs: 2, fond: bleu}\n'
          '      - macro: [barre]\n      - macro: [fixe]\n      - efface\n',
      'a',
    );
    SizeAxes? axes(int i) => screenItemSizeAxes(
      items[i],
      s.macros[macroCallName(items[i].text) ?? ''],
    );
    expect(axes(0), (ligs: true, cols: true));
    expect(axes(1), (ligs: false, cols: true));
    expect(axes(2), isNull);
    expect(axes(3), isNull);
  });

  test('un rectangle : ligs et cols, bornés par l\'écran', () {
    const text =
        '$base      - rectangle: {L: 20, C: 30, cols: 4, ligs: 2, fond: bleu}\n';
    expect(
      resizeScreenItem(text, 'a', 0, 1, 3),
      contains('{L: 20, C: 30, cols: 7, ligs: 3, fond: bleu}'),
    );
    expect(
      resizeScreenItem(text, 'a', 0, 100, 100),
      contains('{L: 20, C: 30, cols: 11, ligs: 5, fond: bleu}'),
    );
    expect(
      resizeScreenItem(text, 'a', 0, -100, -100),
      contains('cols: 1, ligs: 1'),
    );
  });

  test('un paragraphe', () {
    const text =
        '$base      - paragraphe: {valeur: "x", L: 2, ligs: 3, C: 2, cols: 10}\n';
    expect(
      resizeScreenItem(text, 'a', 0, 2, -4),
      contains('ligs: 5, C: 2, cols: 6}'),
    );
  });

  test('une macro : bornes du paramètre, et un côté absent est laissé', () {
    const text = '$base      - macro: [barre, 5, 6]\n';
    expect(
      resizeScreenItem(text, 'a', 0, 4, 2),
      contains('- macro: [barre, 5, 8]'),
    );
    expect(
      resizeScreenItem(text, 'a', 0, 0, 100),
      contains('- macro: [barre, 5, 12]'),
    );
    expect(
      resizeScreenItem(text, 'a', 0, 0, -100),
      contains('- macro: [barre, 5, 2]'),
    );
  });

  test('refus : macro sans taille, instruction sans taille, expression', () {
    const text =
        '$base      - macro: [fixe]\n      - efface\n'
        '      - rectangle: {L: 1, C: 1, cols: "\$(1 + 1)", ligs: 1, fond: bleu}\n';
    for (final i in [0, 1, 2]) {
      expect(
        () => resizeScreenItem(text, 'a', i, 1, 1),
        throwsA(isA<EditException>()),
      );
    }
  });
}

/// Ajouter une instruction posée sur une zone désignée.
void addAtTests() {
  const base = r'''
debut: a
macros:
  barre:
    parametres:
      - {nom: L, type: entier, defaut: 2}
      - {nom: C, type: entier, defaut: 2}
      - {nom: cols, type: entier, defaut: 4, min: 2, max: 12}
    ecran:
      - rectangle: {L: $1, C: $2, cols: $3, ligs: 1, fond: rouge}
pages:
  a:
    ecran:
      - efface
''';
  Service svc() => Service.parseString(base);

  test('un rectangle : posé et à la taille de la zone', () {
    final r = addScreenItemAt(
      base,
      'a',
      1,
      'rectangle: {L: 1, C: 1, cols: 10, ligs: 1, fond: blanc}',
      top: 5,
      left: 8,
      height: 3,
      width: 12,
      sized: true,
    );
    expect(r.index, 1);
    expect(
      r.text,
      contains('rectangle: {L: 5, C: 8, cols: 12, ligs: 3, fond: blanc}'),
    );
  });

  test('un clic (sized faux) : la taille par défaut est gardée', () {
    final r = addScreenItemAt(
      base,
      'a',
      1,
      'rectangle: {L: 1, C: 1, cols: 10, ligs: 1, fond: blanc}',
      top: 5,
      left: 8,
    );
    expect(r.text, contains('{L: 5, C: 8, cols: 10, ligs: 1, fond: blanc}'));
  });

  test('un texte : une position est ajoutée avant lui', () {
    final r = addScreenItemAt(base, 'a', 1, 'ecrit: "Texte"', top: 4, left: 6);
    expect(r.index, 2);
    expect(
      r.text,
      contains(
        '      - efface\n      - position: {L: 4, C: 6}\n      - ecrit: "Texte"',
      ),
    );
  });

  test('un appel de macro : L, C et la largeur', () {
    final macro = svc().macros['barre'];
    final r = addScreenItemAt(
      base,
      'a',
      1,
      'macro: [barre]',
      top: 7,
      left: 3,
      width: 9,
      sized: true,
      macro: macro,
    );
    expect(r.text, contains('- macro: [barre, 7, 3, 9]'));
  });
}

/// Déplacer et redimensionner la zone de saisie.
void zoneTests() {
  const field = r'''
debut: a
pages:
  a:
    ecran: [efface]
    entree:
      zonesaisie: {L: 20, C: 15, cols: 6, encre: rouge}
      validation: [envoi]
    action:
      saisies:
        - {touche: envoi, suivant: a}
''';
  final message = field.replaceFirst(
    'zonesaisie: {L: 20, C: 15, cols: 6, encre: rouge}',
    'zonemessage: {L: 10, ligs: 4}',
  );

  test('déplacer une zone de saisie : ligne et colonne, dans l\'écran', () {
    final t = moveInputZone(field, 'a', -2, 3);
    expect(t, contains('zonesaisie: {L: 18, C: 18, cols: 6, encre: rouge}'));
    final far = moveInputZone(field, 'a', 100, 100);
    expect(far, contains('L: 24, C: 35, cols: 6'));
    final near = moveInputZone(field, 'a', -100, -100);
    expect(near, contains('L: 0, C: 1, cols: 6'));
  });

  test('déplacer une zone de message : la ligne seulement', () {
    final t = moveInputZone(message, 'a', 3, 9);
    expect(t, contains('zonemessage: {L: 13, ligs: 4}'));
    expect(moveInputZone(message, 'a', 100, 0), contains('L: 21, ligs: 4'));
  });

  test('redimensionner : cols d\'une saisie, ligs d\'un message', () {
    expect(
      resizeInputZone(field, 'a', 5, 2),
      contains('{L: 20, C: 15, cols: 8, encre: rouge}'),
    );
    expect(resizeInputZone(field, 'a', 0, 100), contains('cols: 26'));
    expect(resizeInputZone(field, 'a', 0, -100), contains('cols: 1,'));
    expect(
      resizeInputZone(message, 'a', 2, 9),
      contains('zonemessage: {L: 10, ligs: 6}'),
    );
    expect(resizeInputZone(message, 'a', 100, 0), contains('ligs: 15'));
  });

  test('une page sans zone : refusé', () {
    const none = 'debut: a\npages:\n  a:\n    ecran: [efface]\n';
    expect(() => moveInputZone(none, 'a', 1, 1), throwsA(isA<EditException>()));
    expect(
      () => resizeInputZone(none, 'a', 1, 1),
      throwsA(isA<EditException>()),
    );
  });
}

/// Plusieurs zones de saisie (`zones`).
void formZoneTests() {
  const form = r'''
debut: a
pages:
  a:
    ecran: [efface]
    entree:
      zones:
        - {nom: pseudo, L: 5, C: 10, cols: 6}
        - {nom: texte, L: 8, C: 3, cols: 10, ligs: 3, max: 30}
      validation: [envoi]
    action:
      saisies:
        - {touche: envoi, suivant: a}
''';

  test('déplacer une zone de zones : la bonne, dans l\'écran', () {
    final t = moveInputZone(form, 'a', 2, 5, zone: 1);
    expect(
      t,
      contains('{nom: texte, L: 10, C: 8, cols: 10, ligs: 3, max: 30}'),
    );
    expect(t, contains('{nom: pseudo, L: 5, C: 10, cols: 6}'));
    // Une zone de plusieurs lignes tient entre les lignes 1 et 24.
    final far = moveInputZone(form, 'a', 100, 100, zone: 1);
    expect(far, contains('L: 22, C: 31, cols: 10, ligs: 3'));
    final near = moveInputZone(form, 'a', -100, -100, zone: 1);
    expect(near, contains('L: 1, C: 1, cols: 10, ligs: 3'));
    // Une zone d'une ligne peut aller sur la ligne d'état.
    expect(
      moveInputZone(form, 'a', -100, 0, zone: 0),
      contains('{nom: pseudo, L: 0, C: 10, cols: 6}'),
    );
    expect(
      () => moveInputZone(form, 'a', 1, 1, zone: 2),
      throwsA(isA<EditException>()),
    );
  });

  test('redimensionner une zone de zones : colonnes et lignes, max ramené', () {
    final t = resizeInputZone(form, 'a', 2, 4, zone: 1);
    expect(t, contains('{nom: texte, L: 8, C: 3, cols: 14, ligs: 5, max: 30}'));
    final small = resizeInputZone(form, 'a', -1, -5, zone: 1);
    // 5 colonnes sur 2 lignes : 10 cases, max 30 est ramené à 10.
    expect(small, contains('cols: 5, ligs: 2, max: 10}'));
    // Une zone d'une ligne gagne une clé `ligs` quand on l'agrandit.
    final taller = resizeInputZone(form, 'a', 2, 0, zone: 0);
    expect(taller, contains('{nom: pseudo, L: 5, C: 10, cols: 6, ligs: 3}'));
    // Elle ne s'écrit pas si elle reste d'une ligne.
    final same = resizeInputZone(form, 'a', 0, 2, zone: 0);
    expect(same, contains('{nom: pseudo, L: 5, C: 10, cols: 8}'));
    expect(
      resizeInputZone(form, 'a', 100, 100, zone: 1),
      contains('cols: 38, ligs: 17'),
    );
    // Moins de colonnes mais plus de lignes : chaque écriture reste valide.
    final reshaped = resizeInputZone(form, 'a', 6, -5, zone: 1);
    expect(reshaped, contains('cols: 5, ligs: 9, max: 30}'));
    // Plus grand : `max` reste ce qu'il était.
    expect(
      resizeInputZone(form, 'a', 1, 1, zone: 1),
      contains('cols: 11, ligs: 4, max: 30}'),
    );
  });
}

/// Ajouter, retirer, ordonner et régler les zones de saisie d'une page.
void zoneEditTests() {
  String page(String entree) =>
      'debut: a\npages:\n  a:\n    ecran: [efface]\n$entree  b:\n    ecran: [efface]\n';
  const none = '';
  const field = '''
    entree:
      zonesaisie: {L: 24, C: 15, cols: 6, encre: rouge}
      validation: [envoi]
    action:
      saisies:
        - {touche: envoi, suivant: b}
''';
  const message = '''
    entree:
      zonemessage: {L: 3, ligs: 5, valeur: "x"}
      validation: [envoi]
    action:
      saisies:
        - {touche: envoi, suivant: b}
''';
  const zones = '''
    entree:
      zones:
        - {nom: zone1, L: 5, C: 10, cols: 6}
        - {nom: zone2, L: 8, C: 3, cols: 10, ligs: 3}
      validation: [envoi]
    action:
      saisies:
        - {touche: envoi, suivant: b}
''';

  test(
    'ajouter une zone à une page sans saisie : zone, validation et règle',
    () {
      final t = addInputZone(page(none), 'a', row: 5, col: 4, cols: 12);
      expect(
        t,
        contains(
          '    entree:\n      zones:\n        - {nom: zone1, L: 5, C: 4, cols: 12}',
        ),
      );
      expect(t, contains('      validation: [envoi]'));
      expect(t, contains('        - {touche: envoi, suivant: a}'));
      expect(inputZoneCount(t, 'a'), 1);
      // La règle mène où on le dit.
      expect(
        addInputZone(page(none), 'a', row: 1, col: 1, next: 'b'),
        contains('{touche: envoi, suivant: b}'),
      );
    },
  );

  test('ajouter une zone à une zonesaisie : elle devient la première', () {
    final t = addInputZone(page(field), 'a', row: 8, col: 3, cols: 20, ligs: 3);
    expect(
      t,
      contains(
        '      zones:\n'
        '        - {L: 24, C: 15, cols: 6, encre: rouge}\n'
        '        - {nom: zone2, L: 8, C: 3, cols: 20, ligs: 3}',
      ),
    );
    expect(t, isNot(contains('zonesaisie')));
    expect(inputZoneCount(t, 'a'), 2);
  });

  test('ajouter une zone à une zonemessage : toute la largeur, en liste', () {
    final t = addInputZone(page(message), 'a', row: 12, col: 5);
    expect(t, contains('- {L: 3, C: 1, cols: 40, ligs: 5, valeur: x}'));
    expect(t, contains('- {nom: zone2, L: 12, C: 5, cols: 10}'));
  });

  test('ajouter à une liste : à la fin, nom libre', () {
    final t = addInputZone(page(zones), 'a', row: 12, col: 1, cols: 4);
    expect(inputZoneCount(t, 'a'), 3);
    expect(t, contains('{nom: zone3, L: 12, C: 1, cols: 4}'));
    // Un nom déjà pris est évité.
    final taken = page(zones).replaceFirst('nom: zone2', 'nom: zone3');
    expect(
      addInputZone(taken, 'a', row: 12, col: 1),
      contains('{nom: zone4, L: 12'),
    );
  });

  test('une zone qui recouvre une autre ou une touche réservée : refusé', () {
    expect(
      () => addInputZone(page(zones), 'a', row: 5, col: 12, cols: 4),
      throwsA(isA<EditException>()),
    );
    final suite = field.replaceFirst('[envoi]', '[envoi, suite]');
    expect(
      () => addInputZone(page(suite), 'a', row: 8, col: 3),
      throwsA(isA<EditException>()),
    );
    expect(
      () => addInputZone(page(none), 'inconnue', row: 1, col: 1),
      throwsA(isA<EditException>()),
    );
  });

  test('retirer une zone : l\'autre reste, la dernière retire la saisie', () {
    final t = removeInputZone(page(zones), 'a', 0);
    expect(t, contains('{nom: zone2, L: 8, C: 3, cols: 10, ligs: 3}'));
    expect(t, isNot(contains('zone1')));
    expect(inputZoneCount(t, 'a'), 1);
    final empty = removeInputZone(t, 'a', 0);
    expect(empty, isNot(contains('entree')));
    expect(empty, isNot(contains('action')));
    expect(inputZoneCount(empty, 'a'), 0);
    // Une zonesaisie seule : pareil.
    expect(removeInputZone(page(field), 'a', 0), isNot(contains('entree')));
    expect(
      () => removeInputZone(page(zones), 'a', 5),
      throwsA(isA<EditException>()),
    );
  });

  test('ordre des zones : on échange deux zones voisines', () {
    final t = moveInputZoneOrder(page(zones), 'a', 0, 1);
    expect(t.indexOf('nom: zone2'), lessThan(t.indexOf('nom: zone1')));
    expect(
      () => moveInputZoneOrder(page(zones), 'a', 0, -1),
      throwsA(isA<EditException>()),
    );
    expect(
      () => moveInputZoneOrder(page(field), 'a', 0, 1),
      throwsA(isA<EditException>()),
    );
  });

  test('régler une clé d\'une zone : écrire, retirer', () {
    var t = setInputZoneParam(page(zones), 'a', 1, 'max', 20);
    expect(t, contains('ligs: 3, max: 20}'));
    t = setInputZoneParam(t, 'a', 1, 'max', null);
    expect(t, isNot(contains('max')));
    t = setInputZoneParam(t, 'a', 0, 'encre', 'jaune');
    expect(t, contains('{nom: zone1, L: 5, C: 10, cols: 6, encre: jaune}'));
    // Une clé invalide pour le serveur : refusé.
    expect(
      () => setInputZoneParam(page(zones), 'a', 1, 'max', 99),
      throwsA(isA<EditException>()),
    );
    // La zonesaisie se règle comme une zone.
    expect(
      setInputZoneParam(page(field), 'a', 0, 'casse', 'majuscules'),
      contains('casse: majuscules'),
    );
  });
}
