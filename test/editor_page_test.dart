import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:minserve_editor/src/editor_page.dart';
import 'package:minserve_editor/src/assets.dart';
import 'package:minserve_editor/src/file_access.dart';
import 'package:minserve_editor/src/settings.dart';

class FakeFiles implements FileAccess {
  FakeFiles({this.savesInPlace = false});

  OpenedFile? toOpen;
  final saved = <(String, String)>[];

  /// Les appels à `save` : chemin donné et « enregistrer sous » demandé.
  final calls = <({String? path, bool saveAs})>[];

  /// Ce que répond la boîte « Enregistrer sous » : un chemin, ou `null` si on
  /// annule.
  String? chosenPath;

  /// Une erreur à lever à la prochaine lecture ou écriture.
  FileAccessException? failure;

  @override
  final bool savesInPlace;

  /// Les exports : nom proposé et octets.
  final exported = <(String, Uint8List)>[];

  @override
  Future<String?> saveBytes(String name, Uint8List bytes) async {
    exported.add((name, bytes));
    return name;
  }

  /// Les assets que « le disque » donne au service enregistré.
  AssetSource? assets;

  /// Le dossier demandé à la dernière recherche d'assets, et ce que répond
  /// « choisir un dossier ».
  String? lastFolder;
  String? chosenFolder;

  @override
  AssetSource? assetsFor(String? servicePath, {String? folder}) {
    lastFolder = folder;
    return assets;
  }

  @override
  Future<String?> chooseFolder(String? start) async => chosenFolder;

  /// Le texte « sur le disque » de chaque chemin (pour `openPath`).
  final disk = <String, String>{};

  /// Les signaux « le fichier a changé », un par chemin surveillé.
  final watchers = <String, StreamController<void>>{};

  @override
  Future<OpenedFile?> openPath(String path) async {
    final text = disk[path];
    return text == null
        ? null
        : OpenedFile(path.split('/').last, text, path: path);
  }

  @override
  Stream<void>? changes(String path) =>
      (watchers[path] ??= StreamController<void>.broadcast()).stream;

  @override
  Future<OpenedFile?> open() async {
    if (failure != null) throw failure!;
    return toOpen;
  }

  @override
  Future<OpenedFile?> save(
    String name,
    String text, {
    String? path,
    bool saveAs = false,
  }) async {
    if (failure != null) throw failure!;
    calls.add((path: path, saveAs: saveAs));
    if (!savesInPlace) {
      saved.add((name, text));
      return OpenedFile(name, text);
    }
    final target = saveAs ? chosenPath : (path ?? chosenPath);
    if (target == null) return null;
    saved.add((target, text));
    return OpenedFile(target.split('/').last, text, path: target);
  }
}

Future<void> pumpEditor(
  WidgetTester tester,
  FileAccess files, {
  OpenedFile? file,
  String? message,
  bool guardClose = false,
  AppSettings? settings,
  ViewMode mode = ViewMode.both,
}) async {
  tester.view.physicalSize = const Size(1000, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: EditorPage(
        files: files,
        initialFile: file,
        startupMessage: message,
        guardClose: guardClose,
        initialMode: mode,
        settings: settings,
      ),
    ),
  );
}

/// Un onglet de la barre « Graphe / Page / Mingets » (par le début de son nom).
Finder viewTab(String label) => find.descendant(
  of: find.byKey(const Key('view-tabs')),
  matching: find.textContaining(label),
);

String status(WidgetTester tester) => tester
    .widget<Text>(
      find.descendant(
        of: find.byKey(const Key('status')),
        matching: find.byType(Text),
      ),
    )
    .data!;

void main() {
  graphTests();
  testWidgets('un nouveau service est valide', (tester) async {
    await pumpEditor(tester, FakeFiles());
    expect(status(tester), 'Service valide : 1 page, départ : accueil');
  });

  testWidgets('une erreur est affichée avec sa ligne', (tester) async {
    await pumpEditor(tester, FakeFiles());
    await tester.enterText(
      find.byKey(const Key('code')),
      'debut: a\npages: 3\n',
    );
    await tester.pump(const Duration(milliseconds: 400));
    expect(status(tester), startsWith('ligne '));
    expect(
      tester.widget<Text>(find.byKey(const Key('file-name'))).data,
      'service.yaml •',
    );
  });

  testWidgets('ouvrir un fichier remplace le texte', (tester) async {
    final files = FakeFiles()
      ..toOpen = const OpenedFile(
        'jeu.yaml',
        'debut: a\npages:\n  a:\n    ecran: [efface]\n  b:\n    ecran: [efface]\n',
      );
    await pumpEditor(tester, files);
    await tester.tap(find.byTooltip('Ouvrir'));
    await tester.pumpAndSettle();
    expect(status(tester), 'Service valide : 2 pages, départ : a');
    expect(
      tester.widget<Text>(find.byKey(const Key('file-name'))).data,
      'jeu.yaml',
    );
  });

  testWidgets('enregistrer envoie le texte et efface la marque', (
    tester,
  ) async {
    final files = FakeFiles();
    await pumpEditor(tester, files);
    await tester.enterText(
      find.byKey(const Key('code')),
      '$newServiceText# fin\n',
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byTooltip('Enregistrer'));
    await tester.pump();
    expect(files.saved.single.$1, 'service.yaml');
    expect(files.saved.single.$2, endsWith('# fin\n'));
    expect(
      tester.widget<Text>(find.byKey(const Key('file-name'))).data,
      'service.yaml',
    );
  });

  testWidgets('ouvrir demande confirmation si le texte a changé', (
    tester,
  ) async {
    final files = FakeFiles()
      ..toOpen = const OpenedFile('x.yaml', newServiceText);
    await pumpEditor(tester, files);
    await tester.enterText(find.byKey(const Key('code')), 'debut: a\n');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byTooltip('Ouvrir'));
    await tester.pumpAndSettle();
    expect(find.text('Modifications non enregistrées'), findsOneWidget);
    await tester.tap(find.text('Annuler'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.byKey(const Key('file-name'))).data,
      'service.yaml •',
    );
  });
}

const _two = '''
debut: a
pages:
  a:
    ecran: [efface]
    entree:
      zonesaisie: {L: 24, C: 1, cols: 1}
      validation: [envoi]
    action:
      saisies:
        - {choix: "1", touche: envoi, suivant: b}
  b:
    ecran: [efface]
''';

String codeText(WidgetTester tester) =>
    tester.widget<TextField>(find.byKey(const Key('code'))).controller!.text;

Future<void> loadTwo(WidgetTester tester) async {
  await pumpEditor(tester, FakeFiles());
  await tester.enterText(find.byKey(const Key('code')), _two);
  await tester.pump(const Duration(milliseconds: 400));
}

void editTests() {
  testWidgets('créer une page depuis le graphe', (tester) async {
    await loadTwo(tester);
    await tester.tap(find.byKey(const Key('add-page')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('page-name')), 'neuve');
    await tester.pump();
    await tester.tap(find.byKey(const Key('dialog-ok')));
    await tester.pumpAndSettle();
    expect(codeText(tester), contains('  neuve:\n'));
    expect(find.byKey(const Key('node-neuve')), findsOneWidget);
    // La nouvelle page est sélectionnée.
    expect(find.byKey(const Key('details')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const Key('details')),
        matching: find.text('neuve'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('un nom déjà pris est refusé dans le dialogue', (tester) async {
    await loadTwo(tester);
    await tester.tap(find.byKey(const Key('add-page')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('page-name')), 'b');
    await tester.pump();
    expect(find.text('Une page porte déjà ce nom.'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byKey(const Key('dialog-ok'))).onPressed,
      isNull,
    );
  });

  testWidgets('renommer une page change aussi les références', (tester) async {
    await loadTwo(tester);
    await tester.tap(find.byKey(const Key('node-b')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('rename-page')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('page-name')), 'fin');
    await tester.pump();
    await tester.tap(find.byKey(const Key('dialog-ok')));
    await tester.pumpAndSettle();
    final text = codeText(tester);
    expect(text, contains('suivant: fin}'));
    expect(text, contains('  fin:\n'));
    expect(find.byKey(const Key('node-fin')), findsOneWidget);
    expect(find.byKey(const Key('node-b')), findsNothing);
  });

  testWidgets('ajouter une transition', (tester) async {
    await loadTwo(tester);
    await tester.tap(find.byKey(const Key('node-b')));
    await tester.pump();
    await tester.tap(find.text('Règles'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('add-rule')));
    await tester.pumpAndSettle();
    // Par défaut : vers la première autre page (a), touche ENVOI.
    await tester.enterText(find.byKey(const Key('rule-choice')), '7');
    await tester.tap(find.byKey(const Key('dialog-ok')));
    await tester.pumpAndSettle();
    expect(
      codeText(tester),
      contains('{choix: "7", touche: envoi, suivant: a}'),
    );
    // b n'est plus une impasse.
    expect(find.byKey(const Key('dead-ends')), findsNothing);
  });

  testWidgets('supprimer une règle', (tester) async {
    await loadTwo(tester);
    await tester.tap(find.byKey(const Key('node-a')));
    await tester.pump();
    await tester.tap(find.text('Règles'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('rule-delete-0')));
    await tester.pumpAndSettle();
    // C'est la seule règle de a : on le dit avant.
    expect(find.textContaining('dernière règle'), findsOneWidget);
    await tester.tap(find.byKey(const Key('dialog-ok')));
    await tester.pumpAndSettle();
    expect(codeText(tester), isNot(contains('suivant: b')));
    expect(codeText(tester), isNot(contains('action:')));
    expect(codeText(tester), contains('  b:'));
    expect(find.byKey(const Key('unreachable')), findsOneWidget);
  });

  testWidgets('supprimer une page demande confirmation', (tester) async {
    await loadTwo(tester);
    await tester.tap(find.byKey(const Key('node-b')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('delete-page')));
    await tester.pumpAndSettle();
    expect(find.text('Supprimer « b » ?'), findsOneWidget);
    expect(find.textContaining('la page a perd sa saisie'), findsOneWidget);
    await tester.tap(find.byKey(const Key('dialog-ok')));
    await tester.pumpAndSettle();
    expect(codeText(tester), isNot(contains('  b:')));
    expect(codeText(tester), isNot(contains('suivant: b')));
    expect(find.byKey(const Key('node-b')), findsNothing);
  });

  testWidgets('une suppression refusée dit pourquoi et ne change rien', (
    tester,
  ) async {
    await loadTwo(tester);
    final before = codeText(tester);
    await tester.tap(find.byKey(const Key('node-a')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('delete-page')));
    await tester.pumpAndSettle();
    expect(find.textContaining('encore utilisée'), findsOneWidget);
    expect(codeText(tester), before);
  });

  testWidgets('texte invalide : le graphe n\'est plus modifiable', (
    tester,
  ) async {
    await loadTwo(tester);
    await tester.enterText(
      find.byKey(const Key('code')),
      'debut: a\npages: 3\n',
    );
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const Key('add-page')), findsNothing);
  });
}

void graphTests() {
  editTests();
  testWidgets('le graphe suit le texte et garde le dernier texte valide', (
    tester,
  ) async {
    await pumpEditor(tester, FakeFiles());
    expect(find.byKey(const Key('node-accueil')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('code')), _two);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const Key('node-a')), findsOneWidget);
    expect(find.byKey(const Key('node-b')), findsOneWidget);
    expect(find.byKey(const Key('node-accueil')), findsNothing);
    expect(find.byKey(const Key('stale')), findsNothing);
    // Texte cassé : le graphe reste, avec un bandeau.
    await tester.enterText(
      find.byKey(const Key('code')),
      'debut: a\npages: 3\n',
    );
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const Key('node-b')), findsOneWidget);
    expect(find.byKey(const Key('stale')), findsOneWidget);
  });

  testWidgets('toucher une page affiche ses transitions', (tester) async {
    await pumpEditor(tester, FakeFiles());
    await tester.enterText(find.byKey(const Key('code')), _two);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byKey(const Key('node-a')));
    await tester.pump();
    final details = find.byKey(const Key('details'));
    expect(details, findsOneWidget);
    expect(
      find.descendant(of: details, matching: find.textContaining('→ b')),
      findsOneWidget,
    );
    expect(find.text('page de départ'), findsOneWidget);
    expect(find.text('impasse : aucune saisie'), findsNothing);
    // b est une impasse (sans saisie) ; une pastille la signale.
    expect(find.byKey(const Key('dead-ends')), findsOneWidget);
  });

  testWidgets('Aller au texte met le curseur sur la page', (tester) async {
    await pumpEditor(tester, FakeFiles());
    await tester.enterText(find.byKey(const Key('code')), _two);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byKey(const Key('node-b')));
    await tester.pump();
    await tester.tap(find.text('Aller au texte'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final field = tester.widget<TextField>(find.byKey(const Key('code')));
    final text = field.controller!.text;
    final line = text
        .substring(0, field.controller!.selection.start)
        .split('\n')
        .length;
    expect(line, 11); // la ligne « b: »
  });

  testWidgets('la vue texte seule cache le graphe', (tester) async {
    await pumpEditor(tester, FakeFiles());
    await tester.tap(find.byTooltip('Texte'));
    await tester.pump();
    expect(find.byKey(const Key('summary')).hitTestable(), findsNothing);
    await tester.tap(find.byTooltip('Graphe'));
    await tester.pump();
    expect(find.byKey(const Key('summary')).hitTestable(), findsOneWidget);
  });
}
