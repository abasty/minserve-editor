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
  });

  /// Les cases de l'élément sous le pointeur, ou vide.
  final List<(int, int)> hovered;

  /// Les cases de l'élément choisi, ou vide.
  final List<(int, int)> selected;
  final Color hoverColor;
  final Color selectedColor;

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
  }

  @override
  bool shouldRepaint(ScreenHighlightPainter old) =>
      old.hovered != hovered ||
      old.selected != selected ||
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

  @override
  State<ScreenPick> createState() => _ScreenPickState();
}

class _ScreenPickState extends State<ScreenPick> {
  /// L'élément sous le pointeur (numéro dans l'écran montré, sans le décalage).
  int? _hover;

  /// La case visée en mode « placer ».
  (int, int)? _target;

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
      cursor: widget.placing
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
      child: GestureDetector(
        key: const Key('screen-pick'),
        behavior: HitTestBehavior.opaque,
        onTapUp: (d) {
          if (widget.placing) {
            final size = context.size;
            if (size == null || size.isEmpty) return;
            final (row, col) = cellAt(d.localPosition, size);
            widget.onPlace?.call(row, col);
            return;
          }
          final item = _itemAt(d.localPosition);
          if (item != null) widget.onPick?.call(item + widget.itemOffset);
        },
        child: CustomPaint(
          key: const Key('screen-highlight'),
          foregroundPainter: ScreenHighlightPainter(
            hovered: widget.placing
                ? [?_target]
                : (_hover == null ? const [] : widget.origins.cellsOf(_hover!)),
            selected: local == null ? const [] : widget.origins.cellsOf(local),
            hoverColor: widget.placing ? Colors.green.shade600 : scheme.primary,
            selectedColor: Colors.amber.shade700,
          ),
          child: widget.child,
        ),
      ),
    );
  }
}
