@TestOn('browser')
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:minserve_editor/src/fsa_web.dart';
import 'package:minserve_editor/src/web_files.dart';

/// Un dossier du système de fichiers privé du navigateur (OPFS) : la même API que
/// celle d'un dossier choisi par la personne, sans fenêtre de choix.
Future<FsaDirectory> scratch(String name) async {
  final storage =
      (globalContext['navigator'] as JSObject)['storage'] as JSObject;
  final root = await storage
      .callMethod<JSPromise<JSObject>>('getDirectory'.toJS)
      .toDart;
  // Un dossier neuf à chaque essai.
  try {
    await root
        .callMethod<JSPromise<JSAny?>>(
          'removeEntry'.toJS,
          name.toJS,
          (JSObject()..['recursive'] = true.toJS),
        )
        .toDart;
  } on Object {
    // Il n'existait pas.
  }
  final dir = await root
      .callMethod<JSPromise<JSObject>>(
        'getDirectoryHandle'.toJS,
        name.toJS,
        (JSObject()..['create'] = true.toJS),
      )
      .toDart;
  return FsaDirectory(dir);
}

void main() {
  test('le navigateur sait choisir un dossier (ou pas, sans échec)', () {
    expect(directoryPickerSupported, isA<bool>());
  });

  test('écrire, relire, lister, supprimer', () async {
    final dir = await scratch('essai-1');
    expect(dir.name, 'essai-1');
    expect(await dir.read('a.yaml'), isNull);
    expect(await dir.modified('a.yaml'), isNull);
    await dir.write('a.yaml', Uint8List.fromList('debut: a\n'.codeUnits));
    expect(String.fromCharCodes((await dir.read('a.yaml'))!), 'debut: a\n');
    // Remplacer.
    await dir.write('a.yaml', Uint8List.fromList('debut: b\n'.codeUnits));
    expect(String.fromCharCodes((await dir.read('a.yaml'))!), 'debut: b\n');
    expect(await dir.modified('a.yaml'), isNotNull);
    // Sous-dossiers créés à l'écriture.
    await dir.write('assets/x/y.vdt', Uint8List.fromList([1, 2, 3]));
    expect(await dir.read('assets/x/y.vdt'), [1, 2, 3]);
    final root = await dir.list('');
    expect(
      {for (final e in root) e.name: e.isDirectory},
      {'a.yaml': false, 'assets': true},
    );
    expect((await dir.list('assets/x')).single.size, 3);
    expect(await dir.list('absent'), isEmpty);
    await dir.delete('assets/x/y.vdt');
    expect(await dir.read('assets/x/y.vdt'), isNull);
    // Supprimer ce qui n'existe pas : sans effet.
    await dir.delete('assets/x/y.vdt');
    await dir.delete('absent/z');
  });

  test(
    'un service ouvert, modifié et ses assets, dans un vrai dossier',
    () async {
      final dir = await scratch('essai-2');
      await dir.write(
        'service.yaml',
        Uint8List.fromList('debut: a\n'.codeUnits),
      );
      await dir.write('assets/accueil.vdt', Uint8List.fromList([7]));
      final files = WebFileAccess(() async => dir);
      final file = (await files.open())!;
      expect(file.text, 'debut: a\n');
      final assets = files.assetsFor(file.path)! as WebAssets;
      expect(assets.list(), ['accueil.vdt']);
      assets.write('neuf.vdt', Uint8List.fromList([9]));
      await assets.flush();
      expect(await dir.read('assets/neuf.vdt'), [9]);
      await files.save('service.yaml', 'debut: z\n', path: file.path);
      expect(
        String.fromCharCodes((await dir.read('service.yaml'))!),
        'debut: z\n',
      );
    },
  );

  test(
    'IndexedDB garde les poignées de dossier d\'une session à l\'autre',
    () async {
      final dir = await scratch('essai-3');
      await dir.write(
        'service.yaml',
        Uint8List.fromList('debut: a\n'.codeUnits),
      );
      final store = IdbFolderStore(dbName: 'essai-minserve');
      await store.clear();
      expect(await store.load(), isEmpty);
      await store.put(
        RecentFolder(
          id: 'a',
          file: 'service.yaml',
          backend: dir,
          used: DateTime(2026, 1, 2),
        ),
      );
      await store.put(
        RecentFolder(
          id: 'b',
          file: 'autre.yaml',
          backend: dir,
          used: DateTime(2026, 1, 3),
        ),
      );
      // Une autre connexion à la base : ce que garde le navigateur.
      final again = await IdbFolderStore(dbName: 'essai-minserve').load();
      expect(again.map((r) => r.id), ['b', 'a']);
      expect(again.last.file, 'service.yaml');
      expect(again.last.folder, 'essai-3');
      // La poignée relue donne accès au même dossier.
      expect(await again.last.backend.requestAccess(), isTrue);
      expect(await again.last.backend.isSame(dir), isTrue);
      expect(
        String.fromCharCodes((await again.last.backend.read('service.yaml'))!),
        'debut: a\n',
      );
      await store.remove('b');
      expect((await store.load()).map((r) => r.id), ['a']);
      await store.clear();
      expect(await store.load(), isEmpty);
    },
  );
}
