import 'dart:typed_data';

import 'package:flutter/widgets.dart';

/// Un fichier du dossier `assets` qu'on ne peut pas lire (introuvable, hors du
/// dossier, trop gros...), avec la raison à montrer.
class AssetException implements Exception {
  const AssetException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Vrai si [path] est caché : un de ses éléments commence par un point (un
/// fichier temporaire, un dossier de contrôle de version...). Ces fichiers ne sont
/// pas montrés.
bool isHiddenAsset(String path) =>
    path.split('/').any((e) => e.startsWith('.'));

/// Le fichier qu'on veut ajouter existe déjà dans les assets.
class AssetExistsException extends AssetException {
  const AssetExistsException(super.message);
}

/// Pourquoi [name] ne peut pas être le nom d'un fichier ajouté aux assets, ou
/// `null`. Un fichier ajouté va à la racine du dossier : un nom, jamais un chemin.
String? assetNameError(String name) {
  if (name.trim().isEmpty) return 'le nom du fichier est vide';
  if (name == '.' ||
      name == '..' ||
      name.contains('/') ||
      name.contains('\\')) {
    return 'un nom de fichier est attendu, pas un chemin : $name';
  }
  if (name.startsWith('.')) return 'un fichier caché n\'est pas ajouté : $name';
  if (name.contains('\x00')) return 'nom de fichier invalide';
  return null;
}

/// Taille maximale d'un fichier de `assets` : la même que dans le serveur.
const maxAssetSize = 256 * 1024;

/// Les fichiers du dossier `assets` d'un service, pour les instructions
/// `affiche` de l'aperçu.
abstract interface class AssetSource {
  /// Où ils sont, pour le dire à la personne (un chemin de dossier).
  String get label;

  /// Le contenu de [path] (relatif au dossier, avec des `/`). Lève
  /// [AssetException] s'il ne peut pas être lu.
  Uint8List read(String path);

  /// Les chemins de tous les fichiers du dossier (sous-dossiers compris, avec
  /// des `/`), triés. Les fichiers et dossiers cachés (dont le nom commence par
  /// un point) ne sont pas listés.
  List<String> list();

  /// Ajoute le fichier [name] (à la racine du dossier). Lève
  /// [AssetExistsException] s'il existe déjà et que [overwrite] est faux, et
  /// [AssetException] si le nom ou la taille ne conviennent pas.
  void write(String name, Uint8List bytes, {bool overwrite = false});

  /// Supprime le fichier [path] (relatif au dossier). Lève [AssetException] s'il
  /// n'existe pas ou ne peut pas l'être.
  void delete(String path);
}

/// Des assets en mémoire (les essais ; plus tard des fichiers choisis dans le
/// navigateur).
class MapAssets implements AssetSource {
  const MapAssets(this.files, {this.label = 'assets'});

  final Map<String, Uint8List> files;

  @override
  final String label;

  @override
  List<String> list() => [
    for (final p in files.keys)
      if (!isHiddenAsset(p)) p,
  ]..sort();

  @override
  void delete(String path) {
    if (files.remove(path) == null) {
      throw AssetException('fichier introuvable dans assets : $path');
    }
  }

  @override
  void write(String name, Uint8List bytes, {bool overwrite = false}) {
    final error = assetNameError(name);
    if (error != null) throw AssetException(error);
    if (bytes.length > maxAssetSize) {
      throw AssetException(
        'fichier trop gros (> $maxAssetSize octets) : $name',
      );
    }
    if (files.containsKey(name) && !overwrite) {
      throw AssetExistsException('« $name » existe déjà dans les assets');
    }
    files[name] = bytes;
  }

  @override
  Uint8List read(String path) {
    final bytes = files[path];
    if (bytes == null) {
      throw AssetException('fichier introuvable dans assets : $path');
    }
    if (bytes.length > maxAssetSize) {
      throw AssetException(
        'fichier trop gros (> $maxAssetSize octets) : $path',
      );
    }
    return bytes;
  }
}

/// Ce que la personne peut régler pour les assets du service ouvert : choisir un
/// autre dossier, ou revenir à `assets/` à côté du service.
class AssetsSetup {
  const AssetsSetup({
    required this.choose,
    required this.reset,
    required this.custom,
  });

  /// Demande un dossier ; rend les assets de ce dossier, ou `null` si on
  /// annule.
  final Future<AssetSource?> Function() choose;

  /// Revient au dossier par défaut et rend ses assets.
  final AssetSource? Function() reset;

  /// Vrai si le dossier a été choisi (ce n'est pas celui par défaut).
  final bool custom;
}

/// Donne aux aperçus les assets du service ouvert (ou rien : ils ne sont pas
/// disponibles, dans le navigateur par exemple).
class AssetsScope extends InheritedWidget {
  const AssetsScope({
    super.key,
    required this.source,
    this.setup,
    this.enabled = false,
    this.revision = 0,
    this.onChanged,
    required super.child,
  });

  final AssetSource? source;
  final AssetsSetup? setup;

  /// Vrai si l'éditeur sait gérer des assets (le bureau) : l'onglet Assets existe,
  /// même quand le service n'a pas encore de dossier ([source] est alors `null`).
  final bool enabled;

  /// Augmente à chaque ajout ou suppression : ce qui montre la liste des fichiers
  /// la relit.
  final int revision;

  /// À appeler après avoir ajouté, remplacé ou supprimé un fichier.
  final VoidCallback? onChanged;

  static bool enabledOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AssetsScope>()?.enabled ??
      false;

  static int revisionOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AssetsScope>()?.revision ?? 0;

  static VoidCallback? changedOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AssetsScope>()?.onChanged;

  static AssetsSetup? setupOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AssetsScope>()?.setup;

  static AssetSource? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AssetsScope>()?.source;

  @override
  bool updateShouldNotify(AssetsScope old) =>
      old.source != source ||
      old.setup?.custom != setup?.custom ||
      old.enabled != enabled ||
      old.revision != revision;
}
