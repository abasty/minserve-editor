import 'package:flutter/widgets.dart';

/// La hauteur à l'écran du haut de [context], ou `null` s'il n'est pas affiché.
double? _top(BuildContext? context) {
  if (context == null || !context.mounted) return null;
  final box = context.findRenderObject();
  if (box is! RenderBox || !box.attached || !box.hasSize) return null;
  return box.localToGlobal(Offset.zero).dy;
}

/// Après avoir déplacé une ligne d'une liste (monter, descendre), fait défiler la
/// liste pour que la ligne reste à la même hauteur à l'écran : le pointeur de la
/// souris, resté sur sa flèche, est toujours sur la bonne ligne, et on peut
/// cliquer plusieurs fois de suite.
///
/// [row] est la ligne avant le déplacement ; [rowAfter] la rend après (une fois la
/// liste reconstruite). Le défilement est limité aux bornes de la liste : en haut
/// ou en bas de celle-ci, la ligne ne peut pas toujours rester en place.
void keepRowInPlace(BuildContext? row, BuildContext? Function() rowAfter) {
  final before = _top(row);
  if (before == null) return;
  // La liste est reconstruite à la prochaine image ; une deuxième passe rattrape
  // une mise en page qui se termine à la suivante (sans effet si tout est en place).
  void adjust(int pass) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final after = rowAfter();
      final now = _top(after);
      if (after != null && after.mounted && now != null) {
        final position = Scrollable.maybeOf(after)?.position;
        if (position != null && position.hasPixels) {
          final target = (position.pixels + (now - before)).clamp(
            position.minScrollExtent,
            position.maxScrollExtent,
          );
          if ((target - position.pixels).abs() > 0.5) position.jumpTo(target);
        }
      }
      if (pass == 0) adjust(1);
    });
  }

  adjust(0);
}
