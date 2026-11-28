import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:minserve_core/minserve_core.dart';
import 'package:minserve_editor/src/asset_drop.dart';
import 'package:minserve_editor/src/assets.dart';
import 'package:minserve_editor/src/editor_page.dart' show ViewMode;
import 'package:minserve_editor/src/file_access.dart';
import 'package:minserve_editor/src/file_access_io.dart';
import 'package:minserve_editor/src/graph/assets_panel.dart';
import 'package:minterm_view/minterm_view.dart';

import 'editor_page_test.dart' show FakeFiles, pumpEditor, viewTab;

Uint8List bytes(int n) => Uint8List.fromList(List.filled(n, 65));

const _service = r'''
debut: a
macros:
  logo:
    - affiche: logo.vdt
pages:
  a:
    ecran:
      - efface
      - macro: [logo]
      - si:
          connecte: true
          alors:
            - affiche: dessous/bis.vdt
  b:
    ecran:
      - affiche: logo.vdt
      - affiche: absent.vdt
''';

void main() {
  test('qui affiche quoi : macros et si développés, une fois par page', () {
    final uses = assetUses(Service.parseString(_service));
    expect(uses['logo.vdt'], ['page a', 'page b']);
    expect(uses['dessous/bis.vdt'], ['page a']);
    expect(uses['absent.vdt'], ['page b']);
    expect(uses.keys, hasLength(3));
  });

  test('supprimer en mémoire', () {
    final assets = MapAssets({'a.vdt': bytes(1), 'b.vdt': bytes(2)});
    assets.delete('a.vdt');
    expect(assets.list(), ['b.vdt']);
    expect(() => assets.delete('a.vdt'), throwsA(isA<AssetException>()));
  });

  test('les fichiers cachés ne sont pas listés', () {
    expect(isHiddenAsset('.cache'), true);
    expect(isHiddenAsset('sous/.x.vdt'), true);
    expect(isHiddenAsset('.git/config'), true);
    expect(isHiddenAsset('a.vdt'), false);
    expect(isHiddenAsset('sous/a.b.vdt'), false);
    final assets = MapAssets({
      'a.vdt': bytes(1),
      '.cache': bytes(1),
      'sous/.b.vdt': bytes(1),
      'sous/c.vdt': bytes(1),
    });
    expect(assets.list(), ['a.vdt', 'sous/c.vdt']);
    // Mais ils restent lisibles : une page peut les afficher.
    expect(assets.read('.cache'), bytes(1));
  });

  test('sur le disque : ni fichier caché, ni dossier caché, ni temporaire', () {
    final dir = Directory.systemTemp.createTempSync('minserve-hidden-');
    addTearDown(() => dir.deleteSync(recursive: true));
    Directory('${dir.path}/.git').createSync();
    Directory('${dir.path}/sous').createSync();
    File('${dir.path}/a.vdt').writeAsBytesSync([1]);
    File('${dir.path}/.cache').writeAsBytesSync([1]);
    File('${dir.path}/.git/config').writeAsBytesSync([1]);
    File('${dir.path}/sous/.b.vdt.minserve-editor.tmp').writeAsBytesSync([1]);
    File('${dir.path}/sous/c.vdt').writeAsBytesSync([1]);
    final assets = DirectoryAssets(dir);
    expect(assets.list(), ['a.vdt', 'sous/c.vdt']);
    expect(assets.read('.cache'), [1]);
  });

  group('supprimer sur le disque', () {
    late Directory dir;
    late DirectoryAssets assets;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('minserve-del-');
      Directory('${dir.path}/assets/sous').createSync(recursive: true);
      File('${dir.path}/assets/a.vdt').writeAsBytesSync([1]);
      File('${dir.path}/assets/sous/b.vdt').writeAsBytesSync([2]);
      File('${dir.path}/secret.vdt').writeAsBytesSync([3]);
      assets = DirectoryAssets(Directory('${dir.path}/assets'));
    });
    tearDown(() => dir.deleteSync(recursive: true));

    test('un fichier, y compris dans un sous-dossier', () {
      assets.delete('a.vdt');
      assets.delete('sous/b.vdt');
      expect(assets.list(), isEmpty);
    });

    test('rien hors du dossier, ni dossier, ni fichier absent', () {
      for (final path in [
        '../secret.vdt',
        'sous',
        'absent.vdt',
        '/etc/passwd',
      ]) {
        expect(
          () => assets.delete(path),
          throwsA(isA<AssetException>()),
          reason: path,
        );
      }
      expect(File('${dir.path}/secret.vdt').existsSync(), true);
    });

    test('un lien symbolique est retiré, pas sa cible', () {
      Link('${dir.path}/assets/lien.vdt')
          .createSync('${dir.path}/assets/a.vdt');
      assets.delete('lien.vdt');
      expect(Link('${dir.path}/assets/lien.vdt').existsSync(), false);
      expect(File('${dir.path}/assets/a.vdt').existsSync(), true);
    });
  });

  group('l\'onglet Assets', () {
    const opened = OpenedFile('jeu.yaml', _service, path: '/srv/x/jeu.yaml');

    Future<MapAssets> start(
      WidgetTester tester, {
      OpenedFile? file = opened,
      bool inPlace = true,
      ViewMode mode = ViewMode.both,
    }) async {
      final assets = MapAssets({
        'logo.vdt': bytes(6),
        'vieux.vdt': bytes(3),
        'dessous/bis.vdt': bytes(2),
      }, label: '/srv/x/assets');
      final files = FakeFiles(savesInPlace: inPlace)
        ..assets = file == null ? null : assets;
      await pumpEditor(tester, files, file: file, mode: mode);
      await tester.pumpAndSettle();
      return assets;
    }

    Future<void> openTab(WidgetTester tester) async {
      await tester.ensureVisible(viewTab('Assets'));
      await tester.tap(viewTab('Assets'));
      await tester.pumpAndSettle();
    }

    testWidgets('la liste : fichiers, usages, manquants', (tester) async {
      await start(tester);
      await openTab(tester);
      expect(find.text('Dans le dossier (3)'), findsOneWidget);
      expect(find.byKey(const Key('asset-file-logo.vdt')), findsOneWidget);
      expect(find.text('affiché par 2 endroits'), findsOneWidget);
      expect(find.text('aucune page ne l\'affiche'), findsOneWidget);
      expect(find.text('Manquants (1)'), findsOneWidget);
      expect(find.byKey(const Key('asset-missing-absent.vdt')), findsOneWidget);
      expect(find.text('/srv/x/assets'), findsOneWidget);
    });

    testWidgets('un fichier : son écran, sa taille, qui l\'affiche', (
      tester,
    ) async {
      await start(tester);
      await openTab(tester);
      await tester.tap(find.byKey(const Key('asset-file-logo.vdt')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('asset-preview')), findsOneWidget);
      expect(find.text('6 octets'), findsOneWidget);
      expect(find.byKey(const Key('asset-used-page a')), findsOneWidget);
      expect(find.byKey(const Key('asset-used-page b')), findsOneWidget);
      // Toucher une page l'ouvre.
      await tester.tap(find.byKey(const Key('asset-used-page b')));
      await tester.pumpAndSettle();
      expect(viewTab('Page « b »'), findsOneWidget);
    });

    for (final size in [
      const Size(1000, 900),
      const Size(1300, 600),
      const Size(700, 450),
    ]) {
      testWidgets('l\'écran se voit en entier dans une fenêtre de $size', (
        tester,
      ) async {
        await start(tester, mode: ViewMode.graph);
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        await tester.ensureVisible(viewTab('Assets'));
        await tester.tap(viewTab('Assets'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('asset-file-logo.vdt')));
        await tester.pumpAndSettle();
        final screen = tester.getRect(find.byType(MinitelView));
        final area = tester.getRect(find.byKey(const Key('asset-preview')));
        final window = Offset.zero & size;
        // L'écran Minitel tient dans sa zone noire, qui tient dans la fenêtre.
        expect(area.inflate(0.5).contains(screen.topLeft), true);
        expect(area.inflate(0.5).contains(screen.bottomRight), true);
        expect(window.inflate(0.5).contains(screen.bottomRight), true);
        expect(screen.width / screen.height, closeTo(4 / 3, 0.05));
        // Il n'est pas minuscule : il remplit sa zone dans l'une des deux directions.
        expect(
          screen.width > area.width * 0.95 ||
              screen.height > area.height * 0.95,
          true,
        );
        // Le bas de l'écran est visible, avec la taille en dessous.
        expect(find.text('6 octets'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('supprimer un fichier inutilisé : confirmation, puis plus là', (
      tester,
    ) async {
      final assets = await start(tester);
      await openTab(tester);
      await tester.tap(find.byKey(const Key('asset-file-vieux.vdt')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('asset-delete')));
      await tester.pumpAndSettle();
      expect(find.text('Supprimer « vieux.vdt » ?'), findsOneWidget);
      // Annuler le garde.
      await tester.tap(find.text('Annuler'));
      await tester.pumpAndSettle();
      expect(assets.list(), contains('vieux.vdt'));
      // Supprimer le retire de la liste.
      await tester.tap(find.byKey(const Key('asset-delete')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('dialog-ok')));
      await tester.pumpAndSettle();
      expect(assets.list(), ['dessous/bis.vdt', 'logo.vdt']);
      expect(find.byKey(const Key('asset-file-vieux.vdt')), findsNothing);
      expect(find.text('Dans le dossier (2)'), findsOneWidget);
      expect(find.text('« vieux.vdt » supprimé des assets.'), findsOneWidget);
      expect(find.text('Choisissez un fichier.'), findsOneWidget);
    });

    testWidgets('supprimer un fichier utilisé : on dit par qui, et il manque', (
      tester,
    ) async {
      final assets = await start(tester);
      await openTab(tester);
      await tester.tap(find.byKey(const Key('asset-file-logo.vdt')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('asset-delete')));
      await tester.pumpAndSettle();
      expect(find.textContaining('page a, page b'), findsOneWidget);
      await tester.tap(find.byKey(const Key('dialog-ok')));
      await tester.pumpAndSettle();
      expect(assets.list(), isNot(contains('logo.vdt')));
      // Il est maintenant demandé mais absent.
      expect(find.text('Manquants (2)'), findsOneWidget);
      expect(find.byKey(const Key('asset-missing-logo.vdt')), findsOneWidget);
    });

    testWidgets(
      'un fichier caché affiché par une page n\'est pas « manquant »',
      (tester) async {
        final assets = await start(
          tester,
          file: const OpenedFile(
            'jeu.yaml',
            'debut: a\npages:\n  a:\n    ecran:\n      - affiche: .cache.vdt\n',
            path: '/srv/x/jeu.yaml',
          ),
        );
        assets.write('lisible.vdt', bytes(1));
        assets.files['.cache.vdt'] = bytes(1);
        await openTab(tester);
        // Il n'est pas dans la liste, mais il n'est pas manquant non plus.
        expect(find.byKey(const Key('asset-file-.cache.vdt')), findsNothing);
        expect(find.byKey(const Key('assets-section-missing')), findsNothing);
      },
    );

    testWidgets('un fichier manquant : une note, rien à supprimer', (
      tester,
    ) async {
      await start(tester);
      await openTab(tester);
      await tester.tap(find.byKey(const Key('asset-missing-absent.vdt')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('asset-missing-note')), findsOneWidget);
      expect(find.byKey(const Key('asset-delete')), findsNothing);
    });

    testWidgets('un fichier déposé apparaît dans la liste', (tester) async {
      await start(tester);
      await openTab(tester);
      tester.widget<AssetDropZone>(find.byType(AssetDropZone)).onFiles([
        DroppedFile('absent.vdt', () async => bytes(5)),
      ]);
      await tester.pumpAndSettle();
      expect(find.text('Dans le dossier (4)'), findsOneWidget);
      expect(find.byKey(const Key('asset-file-absent.vdt')), findsOneWidget);
      // Il n'est plus manquant.
      expect(find.byKey(const Key('assets-section-missing')), findsNothing);
    });

    testWidgets('un service pas encore enregistré : le dire', (tester) async {
      await start(tester, file: null);
      await openTab(tester);
      expect(find.byKey(const Key('assets-unavailable')), findsOneWidget);
    });

    testWidgets('dans le navigateur : pas d\'onglet Assets', (tester) async {
      await start(tester, inPlace: false);
      expect(viewTab('Assets'), findsNothing);
      expect(viewTab('Mingets'), findsOneWidget);
    });
  });
}
