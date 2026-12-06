import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'assets.dart';
import 'directory_backend.dart';
import 'file_access.dart';

/// Demande un dossier à la personne ; `null` si elle annule.
typedef PickDirectory = Future<DirectoryBackend?> Function();

/// Demande lequel des fichiers [files] du dossier [folder] ouvrir ; `null` si la
/// personne annule. Le premier est celui qui convient le mieux.
typedef ChooseFile = Future<String?> Function(
  String folder,
  List<String> files,
);

/// Un dossier de service ouvert dans une session passée, gardé par le navigateur.
class RecentFolder {
  const RecentFolder({
    required this.id,
    required this.file,
    required this.backend,
    required this.used,
  });

  final String id;

  /// Le fichier de service ouvert dans ce dossier.
  final String file;
  final DirectoryBackend backend;
  final DateTime used;

  /// Le nom du dossier.
  String get folder => backend.name;
}

/// Là où les dossiers ouverts sont gardés d'une session à l'autre (IndexedDB dans
/// le navigateur, qui sait garder les poignées de dossier).
abstract interface class FolderStore {
  /// Les dossiers gardés, le plus récent d'abord.
  Future<List<RecentFolder>> load();

  /// Garde (ou met à jour) ce dossier.
  Future<void> put(RecentFolder folder);

  Future<void> remove(String id);

  Future<void> clear();
}

/// Au plus ce nombre de dossiers sont gardés.
const maxRecentFolders = 8;

/// Une source de messages d'erreur qui arrivent après coup (une écriture qui
/// échoue après qu'on a rendu la main) : l'éditeur les montre.
abstract interface class FileErrors {
  Stream<String> get errors;
}

/// Un service dans un dossier du navigateur : son fichier, et ses assets, lus en
/// mémoire à l'ouverture (les aperçus les demandent sans attendre).
class _Session {
  _Session(this.backend, this.fileName, this.assets);

  final DirectoryBackend backend;
  final String fileName;
  final WebAssets assets;
  DateTime? lastModified;
}

/// Les fichiers d'un dossier que la personne a choisi dans le navigateur
/// (Chrome, Edge...) : le service est lu et réécrit en place, avec son dossier
/// `assets/`, comme sur le bureau. Les chemins que ce système donne n'ont de sens
/// que pendant la session du navigateur.
class WebFileAccess implements FileAccess, FileErrors {
  WebFileAccess(
    this._pick, {
    this.pollInterval = const Duration(seconds: 2),
    this.store,
  });

  final PickDirectory _pick;

  /// Les dossiers ouverts, gardés d'une session à l'autre ; `null` : aucun.
  final FolderStore? store;

  /// Pour choisir parmi plusieurs fichiers YAML ; sans lui, on prend
  /// `service.yaml` ou le seul fichier, sinon c'est une erreur.
  ChooseFile? chooser;

  /// Le délai entre deux regards sur la date du fichier ouvert.
  final Duration pollInterval;

  final _sessions = <String, _Session>{};
  final _folders = <String, WebAssets>{};
  final _errors = StreamController<String>.broadcast();
  var _next = 0;

  @override
  Stream<String> get errors => _errors.stream;

  @override
  bool get savesInPlace => true;

  String _newId() => '${_next++}';

  static const _prefix = 'web:';
  static const _folderPrefix = 'web-folder:';

  _Session? _session(String? path) => path == null ? null : _sessions[path];

  /// Les fichiers YAML de la racine du dossier, par ordre alphabétique.
  Future<List<String>> _yamlFiles(DirectoryBackend backend) async {
    final entries = await backend.list('');
    return [
      for (final e in entries)
        if (!e.isDirectory &&
            !e.name.startsWith('.') &&
            (e.name.endsWith('.yaml') || e.name.endsWith('.yml')))
          e.name,
    ]..sort();
  }

  /// Le fichier de service du dossier : le seul fichier YAML ; s'il y en a
  /// plusieurs, celui que la personne choisit (`service.yaml` proposé d'abord),
  /// ou à défaut `service.yaml`. `null` si elle annule.
  Future<String?> _serviceFile(DirectoryBackend backend) async {
    final files = await _yamlFiles(backend);
    if (files.length == 1) return files.single;
    final preferred = [
      for (final p in const ['service.yaml', 'service.yml'])
        if (files.contains(p)) p,
    ];
    if (files.length > 1 && chooser != null) {
      final ordered = [
        ...preferred,
        ...files.where((f) => !preferred.contains(f)),
      ];
      return chooser!(backend.name, ordered);
    }
    if (preferred.isNotEmpty) return preferred.first;
    if (files.isEmpty) {
      throw FileAccessException(
        'Aucun fichier .yaml dans le dossier « ${backend.name} » : ouvrez le '
        'dossier du service.',
      );
    }
    throw FileAccessException(
      'Plusieurs fichiers .yaml dans « ${backend.name} » '
      '(${files.join(', ')}) : nommez celui du service service.yaml.',
    );
  }

  Future<_Session> _register(DirectoryBackend backend, String fileName) async {
    final assets = await WebAssets.load(
      backend,
      'assets',
      label: '${backend.name}/assets',
      report: _errors.add,
    );
    final session = _Session(backend, fileName, assets);
    session.lastModified = await backend.modified(fileName);
    _sessions['$_prefix${_newId()}/$fileName'] = session;
    await _remember(backend, fileName);
    return session;
  }

  /// Garde le dossier pour la prochaine session (sans jamais faire échouer
  /// l'ouverture : un navigateur qui refuse de garder, c'est seulement dommage).
  Future<void> _remember(DirectoryBackend backend, String fileName) async {
    final store = this.store;
    if (store == null) return;
    try {
      final known = await store.load();
      var id = '${DateTime.now().microsecondsSinceEpoch}';
      for (final k in known) {
        if (k.file == fileName && await k.backend.isSame(backend)) id = k.id;
      }
      await store.put(
        RecentFolder(
          id: id,
          file: fileName,
          backend: backend,
          used: DateTime.now(),
        ),
      );
      final all = await store.load();
      for (final old in all.skip(maxRecentFolders)) {
        await store.remove(old.id);
      }
    } on Object {
      // Pas gardé : on ne le retrouvera pas dans la liste, c'est tout.
    }
  }

  /// Les dossiers ouverts dans les sessions passées, le plus récent d'abord.
  Future<List<RecentFolder>> recentFolders() async {
    try {
      return await store?.load() ?? const [];
    } on Object {
      return const [];
    }
  }

  /// Rouvre un dossier gardé. À appeler depuis un geste de la personne (un clic) :
  /// le navigateur lui redemande l'accès. Rend le fichier, ou lève
  /// [FileAccessException] (accès refusé, dossier ou fichier disparu).
  Future<OpenedFile> reopen(RecentFolder recent) async {
    final backend = recent.backend;
    if (!await backend.requestAccess()) {
      throw FileAccessException(
        'Accès refusé au dossier « ${backend.name} » : il faut autoriser '
        'l\'éditeur à y lire et écrire.',
      );
    }
    final Uint8List? bytes;
    try {
      bytes = await backend.read(recent.file);
    } on Object catch (e) {
      await _forget(recent);
      throw FileAccessException(
        'Dossier « ${backend.name} » illisible : $e. Il est retiré de la liste.',
      );
    }
    if (bytes == null) {
      await _forget(recent);
      throw FileAccessException(
        '« ${recent.file} » n\'existe plus dans « ${backend.name} » : '
        'retiré de la liste.',
      );
    }
    final session = await _register(backend, recent.file);
    return OpenedFile(
      recent.file,
      utf8.decode(bytes, allowMalformed: true),
      path: _pathOf(session),
    );
  }

  Future<void> _forget(RecentFolder recent) async {
    try {
      await store?.remove(recent.id);
    } on Object {
      // Sans importance.
    }
  }

  /// Vide la liste des dossiers gardés.
  Future<void> clearRecentFolders() async {
    try {
      await store?.clear();
    } on Object {
      // Sans importance.
    }
  }

  String _pathOf(_Session session) =>
      _sessions.entries.firstWhere((e) => e.value == session).key;

  @override
  AssetSource? assetsFor(String? servicePath, {String? folder}) {
    if (folder != null) return _folders[folder];
    return _session(servicePath)?.assets;
  }

  @override
  Future<String?> chooseFolder(String? start) async {
    final backend = await _pick();
    if (backend == null) return null;
    final assets = await WebAssets.load(
      backend,
      '',
      label: backend.name,
      report: _errors.add,
    );
    final id = '$_folderPrefix${_newId()}';
    _folders[id] = assets;
    return id;
  }

  @override
  Future<OpenedFile?> openPath(String path) async {
    final session = _session(path);
    if (session == null) return null;
    final bytes = await _read(session.backend, session.fileName);
    if (bytes == null) return null;
    return OpenedFile(
      session.fileName,
      utf8.decode(bytes, allowMalformed: true),
      path: path,
    );
  }

  Future<Uint8List?> _read(DirectoryBackend backend, String name) async {
    try {
      return await backend.read(name);
    } on Object catch (e) {
      throw FileAccessException('Lecture impossible : $e (${backend.name})');
    }
  }

  @override
  Stream<void>? changes(String path) {
    final session = _session(path);
    if (session == null) return null;
    Timer? timer;
    late final StreamController<void> controller;
    var checking = false;
    controller = StreamController<void>(
      onListen: () {
        timer = Timer.periodic(pollInterval, (_) async {
          if (checking) return;
          checking = true;
          try {
            final now = await session.backend.modified(session.fileName);
            if (now != null && now != session.lastModified) {
              session.lastModified = now;
              controller.add(null);
            }
          } on Object {
            // Le dossier n'est plus lisible : on réessaie au prochain tour.
          } finally {
            checking = false;
          }
        });
      },
      onCancel: () => timer?.cancel(),
    );
    return controller.stream;
  }

  @override
  Future<OpenedFile?> open() async {
    final backend = await _pick();
    if (backend == null) return null;
    final name = await _serviceFile(backend);
    if (name == null) return null;
    final bytes = await _read(backend, name);
    if (bytes == null) {
      throw FileAccessException('Lecture impossible : $name introuvable');
    }
    final session = await _register(backend, name);
    return OpenedFile(
      name,
      utf8.decode(bytes, allowMalformed: true),
      path: _pathOf(session),
    );
  }

  @override
  Future<OpenedFile?> save(
    String name,
    String text, {
    String? path,
    bool saveAs = false,
  }) async {
    final bytes = Uint8List.fromList(utf8.encode(text));
    final known = saveAs ? null : _session(path);
    if (known != null) {
      await _write(known.backend, known.fileName, bytes);
      known.lastModified = await known.backend.modified(known.fileName);
      return OpenedFile(known.fileName, text, path: path);
    }
    // Un nouveau service, ou « Enregistrer sous » : on choisit le dossier. Un
    // fichier qui y existe déjà n'est jamais écrasé sans qu'on le dise.
    final backend = await _pick();
    if (backend == null) return null;
    if (await backend.read(name) != null) {
      throw FileAccessException(
        '« $name » existe déjà dans « ${backend.name} » : choisissez un autre '
        'dossier, ou ouvrez ce service.',
      );
    }
    await _write(backend, name, bytes);
    final session = await _register(backend, name);
    return OpenedFile(name, text, path: _pathOf(session));
  }

  @override
  Future<String?> saveBytes(String name, Uint8List bytes) =>
      const BrowserFileAccess().saveBytes(name, bytes);

  Future<void> _write(
    DirectoryBackend backend,
    String name,
    Uint8List bytes,
  ) async {
    try {
      await backend.write(name, bytes);
    } on Object catch (e) {
      throw FileAccessException(
        'Enregistrement impossible : $e (${backend.name}/$name)',
      );
    }
  }
}

/// Les fichiers d'un dossier du navigateur, gardés en mémoire pour les aperçus
/// (qui lisent sans attendre) ; chaque ajout ou suppression est écrit dans le
/// dossier ensuite, dans l'ordre. Une écriture qui échoue est signalée à
/// [report].
class WebAssets implements AssetSource {
  WebAssets._(this._backend, this._dir, this.label, this._report);

  /// Lit le dossier [dir] de [backend] (la chaîne vide pour la racine) : ses
  /// fichiers jusqu'à [maxAssetSize] octets, en mémoire ; les plus gros sont
  /// seulement listés. Un dossier absent donne des assets vides (il sera créé à
  /// la première écriture).
  static Future<WebAssets> load(
    DirectoryBackend backend,
    String dir, {
    required String label,
    void Function(String message)? report,
  }) async {
    final assets = WebAssets._(backend, dir, label, report ?? (_) {});
    await assets._scan(dir, 0);
    return assets;
  }

  final DirectoryBackend _backend;
  final String _dir;
  final void Function(String message) _report;
  final _files = <String, Uint8List>{};
  final _tooBig = <String>{};
  Future<void> _pending = Future.value();

  @override
  final String label;

  String _full(String relative) => _dir.isEmpty ? relative : '$_dir/$relative';

  Future<void> _scan(String dir, int depth) async {
    if (depth > 8 || _files.length + _tooBig.length > 2000) return;
    final entries = await _backend.list(dir);
    for (final e in entries) {
      if (e.name.startsWith('.')) continue;
      final path = dir.isEmpty ? e.name : '$dir/${e.name}';
      final relative = _dir.isEmpty ? path : path.substring(_dir.length + 1);
      if (e.isDirectory) {
        await _scan(path, depth + 1);
      } else if (e.size > maxAssetSize) {
        _tooBig.add(relative);
      } else {
        final bytes = await _backend.read(path);
        if (bytes != null) _files[relative] = bytes;
      }
    }
  }

  /// Attend que les écritures demandées soient finies.
  Future<void> flush() => _pending;

  void _enqueue(String what, Future<void> Function() action) {
    _pending = _pending.then((_) async {
      try {
        await action();
      } on Object catch (e) {
        _report('$what : $e');
      }
    });
  }

  @override
  List<String> list() => [
    for (final p in [..._files.keys, ..._tooBig])
      if (!isHiddenAsset(p)) p,
  ]..sort();

  @override
  Uint8List read(String path) {
    if (_tooBig.contains(path)) {
      throw AssetException(
        'fichier trop gros (> $maxAssetSize octets) : $path',
      );
    }
    final bytes = _files[path];
    if (bytes == null) {
      throw AssetException('fichier introuvable dans assets : $path');
    }
    return bytes;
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
    if ((_files.containsKey(name) || _tooBig.contains(name)) && !overwrite) {
      throw AssetExistsException('« $name » existe déjà dans les assets');
    }
    _tooBig.remove(name);
    _files[name] = bytes;
    _enqueue(
      'Enregistrement de « $name » impossible',
      () => _backend.write(_full(name), bytes),
    );
  }

  @override
  void delete(String path) {
    if (_files.remove(path) == null && !_tooBig.remove(path)) {
      throw AssetException('fichier introuvable dans assets : $path');
    }
    _enqueue(
      'Suppression de « $path » impossible',
      () => _backend.delete(_full(path)),
    );
  }
}
