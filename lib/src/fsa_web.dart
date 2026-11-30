// Le dossier choisi dans le navigateur, par l'API « File System Access » (Chrome,
// Edge, Opera). Ce fichier ne se compile que pour le web : `dart:js_interop`
// n'existe pas ailleurs (voir `file_access_stub.dart`).
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'directory_backend.dart';
import 'file_access.dart';

/// Le navigateur sait-il choisir un dossier et y écrire ?
bool get directoryPickerSupported => globalContext.has('showDirectoryPicker');

/// Demande un dossier (lecture et écriture) ; `null` si la personne annule.
Future<DirectoryBackend?> pickBrowserDirectory() async {
  final options = JSObject()..['mode'] = 'readwrite'.toJS;
  try {
    final handle = await globalContext
        .callMethod<JSPromise<JSObject>>('showDirectoryPicker'.toJS, options)
        .toDart;
    return FsaDirectory(handle);
  } on Object catch (e) {
    if (_isAbort(e)) return null;
    throw FileAccessException('Ouverture du dossier impossible : $e');
  }
}

/// Un dossier du navigateur : [root] est un `FileSystemDirectoryHandle`.
class FsaDirectory implements DirectoryBackend {
  FsaDirectory(this.root);

  final JSObject root;

  @override
  String get name => (root['name'] as JSString).toDart;

  /// Le dossier [path] (des noms séparés par `/`), créé si [create] ; `null`
  /// s'il n'existe pas.
  Future<JSObject?> _dir(String path, {bool create = false}) async {
    var dir = root;
    for (final part in path.split('/').where((p) => p.isNotEmpty)) {
      try {
        dir = await dir
            .callMethod<JSPromise<JSObject>>(
              'getDirectoryHandle'.toJS,
              part.toJS,
              _options(create),
            )
            .toDart;
      } on Object catch (e) {
        if (_isMissing(e)) return null;
        rethrow;
      }
    }
    return dir;
  }

  JSObject _options(bool create) => JSObject()..['create'] = create.toJS;

  (String, String) _split(String path) {
    final slash = path.lastIndexOf('/');
    return slash < 0
        ? ('', path)
        : (path.substring(0, slash), path.substring(slash + 1));
  }

  Future<JSObject?> _file(String path) async {
    final (dir, name) = _split(path);
    final parent = await _dir(dir);
    if (parent == null) return null;
    try {
      final handle = await parent
          .callMethod<JSPromise<JSObject>>(
            'getFileHandle'.toJS,
            name.toJS,
            _options(false),
          )
          .toDart;
      return await handle
          .callMethod<JSPromise<JSObject>>('getFile'.toJS)
          .toDart;
    } on Object catch (e) {
      if (_isMissing(e)) return null;
      rethrow;
    }
  }

  @override
  Future<List<BackendEntry>> list(String dir) async {
    final handle = await _dir(dir);
    if (handle == null) return const [];
    final out = <BackendEntry>[];
    final iterator = handle.callMethod<JSObject>('values'.toJS);
    while (true) {
      final step = await iterator
          .callMethod<JSPromise<JSObject>>('next'.toJS)
          .toDart;
      if ((step['done'] as JSBoolean).toDart) break;
      final entry = step['value'] as JSObject;
      final entryName = (entry['name'] as JSString).toDart;
      if ((entry['kind'] as JSString).toDart == 'directory') {
        out.add(BackendEntry(entryName, isDirectory: true));
      } else {
        final file = await entry
            .callMethod<JSPromise<JSObject>>('getFile'.toJS)
            .toDart;
        out.add(
          BackendEntry(entryName, size: (file['size'] as JSNumber).toDartInt),
        );
      }
    }
    return out;
  }

  @override
  Future<Uint8List?> read(String path) async {
    final file = await _file(path);
    if (file == null) return null;
    final buffer = await file
        .callMethod<JSPromise<JSArrayBuffer>>('arrayBuffer'.toJS)
        .toDart;
    return buffer.toDart.asUint8List();
  }

  @override
  Future<void> write(String path, Uint8List bytes) async {
    final (dir, name) = _split(path);
    final parent = await _dir(dir, create: true);
    final handle = await parent!
        .callMethod<JSPromise<JSObject>>(
          'getFileHandle'.toJS,
          name.toJS,
          _options(true),
        )
        .toDart;
    // Le navigateur écrit dans un fichier voisin et ne remplace l'original qu'à
    // `close` : jamais de fichier à moitié écrit.
    final writable = await handle
        .callMethod<JSPromise<JSObject>>('createWritable'.toJS)
        .toDart;
    try {
      await writable
          .callMethod<JSPromise<JSAny?>>('write'.toJS, bytes.toJS)
          .toDart;
    } on Object {
      await writable
          .callMethod<JSPromise<JSAny?>>('abort'.toJS)
          .toDart
          .catchError((_) => null);
      rethrow;
    }
    await writable.callMethod<JSPromise<JSAny?>>('close'.toJS).toDart;
  }

  @override
  Future<void> delete(String path) async {
    final (dir, name) = _split(path);
    final parent = await _dir(dir);
    if (parent == null) return;
    try {
      await parent
          .callMethod<JSPromise<JSAny?>>('removeEntry'.toJS, name.toJS)
          .toDart;
    } on Object catch (e) {
      if (!_isMissing(e)) rethrow;
    }
  }

  @override
  Future<DateTime?> modified(String path) async {
    final file = await _file(path);
    if (file == null) return null;
    final ms = (file['lastModified'] as JSNumber).toDartInt;
    return DateTime.fromMillisecondsSinceEpoch(ms);
  }
}

bool _isAbort(Object e) => '$e'.contains('AbortError');

bool _isMissing(Object e) =>
    '$e'.contains('NotFoundError') || '$e'.contains('TypeMismatchError');
