import 'dart:typed_data';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';

/// Un fichier déposé sur la fenêtre : son nom, son contenu (lu à la demande), et
/// s'il s'agit d'un dossier.
class DroppedFile {
  const DroppedFile(this.name, this.read, {this.isDirectory = false});

  final String name;
  final Future<Uint8List> Function() read;
  final bool isDirectory;
}

/// Reçoit les fichiers déposés sur la fenêtre (le bureau seulement : [enabled]
/// est faux ailleurs) et dit à la personne ce qui se passera pendant qu'elle les
/// tient au-dessus.
class AssetDropZone extends StatefulWidget {
  const AssetDropZone({
    super.key,
    required this.enabled,
    required this.onFiles,
    required this.child,
    this.hint = 'Déposez les fichiers pour les ajouter aux assets du service',
  });

  final bool enabled;
  final void Function(List<DroppedFile> files) onFiles;
  final Widget child;
  final String hint;

  @override
  State<AssetDropZone> createState() => _AssetDropZoneState();
}

class _AssetDropZoneState extends State<AssetDropZone> {
  bool _over = false;

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    final scheme = Theme.of(context).colorScheme;
    return DropTarget(
      onDragEntered: (_) => setState(() => _over = true),
      onDragExited: (_) => setState(() => _over = false),
      onDragDone: (details) {
        setState(() => _over = false);
        widget.onFiles([
          for (final item in details.files)
            DroppedFile(
              item.name,
              item.readAsBytes,
              isDirectory: item is DropItemDirectory,
            ),
        ]);
      },
      child: Stack(
        children: [
          Positioned.fill(child: widget.child),
          if (_over)
            Positioned.fill(
              child: IgnorePointer(
                child: Container(
                  key: const Key('drop-hint'),
                  color: scheme.primary.withValues(alpha: 0.12),
                  alignment: Alignment.center,
                  child: Card(
                    color: scheme.primaryContainer,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        widget.hint,
                        style: TextStyle(color: scheme.onPrimaryContainer),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
