import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:minserve_editor/src/asset_drop.dart';
import 'package:minserve_editor/src/assets.dart';
import 'package:minserve_editor/src/file_access.dart';
import 'package:minserve_editor/src/file_access_io.dart';

import 'editor_page_test.dart' show FakeFiles, pumpEditor, viewTab;

Uint8List bytes(int n) => Uint8List.fromList(List.filled(n, 65));

DroppedFile dropped(String name, Uint8List data, {bool dir = false}) =>
    DroppedFile(name, () async => data, isDirectory: dir);

void main() {
  test('les noms acceptés : un nom de fichier, jamais un chemin', () {
    expect(assetNameError('logo.vdt'), isNull);
    expect(assetNameError('Mon écran 2.vdt'), isNull);
    for (final bad in ['', ' ', '.', '..', 'a/b.vdt', r'a\b.vdt', '.cache']) {
      expect(assetNameError(bad), isNotNull, reason: '"$bad"');
    }
  });

  group('ajouter en mémoire', () {
    test('ajout, refus d\'écraser, écrasement', () {
      final assets = MapAssets({});
      assets.write('a.vdt', bytes(3));
      expect(assets.read('a.vdt'), bytes(3));
      expect(
        () => assets.write('a.vdt', bytes(5)),
        throwsA(isA<AssetExistsException>()),
      );
      expect(assets.read('a.vdt'), bytes(3));
      assets.write('a.vdt', bytes(5), overwrite: true);
      expect(assets.read('a.vdt'), bytes(5));
    });

    test('trop gros, mauvais nom', () {
      final assets = MapAssets({});
      expect(
        () => assets.write('gros.vdt', bytes(maxAssetSize + 1)),
        throwsA(isA<AssetException>()),
      );
      expect(
        () => assets.write('../x', bytes(1)),
        throwsA(isA<AssetException>()),
      );
      expect(assets.list(), isEmpty);
    });
  });

  group('ajouter sur le disque', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('minserve-add-'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('crée le dossier assets s\'il manque, sans fichier temporaire', () {
      final assets = DirectoryAssets(Directory('${dir.path}/service/assets'));
      assets.write('logo.vdt', bytes(10));
      expect(assets.read('logo.vdt'), bytes(10));
      expect(assets.list(), ['logo.vdt']);
      expect(
        Directory('${dir.path}/service/assets')
            .listSync()
            .map((e) => e.path.split('/').last),
        ['logo.vdt'],
      );
    });

    test('n\'écrase qu\'à la demande, et rien ne sort du dossier', () {
      final assets = DirectoryAssets(Directory('${dir.path}/assets'));
      assets.write('a.vdt', bytes(1));
      expect(
        () => assets.write('a.vdt', bytes(2)),
        throwsA(isA<AssetExistsException>()),
      );
      expect(assets.read('a.vdt'), bytes(1));
      assets.write('a.vdt', bytes(2), overwrite: true);
      expect(assets.read('a.vdt'), bytes(2));
      expect(
        () => assets.write('../dehors.vdt', bytes(1)),
        throwsA(isA<AssetException>()),
      );
      expect(File('${dir.path}/dehors.vdt').existsSync(), false);
      expect(
        () => assets.write('gros.vdt', bytes(maxAssetSize + 1)),
        throwsA(isA<AssetException>()),
      );
      expect(assets.list(), ['a.vdt']);
    });

    test('un dossier impossible à créer : une erreur lisible', () {
      File('${dir.path}/fichier').writeAsStringSync('x');
      final assets = DirectoryAssets(Directory('${dir.path}/fichier/assets'));
      expect(
        () => assets.write('a.vdt', bytes(1)),
        throwsA(
          isA<AssetException>().having(
            (e) => e.message,
            'message',
            startsWith('écriture impossible'),
          ),
        ),
      );
    });
  });

  group('dans l\'éditeur', () {
    const text =
        'debut: a\npages:\n  a:\n    ecran:\n      - affiche: nouveau.vdt\n';
    const opened = OpenedFile('jeu.yaml', text, path: '/srv/x/jeu.yaml');

    void Function(List<DroppedFile>) dropHandler(WidgetTester tester) =>
        tester.widget<AssetDropZone>(find.byType(AssetDropZone)).onFiles;

    Future<MapAssets> start(WidgetTester tester) async {
      final assets = MapAssets({}, label: '/srv/x/assets');
      final files = FakeFiles(savesInPlace: true)..assets = assets;
      await pumpEditor(tester, files, file: opened);
      await tester.pumpAndSettle();
      return assets;
    }

    testWidgets('un fichier déposé entre dans les assets', (tester) async {
      final assets = await start(tester);
      dropHandler(tester)([dropped('nouveau.vdt', bytes(4))]);
      await tester.pumpAndSettle();
      expect(assets.read('nouveau.vdt'), bytes(4));
      expect(find.text('« nouveau.vdt » ajouté aux assets'), findsOneWidget);
    });

    testWidgets('l\'aperçu retrouve alors le fichier qui manquait', (
      tester,
    ) async {
      final assets = await start(tester);
      await tester.tap(find.byKey(const Key('node-a')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('open-page')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('preview-missing')));
      expect(find.byKey(const Key('preview-missing')), findsOneWidget);
      dropHandler(tester)([dropped('nouveau.vdt', bytes(4))]);
      await tester.pumpAndSettle();
      expect(assets.list(), ['nouveau.vdt']);
      expect(find.byKey(const Key('preview-missing')), findsNothing);
    });

    testWidgets('un fichier existant : confirmation, « Annuler » le garde', (
      tester,
    ) async {
      final assets = await start(tester);
      assets.write('nouveau.vdt', bytes(1));
      dropHandler(tester)([dropped('nouveau.vdt', bytes(9))]);
      await tester.pumpAndSettle();
      expect(find.text('Remplacer « nouveau.vdt » ?'), findsOneWidget);
      await tester.tap(find.text('Annuler'));
      await tester.pumpAndSettle();
      expect(assets.read('nouveau.vdt'), bytes(1));
      expect(find.textContaining('ajouté'), findsNothing);
    });

    testWidgets('un fichier existant : « Remplacer » le remplace', (
      tester,
    ) async {
      final assets = await start(tester);
      assets.write('nouveau.vdt', bytes(1));
      dropHandler(tester)([dropped('nouveau.vdt', bytes(9))]);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('dialog-ok')));
      await tester.pumpAndSettle();
      expect(assets.read('nouveau.vdt'), bytes(9));
      expect(find.text('« nouveau.vdt » ajouté aux assets'), findsOneWidget);
    });

    testWidgets('plusieurs fichiers : les bons entrent, les autres sont dits', (
      tester,
    ) async {
      final assets = await start(tester);
      dropHandler(tester)([
        dropped('a.vdt', bytes(1)),
        dropped('b.vdt', bytes(2)),
        dropped('gros.vdt', bytes(maxAssetSize + 1)),
        dropped('dossier', bytes(0), dir: true),
      ]);
      await tester.pumpAndSettle();
      expect(assets.list(), ['a.vdt', 'b.vdt']);
      final message = find.textContaining('2 fichiers ajoutés aux assets');
      expect(message, findsOneWidget);
      final shown = tester.widget<Text>(message).data!;
      expect(shown, contains('fichier trop gros'));
      expect(shown, contains('« dossier » est un dossier'));
    });

    testWidgets('un service pas encore enregistré : on le dit', (tester) async {
      final files = FakeFiles(savesInPlace: true);
      await pumpEditor(tester, files);
      dropHandler(tester)([dropped('a.vdt', bytes(1))]);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Enregistrez d\'abord le service'),
        findsOneWidget,
      );
    });

    testWidgets('dans le navigateur : pas de zone de dépôt', (tester) async {
      await pumpEditor(tester, FakeFiles());
      expect(
        tester.widget<AssetDropZone>(find.byType(AssetDropZone)).enabled,
        false,
      );
      expect(find.byType(AssetDropZone), findsOneWidget);
      expect(viewTab('Graphe'), findsOneWidget);
    });
  });
}
