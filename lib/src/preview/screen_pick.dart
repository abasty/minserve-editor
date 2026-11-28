import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'cell_origins.dart';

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
  }

  @override
  bool shouldRepaint(ScreenHighlightPainter old) =>
      old.hovered != hovered ||
      old.selected != selected ||
      old.ghost != ghost ||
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
    this.placing = false,
    this.onPlace,
    this.drawing = false,
    this.onDraw,
    this.canMove,
    this.onMove,
  });

  final CellOrigins origins;
  final Widget child;

  /// L'élément choisi (numéro dans la liste `ecran` de la page), ou `null`.
  final int? selected;
  final int itemOffset;
  final ValueChanged<int>? onPick;

  /// Vrai pour placer l'élément choisi : le pointeur montre la case visée (en
  /// vert) et toucher l'écran appelle [onPlace] avec `(ligne, colonne)` au lieu
  /// de choisir un élément.
  final bool placing;
  final void Function(int row, int col)? onPlace;

  /// Vrai pour dessiner un rectangle : glisser d'une case à l'autre (le
  /// rectangle apparaît en vert) appelle [onDraw] avec les deux coins, ligne et
  /// colonne chacun.
  final bool drawing;
  final void Function(int row1, int col1, int row2, int col2)? onDraw;

  /// Glisser un élément le déplace : [canMove] dit si l'élément (numéro, avec le
  /// décalage) se déplace, [onMove] reçoit l'écart `(lignes, colonnes)` à la
  /// fin du glisser, et la case où commence ce que l'élément écrit.
  final bool Function(int item)? canMove;
  final void Function(int item, int dRow, int dCol, (int, int)? anchor)? onMove;

  @override
  State<ScreenPick> createState() => _ScreenPickState();
}

class _ScreenPickState extends State<ScreenPick> {
  /// L'élément sous le pointeur (numéro dans l'écran montré, sans le décalage).
  int? _hover;

  /// La case visée en mode « placer ».
  (int, int)? _target;

  /// Un glisser en cours : sa case de départ et la case actuelle, et l'élément
  /// qu'on déplace (`null` pour dessiner un rectangle).
  (int, int)? _from;
  (int, int)? _to;
  int? _moving;

  /// Le doigt (ou le bouton) est enfoncé, sans avoir encore quitté sa case : ce
  /// sera un clic, ou le début d'un glisser.
  bool _down = false;

  void _endDrag() {
    _from = null;
    _to = null;
    _moving = null;
    _down = false;
  }

  (int, int)? _cell(Offset position) {
    final size = context.size;
    return size == null || size.isEmpty ? null : cellAt(position, size);
  }

  void _pressed(PointerDownEvent e) {
    if ((e.buttons & kSecondaryButton) != 0) return;
    final cell = _cell(e.localPosition);
    if (cell == null) return;
    _down = true;
    _from = cell;
    _to = cell;
    _moving = null;
    if (!widget.drawing && !widget.placing) {
      final item = widget.origins.at(cell.$1, cell.$2);
      if (item != null &&
          widget.canMove?.call(item + widget.itemOffset) == true) {
        _moving = item;
      }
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
    final wasDown = _down;
    setState(_endDrag);
    if (!wasDown || from == null || to == null) return;
    final dRow = to.$1 - from.$1, dCol = to.$2 - from.$2;
    final dragged = dRow != 0 || dCol != 0;
    if (dragged) {
      if (moving != null) {
        // Prendre un élément le choisit, puis il se déplace.
        widget.onPick?.call(moving + widget.itemOffset);
        widget.onMove?.call(
          moving + widget.itemOffset,
          dRow,
          dCol,
          widget.origins.anchorOf(moving),
        );
      } else if (widget.drawing) {
        widget.onDraw?.call(from.$1, from.$2, to.$1, to.$2);
      }
      return;
    }
    // Un clic.
    if (widget.drawing) return;
    if (widget.placing) {
      widget.onPlace?.call(to.$1, to.$2);
      return;
    }
    final item = widget.origins.at(to.$1, to.$2);
    if (item != null) widget.onPick?.call(item + widget.itemOffset);
  }

  /// Les cases du glisser en cours : le rectangle dessiné, ou l'élément déplacé.
  List<(int, int)> get _ghost {
    final from = _from, to = _to;
    if (!_down || from == null || to == null) return const [];
    // Sur la case de départ, ce n'est pas encore un glisser (sauf un rectangle).
    if (from == to && _moving != null) return const [];
    final moving = _moving;
    if (moving != null) {
      final dRow = to.$1 - from.$1, dCol = to.$2 - from.$2;
      return [
        for (final (r, c) in widget.origins.cellsOf(moving))
          if (r + dRow >= 0 && r + dRow < 25 && c + dCol >= 1 && c + dCol <= 40)
            (r + dRow, c + dCol),
      ];
    }
    final r1 = from.$1 < to.$1 ? from.$1 : to.$1;
    final r2 = from.$1 < to.$1 ? to.$1 : from.$1;
    final c1 = from.$2 < to.$2 ? from.$2 : to.$2;
    final c2 = from.$2 < to.$2 ? to.$2 : from.$2;
    return [
      for (var r = r1; r <= r2; r++)
        for (var c = c1; c <= c2; c++) (r, c),
    ];
  }

  int? _itemAt(Offset position) {
    final size = context.size;
    if (size == null || size.isEmpty) return null;
    final (row, col) = cellAt(position, size);
    return widget.origins.at(row, col);
  }

  void _moved(Offset position) {
    if (widget.placing) {
      final size = context.size;
      if (size == null || size.isEmpty) return;
      final cell = cellAt(position, size);
      if (cell != _target) setState(() => _target = cell);
      return;
    }
    final item = _itemAt(position);
    if (item != _hover) setState(() => _hover = item);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final selected = widget.selected;
    final local = selected == null ? null : selected - widget.itemOffset;
    return MouseRegion(
      cursor: widget.placing || widget.drawing
          ? SystemMouseCursors.precise
          : (_hover == null ? MouseCursor.defer : SystemMouseCursors.click),
      onHover: (e) => _moved(e.localPosition),
      onExit: (_) {
        if (_hover != null || _target != null) {
          setState(() {
            _hover = null;
            _target = null;
          });
        }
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
            hovered: widget.placing
                ? [?_target]
                : (_hover == null ? const [] : widget.origins.cellsOf(_hover!)),
            selected: local == null ? const [] : widget.origins.cellsOf(local),
            ghost: _ghost,
            ghostColor: Colors.green.shade600,
            hoverColor: widget.placing ? Colors.green.shade600 : scheme.primary,
            selectedColor: Colors.amber.shade700,
          ),
          child: widget.child,
        ),
      ),
    );
  }
}
