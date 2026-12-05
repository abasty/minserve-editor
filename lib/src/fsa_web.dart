// Le dossier choisi dans le navigateur, par l'API « File System Access » (Chrome,
// Edge, Opera). Ce fichier ne se compile que pour le web : `dart:js_interop`
// n'existe pas ailleurs (voir `file_access_stub.dart`).
import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'directory_backend.dart';
import 'file_access.dart';
import 'web_files.dart';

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
  Future<bool> requestAccess() async {
    final options = JSObject()..['mode'] = 'readwrite'.toJS;
    Future<String> state(String method) async =>
        (await root
                .callMethod<JSPromise<JSString>>(method.toJS, options)
                .toDart)
            .toDart;
    try {
      if (await state('queryPermission') == 'granted') return true;
      return await state('requestPermission') == 'granted';
    } on Object {
      return false;
    }
  }

  @override
  Future<bool> isSame(DirectoryBackend other) async {
    if (other is! FsaDirectory) return false;
    return (await root
            .callMethod<JSPromise<JSBoolean>>('isSameEntry'.toJS, other.root)
            .toDart)
        .toDart;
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

/// Les dossiers ouverts, gardés dans IndexedDB : le navigateur sait y ranger les
/// poignées de dossier (l'accès est redemandé à la réouverture).
class IdbFolderStore implements FolderStore {
  IdbFolderStore({this.dbName = 'minserve-editor'});

  final String dbName;
  static const _store = 'folders';
  Future<JSObject>? _db;

  /// Attend la fin d'une requête IndexedDB ; rend son résultat.
  Future<JSAny?> _wait(JSObject request) {
    final done = Completer<JSAny?>();
    request['onsuccess'] = ((JSAny? _) => done.complete(
      request['result'],
    )).toJS;
    request['onerror'] = ((JSAny? _) {
      done.completeError(
        FileAccessException('IndexedDB : ${request['error']}'),
      );
    }).toJS;
    return done.future;
  }

  Future<JSObject> _open() => _db ??= () async {
    final factory = globalContext['indexedDB'] as JSObject;
    final request = factory.callMethod<JSObject>(
      'open'.toJS,
      dbName.toJS,
      1.toJS,
    );
    request['onupgradeneeded'] = ((JSAny? _) {
      final db = request['result'] as JSObject;
      db.callMethod<JSAny?>(
        'createObjectStore'.toJS,
        _store.toJS,
        JSObject()..['keyPath'] = 'id'.toJS,
      );
    }).toJS;
    return (await _wait(request)) as JSObject;
  }();

  Future<JSObject> _objects(String mode) async {
    final db = await _open();
    final tx = db.callMethod<JSObject>(
      'transaction'.toJS,
      _store.toJS,
      mode.toJS,
    );
    return tx.callMethod<JSObject>('objectStore'.toJS, _store.toJS);
  }

  @override
  Future<List<RecentFolder>> load() async {
    final objects = await _objects('readonly');
    final all = await _wait(objects.callMethod<JSObject>('getAll'.toJS));
    final out = <RecentFolder>[];
    for (final item in (all as JSArray<JSObject>).toDart) {
      final handle = item['handle'];
      if (handle == null || handle.isUndefinedOrNull) continue;
      out.add(
        RecentFolder(
          id: (item['id'] as JSString).toDart,
          file: (item['file'] as JSString).toDart,
          backend: FsaDirectory(handle as JSObject),
          used: DateTime.fromMillisecondsSinceEpoch(
            (item['used'] as JSNumber).toDartInt,
          ),
        ),
      );
    }
    return out..sort((a, b) => b.used.compareTo(a.used));
  }

  @override
  Future<void> put(RecentFolder folder) async {
    final backend = folder.backend;
    if (backend is! FsaDirectory) return;
    final record = JSObject()
      ..['id'] = folder.id.toJS
      ..['file'] = folder.file.toJS
      ..['handle'] = backend.root
      ..['used'] = folder.used.millisecondsSinceEpoch.toJS;
    final objects = await _objects('readwrite');
    await _wait(objects.callMethod<JSObject>('put'.toJS, record));
  }

  @override
  Future<void> remove(String id) async {
    final objects = await _objects('readwrite');
    await _wait(objects.callMethod<JSObject>('delete'.toJS, id.toJS));
  }

  @override
  Future<void> clear() async {
    final objects = await _objects('readwrite');
    await _wait(objects.callMethod<JSObject>('clear'.toJS));
  }
}
