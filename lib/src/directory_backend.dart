import 'dart:typed_data';

/// Une entrée d'un dossier : un fichier (avec sa taille) ou un sous-dossier.
class BackendEntry {
  const BackendEntry(this.name, {this.isDirectory = false, this.size = 0});

  final String name;
  final bool isDirectory;
  final int size;
}

/// Un dossier choisi par la personne, vu comme un petit système de fichiers :
/// ce que le navigateur donne (voir `fsa_web.dart`), ou une copie en mémoire pour
/// les essais. Les chemins sont relatifs au dossier, avec des `/` (la racine est
/// la chaîne vide).
abstract interface class DirectoryBackend {
  /// Le nom du dossier, pour le montrer.
  String get name;

  /// Le contenu du dossier [dir] ; vide s'il n'existe pas.
  Future<List<BackendEntry>> list(String dir);

  /// Le contenu du fichier [path] ; `null` s'il n'existe pas.
  Future<Uint8List?> read(String path);

  /// Écrit [bytes] dans [path], en créant les dossiers qui manquent. Le fichier
  /// n'est jamais laissé à moitié écrit.
  Future<void> write(String path, Uint8List bytes);

  /// Supprime le fichier [path] ; sans effet s'il n'existe pas.
  Future<void> delete(String path);

  /// La date de dernière modification de [path] ; `null` s'il n'existe pas.
  Future<DateTime?> modified(String path);

  /// Le droit de lire et d'écrire est-il (encore) donné ? Pour un dossier gardé
  /// d'une session à l'autre, le navigateur le redemande : cet appel doit alors
  /// venir d'un geste de la personne (un clic).
  Future<bool> requestAccess();

  /// [other] est-il le même dossier ?
  Future<bool> isSame(DirectoryBackend other);
}
