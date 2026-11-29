import 'dart:typed_data';

import 'package:minserve_core/minserve_core.dart';
import 'package:minterm_view/minterm_view.dart';

import '../assets.dart';
import 'page_preview.dart';

/// Pour chaque case de l'écran Minitel d'une page, l'élément de la liste `ecran`
/// (son numéro, à partir de 0, dans le texte du service) qui l'a écrite en
/// dernier, ou `null` si la case n'a pas été touchée par la page (vide, ou
/// écrite par l'écran d'initialisation du service).
///
/// C'est ce qui permet, sur l'aperçu, de retrouver quelle ligne du service a
/// produit ce qu'on montre du doigt. Un appel de macro, un `fois` ou un `si` est
/// un seul élément : toutes les cases qu'il écrit portent son numéro. Un
/// caractère en double hauteur, que le terminal dessine sur deux lignes, a ses deux
/// cases (celle du haut et celle du bas) : le terminal les change toutes les deux.
class CellOrigins {
  CellOrigins._(this._origin, [this._footprint]);

  final List<(int, int)>? Function(int item)? _footprint;
  final _footprints = <int, List<(int, int)>?>{};

  /// Les cases que l'élément [item] dessine, vues à part : l'élément seul sur un
  /// écran effacé, et les cases qui s'y distinguent d'une case vide (un caractère,
  /// ou une couleur de fond). Ce que l'élément a changé sur la page (voir [cellsOf])
  /// peut déborder de ce cadre — des attributs sans effet visible, surtout par-dessus
  /// un autre élément — ou être masqué par un élément suivant.
  ///
  /// `null` quand l'élément ne dessine rien de visible, ne se rend pas seul : il écrit où est le curseur (sans
  /// `position` avant) ou contient un `si`. Il faut alors se contenter de [cellsOf].
  List<(int, int)>? footprintOf(int item) =>
      _footprints.putIfAbsent(item, () => _footprint?.call(item));

  /// `[ligne][colonne]` : lignes 0 à 24, colonnes 1 à 40 (la colonne 0 est celle
  /// des drapeaux du terminal).
  final List<List<int?>> _origin;

  /// L'élément qui a écrit la case ([row], [col]), ou `null`.
  int? at(int row, int col) {
    if (row < 0 || row >= _origin.length) return null;
    final line = _origin[row];
    if (col < 0 || col >= line.length) return null;
    return line[col];
  }

  Map<(int, int), int>? _visible;

  /// L'élément qu'on voit à la case ([row], [col]) : le dernier dont l'empreinte
  /// ([footprintOf], sinon [cellsOf]) la couvre, ou `null`. C'est ce qu'il faut
  /// pour désigner un élément du doigt : ce qui est dessous (un `fond` recouvert par
  /// un cadre) reste désignable là où il se voit, et ce qui n'a changé qu'un attribut
  /// sans effet visible n'est pas désigné.
  int? pickAt(int row, int col) {
    final map = _visible ??= () {
      final m = <(int, int), int>{};
      for (final item in items) {
        for (final cell in footprintOf(item) ?? cellsOf(item)) {
          m[cell] = item;
        }
      }
      return m;
    }();
    return map[(row, col)];
  }

  /// Les cases écrites en dernier par l'élément [item], `(ligne, colonne)`.
  List<(int, int)> cellsOf(int item) => [
    for (var r = 0; r < _origin.length; r++)
      for (var c = 0; c < _origin[r].length; c++)
        if (_origin[r][c] == item) (r, c),
  ];

  /// La case où commence ce que l'élément [item] écrit : la colonne la plus à
  /// gauche et, dans celle-ci, la ligne la plus basse (un caractère en double
  /// hauteur occupe deux lignes, et c'est celle du bas que la `position` donne).
  /// `null` si l'élément n'a écrit aucune case.
  (int, int)? anchorOf(int item) {
    final cells = cellsOf(item);
    if (cells.isEmpty) return null;
    final col = cells.map((e) => e.$2).reduce((a, b) => a < b ? a : b);
    final row = cells
        .where((e) => e.$2 == col)
        .map((e) => e.$1)
        .reduce((a, b) => a > b ? a : b);
    return (row, col);
  }

  /// Les éléments qui ont écrit au moins une case, en ordre croissant.
  List<int> get items => ({
    for (final line in _origin)
      for (final o in line) ?o,
  }.toList()..sort());
}

/// Les cases, avec leur contenu et leurs attributs, pour voir ce qui change.
Int32List _snapshot(TMinitel t) {
  final rows = t.screen.length;
  final cols = t.screen.first.length;
  final out = Int32List(rows * cols * 3);
  var k = 0;
  for (var r = 0; r < rows; r++) {
    for (var c = 0; c < cols; c++) {
      final cell = t.screen[r][c];
      // Le bit « à redessiner » du terminal n'est pas du contenu.
      out[k++] = cell.code & 0x7F;
      out[k++] = cell.gAttr;
      out[k++] = cell.lAttr;
    }
  }
  return out;
}

/// Calcule [CellOrigins] pour [page] : l'écran d'initialisation du service, puis
/// les instructions de la page une par une dans un terminal, en notant après
/// chacune les cases dont le contenu ou les attributs ont changé.
///
/// Les arguments sont ceux de [renderPreview] : le même texte donne le même écran.
CellOrigins cellOrigins(
  Service service,
  ServicePage page, {
  Map<String, String> variables = const {},
  DateTime? now,
  AssetSource? source,
}) {
  final time = now ?? DateTime.now();
  final assets = previewAssets(source, <String>[], <String, String>{});
  final minitel = TMinitel();
  final init = VideotexWriter();
  renderScreen(
    service.initScreen,
    init,
    assets: assets,
    now: time,
    variables: variables,
    init: service.initScreen,
  );
  minitel.emulate(init.takeBytes());

  final rows = minitel.screen.length;
  final cols = minitel.screen.first.length;
  final origin = List.generate(rows, (_) => List<int?>.filled(cols, null));
  final w = VideotexWriter();
  var before = _snapshot(minitel);
  for (var k = 0; k < page.screen.length; k++) {
    renderScreen(
      [page.screen[k]],
      w,
      assets: assets,
      now: time,
      variables: variables,
      init: service.initScreen,
    );
    minitel.emulate(w.takeBytes());
    final after = _snapshot(minitel);
    final item = k < page.screenOrigins.length ? page.screenOrigins[k] : k;
    for (var r = 0; r < rows; r++) {
      for (var c = 1; c < cols - 1; c++) {
        final i = (r * cols + c) * 3;
        if (after[i] != before[i] ||
            after[i + 1] != before[i + 1] ||
            after[i + 2] != before[i + 2]) {
          origin[r][c] = item;
        }
      }
    }
    before = after;
  }
  List<(int, int)>? footprint(int item) {
    final list = [
      for (var k = 0; k < page.screen.length; k++)
        if ((k < page.screenOrigins.length ? page.screenOrigins[k] : k) == item)
          page.screen[k],
    ];
    if (!_selfPositioned(list)) return null;
    final alone = TMinitel();
    final blank = _looks(alone);
    final w = VideotexWriter();
    renderScreen(
      list,
      w,
      assets: assets,
      now: time,
      variables: variables,
      init: service.initScreen,
    );
    alone.emulate(w.takeBytes());
    final seen = _looks(alone);
    final cells = [
      for (var r = 0; r < rows; r++)
        for (var c = 1; c < cols - 1; c++)
          if (seen[r * cols + c] != blank[r * cols + c]) (r, c),
    ];
    // Rien de visible : on n'a rien à montrer de mieux que ce qu'il a changé.
    return cells.isEmpty ? null : cells;
  }

  return CellOrigins._(origin, footprint);
}

/// Ce qu'on voit de chaque case : sa couleur de fond et, si elle n'est pas
/// vide, son caractère, sa couleur et son jeu. Deux cases qui ont le même aspect
/// ont la même valeur, quels que soient leurs attributs sans effet visible.
List<int> _looks(TMinitel t) {
  final out = <int>[];
  for (final row in t.screen) {
    for (final cell in row) {
      final inverse = (cell.lAttr & kAttrInverse) != 0;
      final fg = cell.lAttr & kColorMask, bg = cell.gAttr & kColorMask;
      final back = inverse ? fg : bg, front = inverse ? bg : fg;
      final code = cell.code & 0x7F;
      out.add(
        code == 0x20 || code == 0
            ? back
            : 0x100 |
                  back |
                  front << 3 |
                  code << 6 |
                  ((cell.gAttr & kCharsetMask) >> 4) << 13,
      );
    }
  }
  return out;
}

/// Une suite d'instructions qui se rend seule : sa première écriture est
/// précédée d'une `position` (ou est un rectangle ou un texte à place donnée), et
/// elle ne contient pas de condition.
bool _selfPositioned(List<ScreenInstruction> list) {
  if (list.isEmpty) return false;
  var placed = false;
  for (final i in list) {
    if (i is Conditional) return false;
    if (i is SetPosition) {
      placed = true;
    } else if (i is FillRectangle || i is ShowText) {
      placed = true;
    } else if (!placed &&
        (i is Write ||
            i is RepeatChar ||
            i is ShowDate ||
            i is ShowTime ||
            i is ShowFile)) {
      return false;
    }
  }
  return placed;
}
