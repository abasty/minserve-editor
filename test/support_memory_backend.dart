import 'dart:typed_data';

import 'package:minserve_editor/src/directory_backend.dart';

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
