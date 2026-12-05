import 'dart:typed_data';

import 'package:minserve_editor/src/directory_backend.dart';
import 'package:minserve_editor/src/web_files.dart';

/// Un dossier en mémoire, pour les essais.
class MemoryBackend implements DirectoryBackend {
  MemoryBackend(this.name, [Map<String, Object>? files]) {
    files?.forEach((path, content) {
      this.files[path] = content is String
          ? Uint8List.fromList(content.codeUnits)
          : content as Uint8List;
      stamps[path] = DateTime(2026, 1, 1);
    });
  }

  @override
  final String name;
  final files = <String, Uint8List>{};
  final stamps = <String, DateTime>{};

  /// Faux : le droit d'accès est refusé (un dossier gardé d'une session à l'autre).
  bool access = true;

  @override
  Future<bool> requestAccess() async => access;

  @override
  Future<bool> isSame(DirectoryBackend other) async => identical(this, other);

  /// Si défini, toute écriture échoue avec ce message.
  String? failWrites;

  @override
  Future<List<BackendEntry>> list(String dir) async {
    final prefix = dir.isEmpty ? '' : '$dir/';
    final out = <String, BackendEntry>{};
    for (final path in files.keys) {
      if (!path.startsWith(prefix)) continue;
      final rest = path.substring(prefix.length);
      final slash = rest.indexOf('/');
      if (slash < 0) {
        out[rest] = BackendEntry(rest, size: files[path]!.length);
      } else {
        final d = rest.substring(0, slash);
        out[d] = BackendEntry(d, isDirectory: true);
      }
    }
    return out.values.toList();
  }

  @override
  Future<Uint8List?> read(String path) async => files[path];

  @override
  Future<void> write(String path, Uint8List bytes) async {
    if (failWrites != null) throw StateError(failWrites!);
    files[path] = bytes;
    stamps[path] = (stamps[path] ?? DateTime(2026, 1, 1)).add(
      const Duration(seconds: 1),
    );
  }

  @override
  Future<void> delete(String path) async {
    files.remove(path);
    stamps.remove(path);
  }

  @override
  Future<DateTime?> modified(String path) async => stamps[path];
}

/// Les dossiers gardés, en mémoire.
class MemoryFolderStore implements FolderStore {
  final items = <String, RecentFolder>{};

  @override
  Future<List<RecentFolder>> load() async =>
      items.values.toList()..sort((a, b) => b.used.compareTo(a.used));

  @override
  Future<void> put(RecentFolder folder) async => items[folder.id] = folder;

  @override
  Future<void> remove(String id) async => items.remove(id);

  @override
  Future<void> clear() async => items.clear();
}
