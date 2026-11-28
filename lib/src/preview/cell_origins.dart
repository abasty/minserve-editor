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
  CellOrigins._(this._origin);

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
  return CellOrigins._(origin);
}
