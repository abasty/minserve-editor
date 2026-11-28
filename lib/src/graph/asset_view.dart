import 'package:flutter/material.dart';
import 'package:minterm_view/minterm_view.dart';

import '../assets.dart';

/// L'écran Videotex du fichier [path] des assets, avec sa taille et un bouton
/// couleur / niveaux de gris ; ou la raison pour laquelle on ne peut pas le lire.
class AssetView extends StatelessWidget {
  const AssetView({
    super.key,
    required this.source,
    required this.path,
    required this.color,
    required this.onColorChanged,
    this.fill = false,
  });

  final AssetSource source;
  final String path;
  final bool color;
  final ValueChanged<bool> onColorChanged;

  /// Remplit la place disponible : l'écran en entier, centré, quelle que soit la
  /// taille de la fenêtre (comme l'aperçu d'une page). Sinon il prend la largeur
  /// qu'on lui donne.
  final bool fill;

  @override
  Widget build(BuildContext context) {
    final TMinitel minitel;
    final int size;
    try {
      final bytes = source.read(path);
      size = bytes.length;
      minitel = TMinitel()..emulate(bytes);
    } on AssetException catch (e) {
      return Text(
        e.message,
        key: const Key('asset-error'),
        style: TextStyle(color: Theme.of(context).colorScheme.error),
      );
    }
    final screen = MinitelView(
      minitel: minitel,
      colors: color ? MinColors : MinGrey,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (fill)
          Expanded(
            child: Container(
              key: const Key('asset-preview'),
              width: double.infinity,
              color: Colors.black,
              alignment: Alignment.center,
              child: screen,
            ),
          )
        else
          Container(
            key: const Key('asset-preview'),
            color: Colors.black,
            child: screen,
          ),
        Row(
          children: [
            Expanded(child: Text('$size octets')),
            IconButton(
              key: const Key('asset-colors'),
              tooltip: color
                  ? 'Couleur (passer en niveaux de gris)'
                  : 'Niveaux de gris (passer en couleur)',
              isSelected: color,
              icon: const Icon(Icons.palette_outlined),
              selectedIcon: const Icon(Icons.palette),
              onPressed: () => onColorChanged(!color),
            ),
          ],
        ),
      ],
    );
  }
}
