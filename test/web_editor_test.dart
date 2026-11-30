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
}
