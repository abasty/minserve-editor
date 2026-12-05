import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:minserve_editor/src/web_files.dart';

import 'editor_page_test.dart' show pumpEditor, codeText;
import 'support_memory_backend.dart';

void main() {
  testWidgets('Ouvrir un dossier : une liste pour choisir le fichier', (
    tester,
  ) async {
    final backend = MemoryBackend('exemple', {
      'service.yaml': 'debut: a\npages:\n  a:\n    ecran: [efface]\n',
      'demo.yml': 'debut: d\npages:\n  d:\n    ecran: [efface]\n',
    });
    await pumpEditor(tester, WebFileAccess(() async => backend));
    await tester.tap(find.byTooltip('Ouvrir un dossier de service'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Quel fichier ouvrir'), findsOneWidget);
    expect(find.byKey(const Key('yaml-choice-service.yaml')), findsOneWidget);
    await tester.tap(find.byKey(const Key('yaml-choice-demo.yml')));
    await tester.pumpAndSettle();
    expect(codeText(tester), contains('debut: d'));
    expect(find.textContaining('demo.yml'), findsWidgets);
  });

  testWidgets('Dossiers récents : rouvrir un dossier gardé', (tester) async {
    final store = MemoryFolderStore();
    final backend = MemoryBackend('exemple', {
      'service.yaml': 'debut: a\npages:\n  a:\n    ecran: [efface]\n',
    });
    // Une session passée a ouvert ce dossier.
    await WebFileAccess(() async => backend, store: store).open();
    await pumpEditor(tester, WebFileAccess(() async => null, store: store));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('recent-folders')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const Key('recent-folder-exemple/service.yaml')),
    );
    await tester.pumpAndSettle();
    expect(codeText(tester), contains('debut: a'));
    // Vider la liste.
    await tester.tap(find.byKey(const Key('recent-folders')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('recent-folders-clear')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('recent-folders')), findsNothing);
    expect(await store.load(), isEmpty);
  });

  testWidgets('Dossiers récents : accès refusé, un message', (tester) async {
    final store = MemoryFolderStore();
    final backend = MemoryBackend('exemple', {'service.yaml': 'debut: a\n'});
    await WebFileAccess(() async => backend, store: store).open();
    backend.access = false;
    await pumpEditor(tester, WebFileAccess(() async => null, store: store));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('recent-folders')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const Key('recent-folder-exemple/service.yaml')),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Accès refusé'), findsOneWidget);
  });
}
