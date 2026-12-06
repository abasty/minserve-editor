import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:minserve_editor/src/assets.dart';
import 'package:minserve_editor/src/editor_page.dart';
import 'package:minserve_editor/src/export_service.dart';
import 'package:minserve_editor/src/file_access.dart';

import 'editor_page_test.dart' show FakeFiles, pumpEditor;

Uint8List _b(String s) => Uint8List.fromList(utf8.encode(s));

const _withLogo = '''debut: p
pages:
  p:
    ecran:
      - affiche: logo.vdt
''';

const _withProgram = '''debut: accueil
pages:
  accueil:
    ecran:
      - efface
  jeu:
    ecran:
      - efface
    exec:
      prog: mon-jeu.sh
      suivant: accueil
''';

/// Les chemins et le contenu des fichiers d'un `.tgz` (lecture minimale du tar).
Map<String, String> _tar(Uint8List tgz) {
  final data = gzip.decode(tgz);
  final out = <String, String>{};
  var i = 0;
  while (i + 512 <= data.length && data[i] != 0) {
    final name = utf8.decode(
      data.sublist(i, i + 100).takeWhile((c) => c != 0).toList(),
    );
    final size = int.parse(
      utf8.decode(data.sublist(i + 124, i + 135)).trim(),
      radix: 8,
    );
    final type = data[i + 156];
    i += 512;
    if (type == 0x30) {
      out[name] = utf8.decode(data.sublist(i, i + size));
      i += (size + 511) ~/ 512 * 512;
    } else {
      out['$name/'] = '';
    }
  }
  return out;
}

void main() {
  group('suggestServiceName', () {
    test('d\'après le nom du fichier', () {
      expect(suggestServiceName('mon-service.yaml'), 'mon-service');
      expect(suggestServiceName('Mon Service.yaml'), 'mon-service');
      expect(suggestServiceName('service.yaml'), 'service');
      expect(suggestServiceName('---.yaml'), '');
    });
  });

  group('exportProblems', () {
    test('un service valide sans asset', () {
      expect(exportProblems(newServiceText, null), isEmpty);
    });

    test('un service invalide', () {
      expect(
        exportProblems('debut: nulle\npages: {}', null).single,
        contains('invalide'),
      );
    });

    test('des assets affichés mais pas de dossier', () {
      expect(exportProblems(_withLogo, null).single, contains('dossier'));
    });

    test('un asset introuvable', () {
      final problems = exportProblems(_withLogo, MapAssets({}));
      expect(problems.single, contains('assets/logo.vdt'));
    });

    test('un programme du service ne peut pas être empaqueté', () {
      expect(exportProblems(_withProgram, null).single, contains('minpack'));
    });

    test('bastos-minserve est fourni par Minserve : accepté', () {
      final text = _withProgram.replaceFirst('mon-jeu.sh', 'bastos-minserve');
      expect(exportProblems(text, null), isEmpty);
    });
  });

  group('exportService', () {
    test(
      'le service, ses assets et un manifeste dont les empreintes sont justes',
      () {
        final tgz = exportService(
          text: _withLogo,
          assets: MapAssets({'logo.vdt': _b('LOGO'), 'sous/b.vdt': _b('B')}),
          name: 'essai',
          version: '2',
          description: ' Un essai ',
        );
        final files = _tar(tgz);
        expect(
          files.keys,
          containsAll([
            'manifest.yaml',
            'service.yaml',
            'assets/',
            'assets/logo.vdt',
            'assets/sous/',
            'assets/sous/b.vdt',
          ]),
        );
        expect(files['service.yaml'], _withLogo);
        expect(files['assets/logo.vdt'], 'LOGO');
        expect(files['manifest.yaml'], contains('nom: "essai"'));
        expect(files['manifest.yaml'], contains('version: "2"'));
        expect(files['manifest.yaml'], contains('description: "Un essai"'));
        // SHA-256 de « LOGO » : le manifeste le contient.
        expect(
          files['manifest.yaml'],
          contains(
            '"assets/logo.vdt": "a2232ab473881122e36e921157a87647d84b214e8b5d2d33008b020c36e965f8"',
          ),
        );
      },
    );

    test('la même exportation donne les mêmes octets', () {
      Uint8List run() => exportService(
        text: newServiceText,
        assets: null,
        name: 'a',
        version: '1',
      );
      expect(run(), orderedEquals(run()));
    });

    test('refuse un nom, une version ou un service invalides', () {
      for (final (name, version) in [('Mauvais Nom', '1'), ('ok', 'v 1')]) {
        expect(
          () => exportService(
            text: newServiceText,
            assets: null,
            name: name,
            version: version,
          ),
          throwsA(isA<ExportException>()),
          reason: '$name $version',
        );
      }
      expect(
        () => exportService(
          text: _withLogo,
          assets: null,
          name: 'a',
          version: '1',
        ),
        throwsA(isA<ExportException>()),
      );
    });
  });

  group('le bouton Exporter', () {
    testWidgets(
      'un nouveau service : la boîte propose le nom, le fichier est écrit',
      (tester) async {
        final files = FakeFiles();
        await pumpEditor(tester, files);
        await tester.tap(find.byKey(const Key('export')));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<TextField>(find.byKey(const Key('export-name')))
              .controller!
              .text,
          'service',
        );
        await tester.enterText(
          find.byKey(const Key('export-name')),
          'mon-essai',
        );
        await tester.enterText(find.byKey(const Key('export-version')), '3');
        await tester.tap(find.byKey(const Key('export-ok')));
        await tester.pumpAndSettle();
        final (name, bytes) = files.exported.single;
        expect(name, 'mon-essai-3.tgz');
        expect(_tar(bytes)['manifest.yaml'], contains('nom: "mon-essai"'));
        expect(
          find.textContaining('Exporté : mon-essai-3.tgz'),
          findsOneWidget,
        );
      },
    );

    testWidgets('un nom invalide désactive le bouton', (tester) async {
      final files = FakeFiles();
      await pumpEditor(tester, files);
      await tester.tap(find.byKey(const Key('export')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('export-name')),
        'Mauvais Nom',
      );
      await tester.pump();
      final ok = tester.widget<FilledButton>(
        find.byKey(const Key('export-ok')),
      );
      expect(ok.onPressed, isNull);
      expect(files.exported, isEmpty);
    });

    testWidgets(
      'un service qui ne s\'exporte pas : les raisons, rien d\'écrit',
      (tester) async {
        final files = FakeFiles()..assets = MapAssets({});
        await pumpEditor(
          tester,
          files,
          file: const OpenedFile('jeu.yaml', _withProgram, path: '/s/jeu.yaml'),
        );
        await tester.tap(find.byKey(const Key('export')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('export-problems')), findsOneWidget);
        expect(find.textContaining('minpack'), findsOneWidget);
        expect(files.exported, isEmpty);
      },
    );
  });
}
