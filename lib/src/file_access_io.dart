import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

import 'assets.dart';
import 'file_access.dart';
import 'settings.dart';

/// Le bureau : le fichier ouvert est réécrit en place.
FileAccess platformFileAccess() =>
    isDesktopApp ? const DesktopFileAccess() : const BrowserFileAccess();

/// Vrai pour une application de bureau (qui peut refuser de se fermer).
final bool isDesktopApp =
    Platform.isLinux || Platform.isMacOS || Platform.isWindows;

/// Le fichier nommé sur la ligne de commande (le premier argument qui n'est
/// pas une option), ou `null`. Un fichier qui n'existe pas est rendu `created`
/// (il sera créé à l'enregistrement) ; une autre lecture impossible lève
/// [FileAccessException].
Future<OpenedFile?> readStartupFile(List<String> args) async {
  final path = args.where((a) => !a.startsWith('-')).firstOrNull;
  if (path == null) return null;
  final file = File(path).absolute;
  if (await FileSystemEntity.type(file.path) == FileSystemEntityType.notFound) {
    return OpenedFile(_baseName(file.path), '', path: file.path, created: true);
  }
  return readServiceFile(path);
}

/// Lit le fichier de service [path].
Future<OpenedFile> readServiceFile(String path) async {
  final file = File(path).absolute;
  try {
    final text = utf8.decode(await file.readAsBytes(), allowMalformed: true);
    return OpenedFile(_baseName(file.path), text, path: file.path);
  } on FileSystemException catch (e) {
    throw FileAccessException(
      'Lecture impossible : ${e.osError?.message ?? e.message} (${file.path})',
    );
  }
}

/// Écrit [text] dans [path] sans jamais laisser un fichier à moitié écrit :
/// d'abord un fichier voisin, puis un renommage. Un lien symbolique est suivi
/// (le lien reste, c'est sa cible qui change).
Future<void> writeServiceFile(String path, String text) async {
  var target = File(path).absolute;
  try {
    if (await FileSystemEntity.isLink(target.path)) {
      target = File(await target.resolveSymbolicLinks());
    }
    final temp = File('${target.path}.minserve-editor.tmp');
    await temp.writeAsBytes(utf8.encode(text), flush: true);
    try {
      await temp.rename(target.path);
    } on FileSystemException {
      await temp.delete().catchError((_) => temp);
      rethrow;
    }
  } on FileSystemException catch (e) {
    throw FileAccessException(
      'Enregistrement impossible : ${e.osError?.message ?? e.message} '
      '(${target.path})',
    );
  }
}

String _baseName(String path) => path.split(Platform.pathSeparator).last;

/// Sélecteurs de fichiers du système, lecture et écriture directes.
class DesktopFileAccess implements FileAccess {
  const DesktopFileAccess();

  @override
  bool get savesInPlace => true;

  @override
  AssetSource? assetsFor(String? servicePath, {String? folder}) =>
      servicePath == null
      ? null
      : DirectoryAssets(
          Directory(
            folder ?? '${File(servicePath).absolute.parent.path}/assets',
          ),
        );

  @override
  Future<String?> chooseFolder(String? start) =>
      FilePicker.platform.getDirectoryPath(
        dialogTitle: 'Dossier des assets',
        initialDirectory: start,
      );

  @override
  Future<OpenedFile?> openPath(String path) async {
    if (!File(path).existsSync()) return null;
    return readServiceFile(path);
  }

  @override
  Stream<void>? changes(String path) {
    final file = File(path).absolute;
    final directory = file.parent;
    if (!directory.existsSync()) return null;
    StreamSubscription<FileSystemEvent>? subscription;
    Timer? pause;
    late final StreamController<void> controller;
    controller = StreamController<void>(
      onListen: () {
        // On surveille le dossier : « Enregistrer » remplace le fichier par un
        // renommage, qu'une surveillance du fichier seul ne verrait pas.
        subscription = directory.watch().listen((_) {
          pause?.cancel();
          pause = Timer(
            const Duration(milliseconds: 300),
            () => controller.add(null),
          );
        }, onError: (_) {});
      },
      onCancel: () {
        pause?.cancel();
        return subscription?.cancel();
      },
    );
    return controller.stream;
  }

  @override
  Future<OpenedFile?> open() async {
    final result = await FilePicker.platform.pickFiles(
      dialogTitle: 'Ouvrir un service',
      type: FileType.custom,
      allowedExtensions: const ['yaml', 'yml', 'txt'],
    );
    final path = result?.files.singleOrNull?.path;
    return path == null ? null : readServiceFile(path);
  }

  @override
  Future<OpenedFile?> save(
    String name,
    String text, {
    String? path,
    bool saveAs = false,
  }) async {
    var target = saveAs ? null : path;
    if (target == null) {
      target = await FilePicker.platform.saveFile(
        dialogTitle: 'Enregistrer le service',
        fileName: name,
        type: FileType.custom,
        allowedExtensions: const ['yaml', 'yml', 'txt'],
      );
      if (target == null) return null;
      if (!_baseName(target).contains('.')) target = '$target.yaml';
    }
    await writeServiceFile(target, text);
    return OpenedFile(_baseName(target), text, path: target);
  }

  @override
  Future<String?> saveBytes(String name, Uint8List bytes) async {
    var target = await FilePicker.platform.saveFile(
      dialogTitle: 'Exporter le service',
      fileName: name,
    );
    if (target == null) return null;
    if (!_baseName(target).contains('.')) target = '$target.tgz';
    try {
      await File(target).writeAsBytes(bytes);
    } on FileSystemException catch (e) {
      throw FileAccessException('${e.message} : $target');
    }
    return _baseName(target);
  }
}

/// Les assets d'un dossier du disque, avec les règles du serveur : un chemin
/// relatif, rien en dehors du dossier (liens symboliques résolus), un vrai
/// fichier, pas plus de [maxAssetSize] octets.
class DirectoryAssets implements AssetSource {
  const DirectoryAssets(this.directory);

  final Directory directory;

  @override
  String get label => directory.path;

  @override
  bool operator ==(Object other) =>
      other is DirectoryAssets && other.directory.path == directory.path;

  @override
  int get hashCode => directory.path.hashCode;

  /// Au plus ce nombre de fichiers : un dossier énorme ne doit pas figer la
  /// liste.
  static const maxListed = 5000;

  @override
  List<String> list() {
    final String root;
    try {
      root = directory.resolveSymbolicLinksSync();
    } on FileSystemException {
      return const [];
    }
    final found = <String>[];
    try {
      for (final entity in Directory(root).listSync(recursive: true)) {
        if (entity is! File) continue;
        final relative = entity.path.substring(root.length + 1);
        if (isHiddenAsset(relative.replaceAll(Platform.pathSeparator, '/'))) {
          continue;
        }
        // Les mêmes refus que `read` : un lien qui sort du dossier n'est pas
        // proposé.
        try {
          _resolve(relative);
        } on AssetException {
          continue;
        }
        found.add(relative.replaceAll(Platform.pathSeparator, '/'));
        if (found.length >= maxListed) break;
      }
    } on FileSystemException {
      // Un sous-dossier illisible : on montre ce qu'on a.
    }
    return found..sort();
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
    try {
      directory.createSync(recursive: true);
      final target = File('${directory.path}/$name');
      if (!overwrite &&
          FileSystemEntity.typeSync(target.path, followLinks: false) !=
              FileSystemEntityType.notFound) {
        throw AssetExistsException('« $name » existe déjà dans les assets');
      }
      // Un fichier voisin, puis un renommage : jamais un fichier à moitié écrit.
      final temp = File('${directory.path}/.$name.minserve-editor.tmp')
        ..writeAsBytesSync(bytes, flush: true);
      try {
        temp.renameSync(target.path);
      } on FileSystemException {
        temp.deleteSync();
        rethrow;
      }
    } on FileSystemException catch (e) {
      throw AssetException(
        'écriture impossible : ${e.osError?.message ?? e.message} ($name)',
      );
    }
  }

  @override
  void delete(String path) {
    // Mêmes contrôles que pour une lecture : un vrai fichier, dans le dossier.
    _resolve(path);
    try {
      // On retire l'entrée du dossier (un lien symbolique est retiré, pas sa cible).
      File('${directory.resolveSymbolicLinksSync()}/$path').deleteSync();
    } on FileSystemException catch (e) {
      throw AssetException(
        'suppression impossible : ${e.osError?.message ?? e.message} ($path)',
      );
    }
  }

  /// Le vrai fichier de [path], après les contrôles du serveur (hors lecture).
  File _resolve(String path) {
    final String root;
    try {
      root = directory.resolveSymbolicLinksSync();
    } on FileSystemException {
      throw AssetException('dossier assets introuvable : ${directory.path}');
    }
    if (path.startsWith('/')) {
      throw AssetException('fichier hors du dossier assets : $path');
    }
    final String real;
    try {
      real = File('$root/$path').resolveSymbolicLinksSync();
    } on FileSystemException {
      throw AssetException('fichier introuvable dans assets : $path');
    }
    if (!real.startsWith('$root/')) {
      throw AssetException('fichier hors du dossier assets : $path');
    }
    if (FileSystemEntity.typeSync(real) != FileSystemEntityType.file) {
      throw AssetException('pas un fichier : $path');
    }
    return File(real);
  }

  @override
  Uint8List read(String path) {
    final file = _resolve(path);
    try {
      if (file.lengthSync() > maxAssetSize) {
        throw AssetException(
          'fichier trop gros (> $maxAssetSize octets) : $path',
        );
      }
      return file.readAsBytesSync();
    } on FileSystemException {
      throw AssetException('fichier illisible : $path');
    }
  }
}

/// Le fichier de réglages : `settings.json` dans `~/.config/minserve-editor/`
/// (ou `$XDG_CONFIG_HOME`).
SettingsStorage? platformSettingsStorage() {
  if (!isDesktopApp) return null;
  final env = Platform.environment;
  final base =
      env['XDG_CONFIG_HOME'] ??
      (env['HOME'] != null ? '${env['HOME']}/.config' : env['APPDATA']);
  return base == null
      ? null
      : FileSettingsStorage(File('$base/minserve-editor/settings.json'));
}

class FileSettingsStorage implements SettingsStorage {
  const FileSettingsStorage(this.file);

  final File file;

  @override
  String? read() => file.existsSync() ? file.readAsStringSync() : null;

  @override
  void write(String text) {
    file.parent.createSync(recursive: true);
    final temp = File('${file.path}.tmp')..writeAsStringSync(text, flush: true);
    temp.renameSync(file.path);
  }
}
