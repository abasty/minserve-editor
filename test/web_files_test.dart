import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:minserve_editor/src/assets.dart';
import 'package:minserve_editor/src/file_access.dart';
import 'package:minserve_editor/src/web_files.dart';

import 'support_memory_backend.dart';

void main() {
  MemoryBackend folder([Map<String, Object>? extra]) => MemoryBackend('svc', {
    'service.yaml': 'debut: a\n',
    'assets/accueil.vdt': 'VDT',
    'assets/sous/b.vdt': 'B',
    'assets/.cache': 'caché',
    ...?extra,
  });

  test('ouvrir un dossier : le service, et ses assets en mémoire', () async {
    final backend = folder();
    final files = WebFileAccess(() async => backend);
    final file = (await files.open())!;
    expect(file.name, 'service.yaml');
    expect(file.text, 'debut: a\n');
    expect(file.path, isNotNull);
    final assets = files.assetsFor(file.path)!;
    expect(assets.list(), ['accueil.vdt', 'sous/b.vdt']);
    expect(String.fromCharCodes(assets.read('accueil.vdt')), 'VDT');
    expect(assets.label, 'svc/assets');
  });

  test('annuler le choix du dossier : rien', () async {
    final files = WebFileAccess(() async => null);
    expect(await files.open(), isNull);
    expect(await files.save('service.yaml', 'x'), isNull);
    expect(await files.chooseFolder(null), isNull);
  });

  test(
    'le fichier de service : service.yaml, ou le seul fichier YAML',
    () async {
      var backend = MemoryBackend('d', {'autre.yml': 'debut: x\n'});
      expect(
        (await WebFileAccess(() async => backend).open())!.name,
        'autre.yml',
      );
      backend = MemoryBackend('d', {'a.yaml': '1', 'b.yaml': '2'});
      await expectLater(
        WebFileAccess(() async => backend).open(),
        throwsA(
          isA<FileAccessException>().having(
            (e) => e.message,
            'message',
            allOf(contains('Plusieurs'), contains('a.yaml, b.yaml')),
          ),
        ),
      );
      backend = MemoryBackend('d', {'a.yaml': '1', 'service.yaml': '2'});
      expect(
        (await WebFileAccess(() async => backend).open())!.name,
        'service.yaml',
      );
      backend = MemoryBackend('vide', {'notes.txt': 'x'});
      await expectLater(
        WebFileAccess(() async => backend).open(),
        throwsA(isA<FileAccessException>()),
      );
    },
  );

  test('plusieurs fichiers YAML : la personne choisit', () async {
    final backend = MemoryBackend('d', {
      'service.yaml': 'debut: a\n',
      'demo.yml': 'debut: d\n',
      'exemple-lib.yaml': 'debut: e\n',
    });
    List<String>? offered;
    final files = WebFileAccess(() async => backend)
      ..chooser = (folder, list) async {
        offered = list;
        return 'demo.yml';
      };
    final file = (await files.open())!;
    // service.yaml est proposé en premier.
    expect(offered, ['service.yaml', 'demo.yml', 'exemple-lib.yaml']);
    expect(file.name, 'demo.yml');
    expect(file.text, 'debut: d\n');
    // Enregistrer réécrit ce fichier-là.
    await files.save('demo.yml', 'debut: z\n', path: file.path);
    expect(String.fromCharCodes(backend.files['demo.yml']!), 'debut: z\n');
    expect(String.fromCharCodes(backend.files['service.yaml']!), 'debut: a\n');
  });

  test('choisir : annuler, et un seul fichier sans question', () async {
    final two = MemoryBackend('d', {'a.yaml': '1', 'b.yaml': '2'});
    final cancelled = WebFileAccess(() async => two)
      ..chooser = (_, _) async => null;
    expect(await cancelled.open(), isNull);
    final one = MemoryBackend('d', {'seul.yaml': 'debut: s\n'});
    var asked = false;
    final single = WebFileAccess(() async => one)
      ..chooser = (_, _) async {
        asked = true;
        return null;
      };
    expect((await single.open())!.name, 'seul.yaml');
    expect(asked, isFalse);
  });

  group('dossiers gardés d\'une session à l\'autre', () {
    test('ouvrir ou enregistrer garde le dossier, une seule fois', () async {
      final store = MemoryFolderStore();
      final backend = folder();
      final files = WebFileAccess(() async => backend, store: store);
      await files.open();
      await files.open();
      final recents = await files.recentFolders();
      expect(recents, hasLength(1));
      expect(recents.single.folder, 'svc');
      expect(recents.single.file, 'service.yaml');
      // Un nouveau service enregistré est gardé aussi.
      final neuf = MemoryBackend('neuf');
      final other = WebFileAccess(() async => neuf, store: store);
      await other.save('service.yaml', 'debut: a\n');
      expect(await files.recentFolders(), hasLength(2));
    });

    test('rouvrir : l\'accès est redemandé, puis tout marche', () async {
      final store = MemoryFolderStore();
      final backend = folder();
      await WebFileAccess(() async => backend, store: store).open();
      // Une autre session (autre objet) : rien en mémoire que le magasin.
      final files = WebFileAccess(() async => null, store: store);
      final recent = (await files.recentFolders()).single;
      final file = await files.reopen(recent);
      expect(file.name, 'service.yaml');
      expect(file.text, 'debut: a\n');
      expect(files.assetsFor(file.path)!.list(), ['accueil.vdt', 'sous/b.vdt']);
      await files.save('service.yaml', 'debut: n\n', path: file.path);
      expect(
        String.fromCharCodes(backend.files['service.yaml']!),
        'debut: n\n',
      );
    });

    test('accès refusé : un message, le dossier reste dans la liste', () async {
      final store = MemoryFolderStore();
      final backend = folder();
      await WebFileAccess(() async => backend, store: store).open();
      backend.access = false;
      final files = WebFileAccess(() async => null, store: store);
      await expectLater(
        files.reopen((await files.recentFolders()).single),
        throwsA(
          isA<FileAccessException>().having(
            (e) => e.message,
            'message',
            contains('Accès refusé'),
          ),
        ),
      );
      expect(await files.recentFolders(), hasLength(1));
    });

    test('fichier disparu : message, retiré de la liste', () async {
      final store = MemoryFolderStore();
      final backend = folder();
      await WebFileAccess(() async => backend, store: store).open();
      backend.files.remove('service.yaml');
      final files = WebFileAccess(() async => null, store: store);
      await expectLater(
        files.reopen((await files.recentFolders()).single),
        throwsA(isA<FileAccessException>()),
      );
      expect(await files.recentFolders(), isEmpty);
    });

    test('au plus $maxRecentFolders dossiers, vider la liste', () async {
      final store = MemoryFolderStore();
      for (var i = 0; i < maxRecentFolders + 3; i++) {
        final b = MemoryBackend('d$i', {'service.yaml': 'debut: a\n'});
        await WebFileAccess(() async => b, store: store).open();
        await Future<void>.delayed(const Duration(milliseconds: 2));
      }
      final files = WebFileAccess(() async => null, store: store);
      final recents = await files.recentFolders();
      expect(recents, hasLength(maxRecentFolders));
      // Le plus récent d'abord.
      expect(recents.first.folder, 'd${maxRecentFolders + 2}');
      await files.clearRecentFolders();
      expect(await files.recentFolders(), isEmpty);
    });

    test('sans magasin : rien n\'est gardé, sans erreur', () async {
      final files = WebFileAccess(() async => folder());
      await files.open();
      expect(await files.recentFolders(), isEmpty);
    });
  });

  test('enregistrer : le fichier est réécrit en place', () async {
    final backend = folder();
    final files = WebFileAccess(() async => backend);
    final file = (await files.open())!;
    final saved = (await files.save(
      'service.yaml',
      'debut: b\n',
      path: file.path,
    ))!;
    expect(saved.path, file.path);
    expect(String.fromCharCodes(backend.files['service.yaml']!), 'debut: b\n');
    expect((await files.openPath(file.path!))!.text, 'debut: b\n');
    expect(files.savesInPlace, isTrue);
  });

  test('enregistrer un nouveau service : on choisit un dossier', () async {
    final backend = MemoryBackend('neuf');
    var picks = 0;
    final files = WebFileAccess(() async {
      picks++;
      return backend;
    });
    final saved = (await files.save('service.yaml', 'debut: a\n'))!;
    expect(picks, 1);
    expect(String.fromCharCodes(backend.files['service.yaml']!), 'debut: a\n');
    // Ensuite, enregistrer ne redemande plus le dossier.
    await files.save('service.yaml', 'debut: c\n', path: saved.path);
    expect(picks, 1);
    expect(String.fromCharCodes(backend.files['service.yaml']!), 'debut: c\n');
    // « Enregistrer sous » le redemande.
    await expectLater(
      files.save('service.yaml', 'x', path: saved.path, saveAs: true),
      throwsA(
        isA<FileAccessException>(),
      ), // le même dossier : le fichier existe
    );
    expect(picks, 2);
  });

  test('un fichier existant n\'est pas écrasé sans le dire', () async {
    final backend = folder();
    final files = WebFileAccess(() async => backend);
    await expectLater(
      files.save('service.yaml', 'écrase', saveAs: true),
      throwsA(
        isA<FileAccessException>().having(
          (e) => e.message,
          'message',
          contains('existe déjà'),
        ),
      ),
    );
    expect(String.fromCharCodes(backend.files['service.yaml']!), 'debut: a\n');
  });

  test('une écriture refusée : un message, pas de plantage', () async {
    final backend = folder()..failWrites = 'disque plein';
    final files = WebFileAccess(() async => backend);
    final file = (await files.open())!;
    await expectLater(
      files.save('service.yaml', 'x', path: file.path),
      throwsA(
        isA<FileAccessException>().having(
          (e) => e.message,
          'message',
          allOf(
            contains('Enregistrement impossible'),
            contains('disque plein'),
          ),
        ),
      ),
    );
  });

  test('un chemin inconnu (autre session) : introuvable', () async {
    final files = WebFileAccess(() async => null);
    expect(await files.openPath('web:9/service.yaml'), isNull);
    expect(files.assetsFor('web:9/service.yaml'), isNull);
    expect(files.assetsFor(null), isNull);
    expect(files.changes('web:9/service.yaml'), isNull);
  });

  test('changements : une modification faite ailleurs est signalée', () async {
    final backend = folder();
    final files = WebFileAccess(
      () async => backend,
      pollInterval: const Duration(milliseconds: 20),
    );
    final file = (await files.open())!;
    final events = <void>[];
    final sub = files.changes(file.path!)!.listen(events.add);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(events, isEmpty);
    // Quelqu'un d'autre écrit le fichier.
    backend.files['service.yaml'] = Uint8List.fromList('debut: z\n'.codeUnits);
    backend.stamps['service.yaml'] = DateTime(2027);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(events, hasLength(1));
    // Notre propre enregistrement ne compte pas comme un changement.
    await files.save('service.yaml', 'debut: m\n', path: file.path);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(events, hasLength(1));
    await sub.cancel();
  });

  group('assets', () {
    Future<(MemoryBackend, WebAssets)> assets([String? failWrites]) async {
      final backend = folder();
      final errors = <String>[];
      final a = await WebAssets.load(
        backend,
        'assets',
        label: 'svc/assets',
        report: errors.add,
      );
      backend.failWrites = failWrites;
      return (backend, a);
    }

    test(
      'ajouter : en mémoire tout de suite, dans le dossier ensuite',
      () async {
        final (backend, a) = await assets();
        a.write('neuf.vdt', Uint8List.fromList([1, 2, 3]));
        expect(a.list(), contains('neuf.vdt'));
        expect(a.read('neuf.vdt'), [1, 2, 3]);
        await a.flush();
        expect(backend.files['assets/neuf.vdt'], [1, 2, 3]);
      },
    );

    test('un fichier existant : refusé sauf remplacement', () async {
      final (backend, a) = await assets();
      expect(
        () => a.write('accueil.vdt', Uint8List(1)),
        throwsA(isA<AssetExistsException>()),
      );
      a.write('accueil.vdt', Uint8List.fromList([9]), overwrite: true);
      await a.flush();
      expect(backend.files['assets/accueil.vdt'], [9]);
    });

    test('supprimer : en mémoire et dans le dossier', () async {
      final (backend, a) = await assets();
      a.delete('sous/b.vdt');
      expect(a.list(), ['accueil.vdt']);
      await a.flush();
      expect(backend.files.containsKey('assets/sous/b.vdt'), isFalse);
      expect(() => a.delete('absent'), throwsA(isA<AssetException>()));
    });

    test('noms et tailles refusés comme ailleurs', () async {
      final (_, a) = await assets();
      expect(
        () => a.write('../x', Uint8List(1)),
        throwsA(isA<AssetException>()),
      );
      expect(
        () => a.write('gros', Uint8List(maxAssetSize + 1)),
        throwsA(isA<AssetException>()),
      );
    });

    test('un fichier trop gros est listé mais pas lu', () async {
      final backend = folder({'assets/gros.bin': Uint8List(maxAssetSize + 1)});
      final a = await WebAssets.load(backend, 'assets', label: 'x');
      expect(a.list(), contains('gros.bin'));
      expect(() => a.read('gros.bin'), throwsA(isA<AssetException>()));
    });

    test('une écriture qui échoue est signalée', () async {
      final backend = folder();
      final errors = <String>[];
      final a = await WebAssets.load(
        backend,
        'assets',
        label: 'x',
        report: errors.add,
      );
      backend.failWrites = 'disque plein';
      a.write('neuf.vdt', Uint8List(1));
      await a.flush();
      expect(
        errors.single,
        allOf(contains('neuf.vdt'), contains('disque plein')),
      );
    });

    test('pas de dossier assets : vide, créé à la première écriture', () async {
      final backend = MemoryBackend('svc', {'service.yaml': 'x'});
      final a = await WebAssets.load(backend, 'assets', label: 'x');
      expect(a.list(), isEmpty);
      a.write('a.vdt', Uint8List.fromList([1]));
      await a.flush();
      expect(backend.files['assets/a.vdt'], [1]);
    });
  });

  test('un autre dossier pour les assets', () async {
    final backend = folder();
    final other = MemoryBackend('autres', {'x.vdt': 'X', 'y/z.vdt': 'Z'});
    var next = [backend, other];
    final files = WebFileAccess(() async => next.removeAt(0));
    final file = (await files.open())!;
    final id = (await files.chooseFolder(null))!;
    final a = files.assetsFor(file.path, folder: id)!;
    expect(a.list(), ['x.vdt', 'y/z.vdt']);
    a.write('n.vdt', Uint8List.fromList([5]));
    await (a as WebAssets).flush();
    expect(other.files['n.vdt'], [5]);
    expect(files.assetsFor(file.path)!.list(), ['accueil.vdt', 'sous/b.vdt']);
  });

  test('une erreur d\'écriture d\'un asset arrive par errors', () async {
    final backend = folder();
    final files = WebFileAccess(() async => backend);
    final file = (await files.open())!;
    final seen = <String>[];
    files.errors.listen(seen.add);
    backend.failWrites = 'refusé';
    final a = files.assetsFor(file.path)! as WebAssets;
    a.write('z.vdt', Uint8List(1));
    await a.flush();
    await Future<void>.delayed(Duration.zero);
    expect(seen.single, contains('refusé'));
  });
}
