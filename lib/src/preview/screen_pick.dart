import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../graph/service_edit.dart' show SizeAxes;
import 'cell_origins.dart';

/// Le « numéro d'élément » de la première zone de saisie de la page (la suivante
/// est `kZoneItem - 1`...) : une zone se choisit, se déplace et se redimensionne
/// comme une instruction de l'écran.
const kZoneItem = -1000;

/// Le numéro d'élément de la zone de saisie [index].
int zoneItem(int index) => kZoneItem - index;

/// Vrai si [item] est une zone de saisie, et non une instruction de l'écran.
bool isZoneItem(int item) => item <= kZoneItem;

/// Le numéro (à partir de 0) de la zone de saisie [item].
int zoneIndex(int item) => kZoneItem - item;

/// La zone de saisie sur l'écran : ses cases, et si elle peut aller de côté
/// (une zone de message fait toute la largeur : seulement vers le haut et le bas).
typedef ScreenZone = ({
  int top,
  int left,
  int bottom,
  int right,
  bool sideways,
  SizeAxes axes,
});

/// Colonnes et lignes de l'écran Minitel (la ligne 0 est celle du haut).
const _columns = 40;
const _rows = 25;

/// La case de l'écran touchée en ([dx], [dy]) dans un écran de taille [size] :
/// `(ligne, colonne)`, la colonne de 1 à 40 et la ligne de 0 à 24.
(int, int) cellAt(Offset position, Size size) {
  final col = (position.dx / (size.width / _columns)).floor() + 1;
  final row = (position.dy / (size.height / _rows)).floor();
  return (row.clamp(0, _rows - 1), col.clamp(1, _columns));
}

/// Les cases d'un élément, avec leur rectangle dans un écran de taille [size].
List<Rect> cellRects(List<(int, int)> cells, Size size) {
  final w = size.width / _columns;
  final h = size.height / _rows;
  return [for (final (r, c) in cells) Rect.fromLTWH((c - 1) * w, r * h, w, h)];
}

/// Peint par-dessus l'écran les cases de l'élément survolé et de l'élément
/// choisi.
class ScreenHighlightPainter extends CustomPainter {
  const ScreenHighlightPainter({
    required this.hovered,
    required this.selected,
    required this.hoverColor,
    required this.selectedColor,
    this.ghost = const [],
    this.ghostColor = Colors.green,
    this.handle,
  });

  /// Les cases de l'élément sous le pointeur, ou vide.
  final List<(int, int)> hovered;

  /// Les cases de l'élément choisi, ou vide.
  final List<(int, int)> selected;
  final Color hoverColor;
  final Color selectedColor;

  /// Les cases d'un glisser en cours : un rectangle qu'on dessine, ou un élément
  /// qu'on déplace.
  final List<(int, int)> ghost;
  final Color ghostColor;

  /// La case de la poignée de redimensionnement (coin en bas à droite de
  /// l'élément choisi), ou `null`.
  final (int, int)? handle;

  void _paint(Canvas canvas, Size size, List<(int, int)> cells, Color color) {
    if (cells.isEmpty) return;
    final fill = Paint()..color = color.withValues(alpha: 0.28);
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    final rects = cellRects(cells, size);
    for (final r in rects) {
      canvas.drawRect(r, fill);
    }
    // Un contour autour de l'ensemble.
    var box = rects.first;
    for (final r in rects.skip(1)) {
      box = box.expandToInclude(r);
    }
    canvas.drawRect(box.deflate(0.75), line);
  }

  @override
  void paint(Canvas canvas, Size size) {
    _paint(canvas, size, selected, selectedColor);
    _paint(canvas, size, hovered, hoverColor);
    _paint(canvas, size, ghost, ghostColor);
    final h = handle;
    if (h != null) {
      final cell = cellRects([h], size).first;
      final side = (cell.shortestSide * 0.55).clamp(5.0, 10.0);
      final box = Rect.fromLTWH(
        cell.right - side - 0.5,
        cell.bottom - side - 0.5,
        side,
        side,
      );
      canvas.drawRect(box, Paint()..color = selectedColor);
      canvas.drawRect(
        box,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1,
      );
    }
  }

  @override
  bool shouldRepaint(ScreenHighlightPainter old) =>
      old.hovered != hovered ||
      old.selected != selected ||
      old.ghost != ghost ||
      old.handle != handle ||
      old.hoverColor != hoverColor ||
      old.selectedColor != selectedColor;
}

/// Rend un écran Minitel ([child]) sensible au pointeur : l'élément du service
/// qui a écrit la case survolée est coloré, et le toucher le choisit
/// ([onPick]). L'élément [selected] reste coloré.
///
/// Les numéros d'éléments sont ceux de [origins] plus [itemOffset] (quand l'écran
/// ne montre qu'un morceau de la page).
class ScreenPick extends StatefulWidget {
  const ScreenPick({
    super.key,
    required this.origins,
    required this.child,
    this.selected,
    this.itemOffset = 0,
    this.onPick,
    this.onPickNone,
    this.canMove,
    this.onMove,
    this.resizeAxes,
    this.onResize,
    this.adding = false,
    this.addZone = false,
    this.onAdd,
    this.onDelete,
    this.zones = const [],
  });

  final CellOrigins origins;
  final Widget child;

  /// L'élément choisi (numéro dans la liste `ecran` de la page), ou `null`.
  final int? selected;
  final int itemOffset;
  final ValueChanged<int>? onPick;

  /// Toucher une case où rien ne se voit : plus rien n'est choisi.
  final VoidCallback? onPickNone;

  /// Glisser un élément le déplace : [canMove] dit si l'élément (numéro, avec le
  /// décalage) se déplace, [onMove] reçoit l'écart `(lignes, colonnes)` à la
  /// fin du glisser, et la case où commence ce que l'élément écrit.
  final bool Function(int item)? canMove;
  final void Function(int item, int dRow, int dCol, (int, int)? anchor)? onMove;

  /// L'élément choisi a une poignée en bas à droite s'il a une taille à régler :
  /// [resizeAxes] dit quels côtés (lignes, colonnes) se règlent, ou `null` ;
  /// glisser la poignée appelle [onResize] avec le nombre de lignes et de colonnes
  /// ajoutées (ou retirées si négatif).
  final SizeAxes? Function(int item)? resizeAxes;
  final void Function(int item, int dLigs, int dCols)? onResize;

  /// Vrai pour désigner une place sur l'écran, pour une instruction à ajouter :
  /// le pointeur montre la case visée (en vert), et [onAdd] reçoit, au relâché,
  /// la case de départ et celle d'arrivée `(ligne, colonne)` chacune. Avec
  /// [addZone], glisser montre le rectangle désigné ; sinon c'est une seule case.
  final bool adding;
  final bool addZone;
  final void Function(int row1, int col1, int row2, int col2)? onAdd;

  /// Suppr (ou Retour arrière) sur l'écran, quand un élément est choisi.
  final VoidCallback? onDelete;

  /// Les zones de saisie visibles de la page : on les désigne comme des éléments,
  /// sous les numéros [zoneItem], et elles recouvrent ce qui est dessous.
  final List<ScreenZone> zones;

  @override
  State<ScreenPick> createState() => _ScreenPickState();
}

class _ScreenPickState extends State<ScreenPick> {
  /// Le focus du clavier : pris en touchant l'écran, pour que Suppr agisse sur
  /// l'élément choisi sans gêner la saisie ailleurs.
  final _focus = FocusNode(debugLabel: 'écran de l\'aperçu');

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  /// L'élément sous le pointeur (numéro dans l'écran montré, sans le décalage).
  int? _hover;

  /// La case visée quand on désigne une place ([adding]).
  (int, int)? _target;

  /// Un glisser en cours : sa case de départ et la case actuelle, et l'élément
  /// qu'on déplace (`null` si c'est la poignée qu'on tire).
  (int, int)? _from;
  (int, int)? _to;
  int? _moving;
  bool _resizing = false;

  /// Le pointeur survole la poignée.
  bool _overHandle = false;

  /// Le doigt (ou le bouton) est enfoncé, sans avoir encore quitté sa case : ce
  /// sera un clic, ou le début d'un glisser.
  bool _down = false;

  void _endDrag() {
    _from = null;
    _to = null;
    _moving = null;
    _resizing = false;
    _down = false;
  }

  (int, int)? _cell(Offset position) {
    final size = context.size;
    return size == null || size.isEmpty ? null : cellAt(position, size);
  }

  /// Le numéro d'un élément de l'écran montré, avec ou sans le décalage ; la zone
  /// de saisie garde le sien.
  int _abs(int local) => isZoneItem(local) ? local : local + widget.itemOffset;
  int _local(int abs) => isZoneItem(abs) ? abs : abs - widget.itemOffset;

  /// La zone de saisie [item] peut-elle aller de côté ?
  bool _sideways(int item) {
    final i = zoneIndex(item);
    return i < widget.zones.length ? widget.zones[i].sideways : true;
  }

  /// L'élément (de l'écran montré, ou la zone de saisie) vu à la case.
  int? _pick(int row, int col) {
    for (var i = 0; i < widget.zones.length; i++) {
      final z = widget.zones[i];
      if (row >= z.top && row <= z.bottom && col >= z.left && col <= z.right) {
        return zoneItem(i);
      }
    }
    return widget.origins.pickAt(row, col);
  }

  /// Les cases de l'élément [local] (numéro dans l'écran montré) : ce qu'il
  /// dessine seul sur un écran effacé, sinon ce qu'il a changé sur la page.
  List<(int, int)> _cells(int local) {
    if (isZoneItem(local)) {
      final i = zoneIndex(local);
      if (i >= widget.zones.length) return const [];
      final z = widget.zones[i];
      return [
        for (var r = z.top; r <= z.bottom; r++)
          for (var c = z.left; c <= z.right; c++) (r, c),
      ];
    }
    return widget.origins.footprintOf(local) ?? widget.origins.cellsOf(local);
  }

  /// Les côtés réglables de l'élément choisi, ou `null`.
  SizeAxes? get _axes {
    final selected = widget.selected;
    if (selected == null || widget.adding) return null;
    return widget.resizeAxes?.call(selected);
  }

  /// La case de la poignée : le coin en bas à droite des cases de l'élément
  /// choisi.
  (int, int)? get _handle {
    final selected = widget.selected;
    if (selected == null || _axes == null) return null;
    final cells = _cells(_local(selected));
    if (cells.isEmpty) return null;
    return (
      cells.map((e) => e.$1).reduce((a, b) => a > b ? a : b),
      cells.map((e) => e.$2).reduce((a, b) => a > b ? a : b),
    );
  }

  /// [position] est-elle sur la poignée (le coin bas droit de sa case) ?
  bool _onHandle(Offset position) {
    final handle = _handle, size = context.size;
    if (handle == null || size == null || size.isEmpty) return false;
    final (row, col) = cellAt(position, size);
    if ((row, col) != handle) return false;
    final w = size.width / _columns, h = size.height / _rows;
    return position.dx - (col - 1) * w >= w * 0.35 &&
        position.dy - row * h >= h * 0.35;
  }

  void _pressed(PointerDownEvent e) {
    _focus.requestFocus();
    if ((e.buttons & kSecondaryButton) != 0) return;
    final cell = _cell(e.localPosition);
    if (cell == null) return;
    _down = true;
    _from = cell;
    _to = cell;
    _moving = null;
    if (widget.adding) return;
    if (_onHandle(e.localPosition)) {
      _resizing = true;
      return;
    }
    final item = _pick(cell.$1, cell.$2);
    if (item != null && widget.canMove?.call(_abs(item)) == true) {
      _moving = item;
    }
  }

  void _dragged(PointerMoveEvent e) {
    if (!_down) return;
    final cell = _cell(e.localPosition);
    if (cell == null || cell == _to) return;
    // Un glisser ne commence qu'en quittant la case de départ : sur une même
    // case, c'est un clic.
    setState(() => _to = cell);
  }

  void _released(PointerUpEvent e) {
    final from = _from, to = _to, moving = _moving;
    final resizing = _resizing, wasDown = _down;
    setState(_endDrag);
    if (!wasDown || from == null || to == null) return;
    if (widget.adding) {
      widget.onAdd?.call(
        from.$1,
        from.$2,
        widget.addZone ? to.$1 : from.$1,
        widget.addZone ? to.$2 : from.$2,
      );
      return;
    }
    final dRow = to.$1 - from.$1, dCol = to.$2 - from.$2;
    final dragged = dRow != 0 || dCol != 0;
    if (resizing) {
      final axes = _axes, selected = widget.selected;
      if (dragged && axes != null && selected != null) {
        widget.onResize?.call(
          selected,
          axes.ligs ? dRow : 0,
          axes.cols ? dCol : 0,
        );
      }
      return;
    }
    if (dragged) {
      if (moving != null) {
        // Prendre un élément le choisit, puis il se déplace.
        final sideways = !isZoneItem(moving) || _sideways(moving);
        widget.onPick?.call(_abs(moving));
        widget.onMove?.call(
          _abs(moving),
          dRow,
          sideways ? dCol : 0,
          isZoneItem(moving) ? null : widget.origins.anchorOf(moving),
        );
      }
      return;
    }
    // Un clic.
    final item = _pick(to.$1, to.$2);
    if (item != null) {
      widget.onPick?.call(_abs(item));
    } else {
      widget.onPickNone?.call();
    }
  }

  /// Les cases du glisser en cours : l'élément déplacé, ou l'élément choisi à sa
  /// nouvelle taille.
  List<(int, int)> get _ghost {
    final from = _from, to = _to;
    if (!_down || from == null || to == null) return const [];
    if (from == to && !widget.adding) return const [];
    final dRow = to.$1 - from.$1, dCol = to.$2 - from.$2;
    if (widget.adding) {
      if (!widget.addZone) return const [];
      return [
        for (
          var r = from.$1 < to.$1 ? from.$1 : to.$1;
          r <= (from.$1 < to.$1 ? to.$1 : from.$1);
          r++
        )
          for (
            var c = from.$2 < to.$2 ? from.$2 : to.$2;
            c <= (from.$2 < to.$2 ? to.$2 : from.$2);
            c++
          )
            (r, c),
      ];
    }
    if (_resizing) {
      final selected = widget.selected, axes = _axes;
      if (selected == null || axes == null) return const [];
      final cells = _cells(_local(selected));
      if (cells.isEmpty) return const [];
      final top = cells.map((e) => e.$1).reduce((a, b) => a < b ? a : b);
      final left = cells.map((e) => e.$2).reduce((a, b) => a < b ? a : b);
      final bottom =
          (cells.map((e) => e.$1).reduce((a, b) => a > b ? a : b) +
                  (axes.ligs ? dRow : 0))
              .clamp(top, _rows - 1);
      final right =
          (cells.map((e) => e.$2).reduce((a, b) => a > b ? a : b) +
                  (axes.cols ? dCol : 0))
              .clamp(left, _columns);
      return [
        for (var r = top; r <= bottom; r++)
          for (var c = left; c <= right; c++) (r, c),
      ];
    }
    final moving = _moving;
    if (moving == null) return const [];
    final dc = isZoneItem(moving) && !_sideways(moving) ? 0 : dCol;
    return [
      for (final (r, c) in _cells(moving))
        if (r + dRow >= 0 && r + dRow < 25 && c + dc >= 1 && c + dc <= 40)
          (r + dRow, c + dc),
    ];
  }

  int? _itemAt(Offset position) {
    final size = context.size;
    if (size == null || size.isEmpty) return null;
    final (row, col) = cellAt(position, size);
    return _pick(row, col);
  }

  void _moved(Offset position) {
    if (widget.adding) {
      final size = context.size;
      if (size == null || size.isEmpty) return;
      final cell = cellAt(position, size);
      if (cell != _target) setState(() => _target = cell);
      return;
    }
    final over = _onHandle(position);
    if (over != _overHandle) setState(() => _overHandle = over);
    final item = _itemAt(position);
    if (item != _hover) setState(() => _hover = item);
  }

  /// Le curseur sur la poignée : selon les côtés qu'elle règle.
  MouseCursor get _resizeCursor {
    final axes = _axes;
    if (axes == null || (axes.ligs && axes.cols)) {
      return SystemMouseCursors.resizeDownRight;
    }
    return axes.ligs
        ? SystemMouseCursors.resizeRow
        : SystemMouseCursors.resizeColumn;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final selected = widget.selected;
    final local = selected == null ? null : _local(selected);
    return MouseRegion(
      cursor: widget.adding
          ? SystemMouseCursors.precise
          : (_resizing || _overHandle
                ? _resizeCursor
                : (_hover == null
                      ? MouseCursor.defer
                      : SystemMouseCursors.click)),
      onHover: (e) => _moved(e.localPosition),
      onExit: (_) {
        if (_hover != null || _target != null || _overHandle) {
          setState(() {
            _hover = null;
            _target = null;
            _overHandle = false;
          });
        }
      },
      child: Focus(
        focusNode: _focus,
        onKeyEvent: (node, event) {
          if (event is KeyDownEvent &&
              widget.selected != null &&
              widget.onDelete != null &&
              (event.logicalKey == LogicalKeyboardKey.delete ||
                  event.logicalKey == LogicalKeyboardKey.backspace)) {
            widget.onDelete!();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: Listener(
          key: const Key('screen-pick'),
          behavior: HitTestBehavior.opaque,
          onPointerDown: _pressed,
          onPointerMove: _dragged,
          onPointerUp: _released,
          onPointerCancel: (_) => setState(_endDrag),
          child: CustomPaint(
            key: const Key('screen-highlight'),
            foregroundPainter: ScreenHighlightPainter(
              hovered: widget.adding
                  ? (_down ? const [] : [?_target])
                  : (_hover == null ? const [] : _cells(_hover!)),
              selected: local == null ? const [] : _cells(local),
              ghost: _ghost,
              handle: _handle,
              ghostColor: Colors.green.shade600,
              hoverColor: widget.adding
                  ? Colors.green.shade600
                  : scheme.primary,
              selectedColor: Colors.amber.shade700,
            ),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}
